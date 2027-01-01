// SPDX-License-Identifier: AGPL-3.0-or-later
// Port of xmly/rewards.py. No advertisement completion fields are fabricated.
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:synchronized/synchronized.dart';
import 'package:uuid/uuid.dart';

import '../models/xmly_models.dart';
import 'xmly_client.dart';
import 'xmly_crypto.dart';
import "../services/app_log.dart";

/// 一次领取请求的结果。失败不抛出，由调用方决定是否重试。
class RewardOutcome {
  const RewardOutcome({
    this.quota,
    this.grantedSeconds,
    this.errorCode,
    this.serverCode,
    this.serverMessage,
    this.uncertain = false,
    this.authFailed = false,
  });

  /// 最新余额：来自领取响应直接给出的字段，或“领取前余额 + 本次发放时长”。
  final Quota? quota;

  /// 本次发放的听时秒数（响应给出时）。
  final int? grantedSeconds;

  /// 非空表示请求未成功；服务端明确拒绝或传输不确定。
  final String? errorCode;

  /// 服务端业务码（如 10054 会员状态不匹配、10003 参数校验/当日档位已用完）。
  final String? serverCode;

  /// 服务端附带的提示文案（仅用于日志与识别，不直接展示给用户）。
  final String? serverMessage;

  /// 超时/网络等无法确认是否已到账的情况，重发前应先核对余额。
  final bool uncertain;

  /// 登录态已失效，重试没有意义。
  final bool authFailed;
  bool get ok => errorCode == null;

  /// 该账号为会员，不支持领取听时。
  bool get membershipMismatch => serverCode == '10054';

  /// 当日档位已领完或请求参数被拒绝；重试没有意义。
  bool get dailyLimitReached => serverCode == '10003';

  /// 服务端明确拒绝、当天不再重试。
  bool get rejectedForToday => membershipMismatch || dailyLimitReached;
}

