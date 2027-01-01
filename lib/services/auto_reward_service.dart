import 'dart:async';
import 'dart:math';

import '../api/xmly_rewards.dart';
import '../models/xmly_models.dart';
import '../storage/app_storage.dart';
import 'app_log.dart';

/// 自动补足听时所需的两个操作。独立成接口便于替换为真实客户端或测试替身。
class RewardAccount {
  RewardAccount({required this.query, required this.claim});
  final Future<Quota> Function() query;
  final Future<RewardOutcome> Function({int? beforeSeconds}) claim;
}

typedef RewardAccountLookup = RewardAccount? Function(String identity);

/// 每天首次使用时把余额补足到当天剩余时长。
///
/// 设计约束：
/// - 不设常驻定时器，只在启动、回到前台或设置变化时检查；
/// - 以服务端余额为准，达标后把“覆盖截止时间”写入账号记录，到期前零请求；
/// - 单账号单轮成功领取最多 6 次（硬上限 10），总请求 8 次（硬上限 10），
///   总耗时约 60 秒，串行领取并留出间隔；
/// - 失败（含成功但余额未增加）先重试一次，连续两次失败停止本轮并退避；
/// - 登录失效不重试；所有失败静默，不影响播放、下载与界面。
class AutoRewardService {
  AutoRewardService({
    required this.storage,
    required this.accountFor,
    DateTime Function()? clock,
    Future<void> Function(Duration)? sleep,
    Random? random,
  }) : _clock = clock ?? DateTime.now,
       _sleep = sleep ?? Future<void>.delayed,
       _random = random ?? Random() {
    AppLog.instance.trace(
      "lib/services/auto_reward_service.dart::AutoRewardService.new",
    );
  }

  static const bufferSeconds = 300;
  static const maxDailySeconds = 86400;
  static const maxSuccessClaims = 6;
  static const hardMaxClaims = 10;
  static const maxRequests = 8;
  static const maxTimeSeconds = 60;
  static const maxRoundsPerDay = 3;
  static const retryDelay = Duration(milliseconds: 2500);
  static const claimGap = Duration(milliseconds: 1800);
  static const _baseBackoff = Duration(minutes: 10);
  static const _maxBackoff = Duration(minutes: 60);
  static const _authBackoff = Duration(hours: 1);
  static const _remainderBackoff = Duration(minutes: 5);
  static const _field = 'autoClaim';

  final AppStorage storage;
  final RewardAccountLookup accountFor;
  final DateTime Function() _clock;
  final Future<void> Function(Duration) _sleep;
  final Random _random;
  final Set<String> _running = {};
  bool _closed = false;

  void close() {
    AppLog.instance.trace(
      "lib/services/auto_reward_service.dart::AutoRewardService.close",
    );
    _closed = true;
  }

  bool get enabled {
    AppLog.instance.trace(
      "lib/services/auto_reward_service.dart::AutoRewardService.enabled.get",
    );
    final settings = storage.state['settings'];
    return settings is Map && settings['autoClaim'] == true;
  }

  /// 检查当天是否已覆盖；真正需要时才发请求。可安全重复调用。
  Future<void> refresh() async {
    AppLog.instance.trace(
      "lib/services/auto_reward_service.dart::AutoRewardService.refresh",
    );
    if (_closed || !enabled) return;
    for (final identity in _accountIds()) {
      if (_closed || !enabled) return;
      await _forAccount(identity);
    }
  }

  List<String> _accountIds() {
    final accounts = storage.state['accounts'];
    if (accounts is! Map) return const [];
    return accounts.keys.whereType<String>().toList();
  }

  Future<void> _forAccount(String identity) async {
    AppLog.instance.trace(
      "lib/services/auto_reward_service.dart::AutoRewardService._forAccount",
    );
    if (_running.contains(identity)) return;
    _running.add(identity);
    try {
      await _run(identity);
    } catch (error, stack) {
      AppLog.instance.write(
        AppLogLevel.warning,
        'reward',
        'Automatic reward check failed',
        data: {'identity': identity},
        error: error,
        stackTrace: stack,
        localOnly: true,
        promptUser: false,
      );
    } finally {
      _running.remove(identity);
    }
  }

  AutoRewardState _read(String identity, String today) {
    final accounts = storage.state['accounts'];
    final record = accounts is Map ? accounts[identity] : null;
    final raw = record is Map ? record[_field] : null;
    final state = AutoRewardState.fromJson(
      raw is Map ? Map<String, dynamic>.from(raw) : null,
      today,
    );
    return state;
  }

  Future<void> _save(String identity, AutoRewardState state) async {
    try {
      await storage.transaction((store) {
        final accounts = store['accounts'];
        final record = accounts is Map ? accounts[identity] : null;
        if (record is Map) record[_field] = state.toJson();
      });
    } catch (_) {}
  }

  Future<void> _run(String identity) async {
    AppLog.instance.trace(
      "lib/services/auto_reward_service.dart::AutoRewardService._run",
    );
    final now = _clock();
    final today = _dayKey(now);
    final state = _read(identity, today);
    if (state.done) return;
    if (state.rounds >= maxRoundsPerDay) return;
    final next = state.nextAttemptAt;
    if (next != null && next.isAfter(now)) return;
    // 覆盖时段内默认可零请求跳过；但上一轮失败且退避已到时仍要重试。
    final covered = state.coveredUntil;
    if (covered != null && covered.isAfter(now) && state.failures == 0) return;

    final account = accountFor(identity);
    if (account == null) return;

    final startedAt = now;
    state.rounds++;
    state.lastAttemptAt = now;
    state.nextAttemptAt = null;

    var requests = 0;
    var successes = 0;
    var authLost = false;
    var stopped = false;
    var satisfied = false;
    String? rejectedCode;
    var remaining = 0;

    Future<Quota?> query() async {
      if (requests >= maxRequests) return null;
      requests++;
      try {
        return await account.query();
      } catch (_) {
        return null;
      }
    }

    final initial = await query();
    if (initial == null) {
      // 首次余额查询失败：不开领取，按失败退避到下一个自然触发点。
      state.failures++;
      _backoff(state, _clock(), _baseBackoff, false);
      await _save(identity, state);
      AppLog.instance.write(
        AppLogLevel.info,
        'reward',
        'Automatic reward check skipped: quota unavailable',
        data: {'identity': identity},
        localOnly: true,
        promptUser: false,
      );
      return;
    }
    remaining = initial.remainingSeconds;
    _noteCovered(state, _clock(), remaining);

    while (true) {
      if (_closed || !enabled) break;
      final step = _clock();
      final untilMidnight = _nextMidnight(step).difference(step).inSeconds;
      final target = min(untilMidnight + bufferSeconds, maxDailySeconds);
      if (remaining >= untilMidnight) {
        satisfied = true;
        break;
      }
      if (remaining >= target) {
        satisfied = true;
        break;
      }
      if (step.difference(startedAt).inSeconds >= maxTimeSeconds) break;
      if (successes >= min(maxSuccessClaims, hardMaxClaims)) break;
      if (requests >= maxRequests) break;

      if (successes > 0) await _sleep(_gap());
      if (_closed || !enabled) break;
      if (_clock().difference(startedAt).inSeconds >= maxTimeSeconds) break;
      if (successes >= min(maxSuccessClaims, hardMaxClaims)) break;

      final before = remaining;
      var actionOk = false;
      var hardStop = false;
      for (var attempt = 0; attempt < 2; attempt++) {
        if (attempt == 1) await _sleep(_retryWait());
        if (_closed || !enabled) {
          hardStop = true;
          break;
        }
        if (requests >= maxRequests) {
          hardStop = true;
          break;
        }
        requests++;
        final outcome = await account.claim(beforeSeconds: before);
        if (outcome.ok) {
          int? nextBalance;
          if (outcome.quota != null) {
            nextBalance = outcome.quota!.remainingSeconds;
          } else {
            final quota = await query();
            if (quota == null) {
              // 领取结果无法确认，不重复发送请求，留给下一个触发点核对。
              hardStop = true;
              break;
            }
            nextBalance = quota.remainingSeconds;
          }
          if (nextBalance > before) {
            remaining = nextBalance;
            actionOk = true;
            break;
          }
          // 服务端返回成功但余额没有增加：按失败处理，重试一次。
          AppLog.instance.write(
            AppLogLevel.info,
            'reward',
            'Claim accepted without balance increase',
            data: {
              'identity': identity,
              'before': before,
              'after': nextBalance,
            },
            localOnly: true,
            promptUser: false,
          );
          continue;
        }
        if (outcome.authFailed) {
          authLost = true;
          break;
        }
        if (outcome.rejectedForToday) {
          // 会员状态不匹配、当日档位已领完等明确拒绝：重试没有意义，当天结束。
          rejectedCode = outcome.serverCode;
          break;
        }
        if (outcome.uncertain) {
          // 超时或网络异常可能已到账：先核对余额，再决定是否重发。
          final quota = await query();
          if (quota == null) {
            hardStop = true;
            break;
          }
          if (quota.remainingSeconds > before) {
            remaining = quota.remainingSeconds;
            actionOk = true;
            break;
          }
        }
        AppLog.instance.write(
          AppLogLevel.info,
          'reward',
          'Claim attempt failed',
          data: {
            'identity': identity,
            'error': outcome.errorCode,
            'attempt': attempt + 1,
          },
          localOnly: true,
          promptUser: false,
        );
      }

      if (actionOk) {
        successes++;
        _noteCovered(state, _clock(), remaining);
        continue;
      }
      if (rejectedCode != null) {
        stopped = true;
        break;
      }
      if (authLost || hardStop) {
        stopped = true;
        break;
      }
      // 连续两次失败（含成功但余额未增加）：停止本轮，等待退避。
      stopped = true;
      break;
    }

    final finishedAt = _clock();
    if (satisfied) {
      if (remaining >=
          _nextMidnight(finishedAt).difference(finishedAt).inSeconds) {
        state.done = true;
      }
      _noteCovered(state, finishedAt, remaining);
      state.failures = 0;
      state.nextAttemptAt = null;
    } else if (rejectedCode != null) {
      // 明确拒绝：当天不再查询或领取，跨天后自动重新评估。
      state.done = true;
      state.failures = 0;
      state.nextAttemptAt = null;
    } else if (authLost) {
      state.failures++;
      state.nextAttemptAt = finishedAt.add(_authBackoff);
    } else if (stopped) {
      state.failures++;
      _backoff(state, finishedAt, _baseBackoff, true);
    } else if (state.coveredUntil == null ||
        !state.coveredUntil!.isAfter(finishedAt)) {
      // 轮次因次数/请求/时间上限结束且仍有缺口：稍后再补，不立即重开。
      state.nextAttemptAt = finishedAt.add(_remainderBackoff);
    }
    await _save(identity, state);
    AppLog.instance.write(
      AppLogLevel.info,
      'reward',
      'Automatic reward round finished',
      data: {
        'identity': identity,
        'requests': requests,
        'successes': successes,
        'remaining': remaining,
        'satisfied': satisfied,
        'done': state.done,
        'stopped': stopped || authLost,
        'failures': state.failures,
        if (rejectedCode != null) 'serverCode': rejectedCode,
      },
      localOnly: true,
      promptUser: false,
    );
  }