/// Manual listening-time claim. Every failure is local-only and returns null.
class XmlyRewards {
  XmlyRewards(this.client, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now {
    AppLog.instance.trace("lib/api/xmly_rewards.dart::XmlyRewards.new");
  }
  final XmlyClient client;
  final DateTime Function() _clock;
  final _lock = Lock();
  static const _salt = '0ab3443b71834b33be675af744d76ef0aaa74cd2b60c4b67';
  static const _path = '/lite-earn/ting/welfare/';

  // 领取响应若直接携带余额或本次发放时长，可省去领取后的 config 查询。
  // 仅在字段名含义明确时采用，其余情况回退到 queryQuota。
  static const _balanceFields = [
    'availableListenDuration',
    'remainDuration',
    'remainingDuration',
    'availableDuration',
    'surplusDuration',
    'leftDuration',
  ];
  static const _grantedFields = [
    'rewardDuration',
    'grantedDuration',
    'gainDuration',
    'awardDuration',
  ];

  String _uid() {
    AppLog.instance.trace("lib/api/xmly_rewards.dart::XmlyRewards._uid");

    final credentials = client.credentials;
    if (!client.accountAvailable || credentials == null) {
      throw XmlyException('login_expired', '领取或查询听时需要有效的登录态');
    }
    if (!RegExp(r'^[1-9][0-9]*$').hasMatch(credentials.uid)) {
      throw XmlyException('auth_required', '登录态缺少有效账号标识');
    }
    return credentials.uid;
  }

  static Map<String, dynamic> _result(Map<String, dynamic> response) {
    AppLog.instance.trace("lib/api/xmly_rewards.dart::XmlyRewards._result");

    final data = response['data'];
    if (data is! Map<String, dynamic> || data['success'] is! bool) {
      throw XmlyException('invalid_response', '福利响应缺少明确结果');
    }
    if (data['success'] != true) {
      final rawCode = data['code'] ?? data['errCode'] ?? data['errorCode'];
      final serverCode = rawCode is int
          ? '$rawCode'
          : rawCode is String
          ? rawCode.trim()
          : null;
      final rawMessage = data['toast'] ?? data['msg'] ?? data['message'];
      final serverMessage = rawMessage is String ? rawMessage.trim() : null;
      throw XmlyException(
        'reward_rejected',
        serverMessage != null && serverMessage.isNotEmpty
            ? serverMessage
            : '福利请求未成功，请在官方 App 检查',
        definitive: true,
        diagnostics: {
          if (serverCode != null && serverCode.isNotEmpty)
            'serverCode': serverCode,
          if (serverMessage != null && serverMessage.isNotEmpty)
            'serverMessage': serverMessage,
        },
      );
    }
    return data;
  }

  Map<String, dynamic> _payload() {
    AppLog.instance.trace("lib/api/xmly_rewards.dart::XmlyRewards._payload");

    final uid = _uid();
    final request = const Uuid().v4();
    final timestamp = _clock().millisecondsSinceEpoch;
    final signature = md5
        .convert(
          utf8.encode('${[request, uid, '$timestamp'].join('&')}&$_salt'),
        )
        .toString();
    return {
      'requestId': request,
      'uid': int.parse(uid),
      'ts': timestamp,
      'signature': signature,
      'ticket': XmlyCrypto.freshTicket(
        client.credentials!,
        attributes: 'b=lite&s=lite_time_reward&u=$uid',
      ),
    };
  }

  static int? _readInt(Map<String, dynamic> data, List<String> fields) {
    AppLog.instance.trace("lib/api/xmly_rewards.dart::XmlyRewards._readInt");

    for (final field in fields) {
      final value = data[field];
      if (value is int && value >= 0) return value;
      if (value is String) {
        final parsed = int.tryParse(value);
        if (parsed != null && parsed >= 0) return parsed;
      }
    }
    return null;
  }

  /// 返回余额，或 null（失败或响应无法确认余额时静默）。
  Future<Quota?> claim() {
    AppLog.instance.trace("lib/api/xmly_rewards.dart::XmlyRewards.claim");
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/api/xmly_rewards.dart::XmlyRewards.claim.closure#1",
      );

      try {
        return await _lock.synchronized(() async {
          AppLog.instance.trace(
            "lib/api/xmly_rewards.dart::XmlyRewards.claim.closure#1.closure#1",
          );

          final outcome = await _attempt();
          if (!outcome.ok) return null;
          if (outcome.quota != null) return outcome.quota;
          return await client.queryQuota();
        });
      } catch (_) {
        return null;
      }
    }, localOnly: true);
  }

  /// 领取一次并返回明细；不自动补查余额，调用方可按需查询。
  Future<RewardOutcome> claimOnce({int? beforeSeconds}) {
    AppLog.instance.trace("lib/api/xmly_rewards.dart::XmlyRewards.claimOnce");
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/api/xmly_rewards.dart::XmlyRewards.claimOnce.closure#1",
      );

      try {
        return await _lock.synchronized(() {
          AppLog.instance.trace(
            "lib/api/xmly_rewards.dart::XmlyRewards.claimOnce.closure#1.closure#1",
          );
          return _attempt(beforeSeconds: beforeSeconds);
        });
      } catch (_) {
        return const RewardOutcome(errorCode: 'unknown', uncertain: true);
      }
    }, localOnly: true);
  }

  Future<RewardOutcome> _attempt({int? beforeSeconds}) async {
    AppLog.instance.trace("lib/api/xmly_rewards.dart::XmlyRewards._attempt");

    final previous = client.cachedQuota;
    try {
      late Map<String, dynamic> data;
      await client.withBalanceChange(() async {
        AppLog.instance.trace(
          "lib/api/xmly_rewards.dart::XmlyRewards._attempt.closure#1",
        );
        data = await _claim();
      });
      final balance = _readInt(data, _balanceFields);
      final granted = _readInt(data, _grantedFields);
      AppLog.instance.write(
        AppLogLevel.info,
        'reward',
        'Claim response decoded',
        data: {
          'fields': data.keys.join(','),
          'balance': balance,
          'granted': granted,
        },
        localOnly: true,
        promptUser: false,
      );
      Quota? quota;
      if (balance != null) {
        // 未确认过设备状态时不能伪造 newDevice，交给调用方走一次查询。
        if (previous != null) {
          quota = Quota(
            remainingSeconds: balance,
            newDevice: previous.newDevice,
            checkedAt: _clock(),
          );
          client.adoptQuota(quota);
        }
      } else if (granted != null && beforeSeconds != null && previous != null) {
        quota = Quota(
          remainingSeconds: beforeSeconds + granted,
          newDevice: previous.newDevice,
          checkedAt: _clock(),
        );
        client.adoptQuota(quota);
      }
      return RewardOutcome(quota: quota, grantedSeconds: granted);
    } on XmlyException catch (error) {
      AppLog.instance.trace(
        "lib/api/xmly_rewards.dart::XmlyRewards._attempt.catch#1",
      );
      final diagnostics = error.diagnostics;
      final serverCode = diagnostics?['serverCode'];
      final serverMessage = diagnostics?['serverMessage'];
      return RewardOutcome(
        errorCode: error.code,
        serverCode: serverCode is String ? serverCode : null,
        serverMessage: serverMessage is String ? serverMessage : null,
        uncertain:
            !error.definitive &&
            const {
              'uncertain',
              'network',
              'timeout',
              'invalid_response',
            }.contains(error.code),
        authFailed: const {
          'login_expired',
          'login_required',
          'auth_required',
        }.contains(error.code),
      );
    } catch (_) {
      return const RewardOutcome(errorCode: 'unknown', uncertain: true);
    }
  }

  Future<Map<String, dynamic>> _claim() async {
    AppLog.instance.trace("lib/api/xmly_rewards.dart::XmlyRewards._claim");

    final payload = _payload();
    client.invalidateQuota();
    // Empty business fields are accepted by the original official protocol;
    // generated identity/signature/ticket are still mandatory. Never replay POST.
    final response = await client.request(
      'POST',
      XmlyClient.welfare,
      '${_path}rewardDuration/ts-${payload['ts']}',
      data: payload,
    );
    return _result(response);
  }
}