  /// 保留“覆盖到何时”：余额扣除缓冲后不超过次日零点。
  void _noteCovered(AutoRewardState state, DateTime at, int remainingSeconds) {
    final seconds = remainingSeconds - bufferSeconds;
    if (seconds <= 0) {
      state.coveredUntil = at;
      return;
    }
    final midnight = _nextMidnight(at);
    final covered = at.add(Duration(seconds: seconds));
    state.coveredUntil = covered.isAfter(midnight) ? midnight : covered;
  }

  void _backoff(
    AutoRewardState state,
    DateTime at,
    Duration base,
    bool exponential,
  ) {
    final exponent = exponential
        ? min(state.failures > 0 ? state.failures - 1 : 0, 3)
        : 0;
    var wait = base * (1 << exponent);
    if (wait > _maxBackoff) wait = _maxBackoff;
    final jitter = Duration(seconds: _random.nextInt(121));
    state.nextAttemptAt = at.add(wait + jitter);
  }

  Duration _gap() {
    final jitter = _random.nextInt(1001);
    return claimGap + Duration(milliseconds: jitter);
  }

  Duration _retryWait() {
    final jitter = _random.nextInt(501);
    return retryDelay + Duration(milliseconds: jitter);
  }

  static String _dayKey(DateTime value) {
    AppLog.instance.trace(
      "lib/services/auto_reward_service.dart::AutoRewardService._dayKey",
    );
    final local = value.toLocal();
    String two(int number) => number.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)}';
  }

  static DateTime _nextMidnight(DateTime value) {
    AppLog.instance.trace(
      "lib/services/auto_reward_service.dart::AutoRewardService._nextMidnight",
    );
    final local = value.toLocal();
    return DateTime(local.year, local.month, local.day + 1);
  }
}

/// 存在账号记录里的每日状态。跨天自动失效。
class AutoRewardState {
  AutoRewardState(this.day);
  factory AutoRewardState.fromJson(Map<String, dynamic>? raw, String today) {
    AppLog.instance.trace(
      "lib/services/auto_reward_service.dart::AutoRewardState.fromJson",
    );
    final state = AutoRewardState(today);
    if (raw == null || raw['day'] != today) return state;
    state.done = raw['done'] == true;
    state.rounds = raw['rounds'] is int ? raw['rounds'] as int : 0;
    state.failures = raw['failures'] is int ? raw['failures'] as int : 0;
    state.coveredUntil = _time(raw['coveredUntil']);
    state.lastAttemptAt = _time(raw['lastAttemptAt']);
    state.nextAttemptAt = _time(raw['nextAttemptAt']);
    return state;
  }

  static DateTime? _time(Object? value) {
    AppLog.instance.trace(
      "lib/services/auto_reward_service.dart::AutoRewardState._time",
    );
    return value is int ? DateTime.fromMillisecondsSinceEpoch(value) : null;
  }

  String day;
  bool done = false;
  int rounds = 0;
  int failures = 0;
  DateTime? coveredUntil;
  DateTime? lastAttemptAt;
  DateTime? nextAttemptAt;

  Map<String, dynamic> toJson() {
    AppLog.instance.trace(
      "lib/services/auto_reward_service.dart::AutoRewardState.toJson",
    );
    return {
      'day': day,
      'done': done,
      'rounds': rounds,
      'failures': failures,
      if (coveredUntil != null)
        'coveredUntil': coveredUntil!.millisecondsSinceEpoch,
      if (lastAttemptAt != null)
        'lastAttemptAt': lastAttemptAt!.millisecondsSinceEpoch,
      if (nextAttemptAt != null)
        'nextAttemptAt': nextAttemptAt!.millisecondsSinceEpoch,
    };
  }
}
