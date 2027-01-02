import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../common/account_label.dart';
import '../common/reward_message.dart';
import '../api/xmly_client.dart';
import '../api/xmly_profile.dart';
import '../api/xmly_login.dart';
import '../common/theme.dart';
import '../common/widgets/app_controls.dart';
import '../common/widgets/app_empty_state.dart';
import '../common/widgets/confirmation_dialog.dart';
import '../common/widgets/logged_network_image.dart';
import '../api/xmly_rewards.dart';
import '../models/xmly_models.dart';
import '../services/account_service.dart';
import '../services/app_log.dart';
import '../storage/app_storage.dart';
import 'geetest_dialog.dart';

// Errors at this surface are deliberately mapped by code, never interpolated
// from raw inputs, transport exceptions, or upstream response messages.
String _accountError(Object error) {
  AppLog.instance.trace("lib/pages/account_page.dart::_accountError");

  final code = error is XmlyException
      ? error.code
      : error is AccountException
      ? error.code
      : '';
  if (code == 'rate_limited' || code == 'sms_cooldown') {
    final retry = error is XmlyException ? error.retryAfter : null;
    return retry != null && retry.inSeconds > 0
        ? '请求过于频繁，请在 ${retry.inSeconds} 秒后重试。'
        : '请求过于频繁，请稍后重试。';
  }
  return switch (code) {
    'invalid_credentials' => '登录信息格式不正确，请检查令牌和原设备 ID。',
    'login_expired' ||
    'login_required' ||
    'auth_required' => '登录信息无效或已过期，请重新登录。',
    'invalid_mobile' => '请输入有效手机号（6–18 位数字，可含国际区号 +）。',
    'invalid_code' => '短信验证码须为 4–8 位数字。',
    'sms_verify_rejected' => '验证码未通过，请检查后重试；最多尝试 5 次。',
    'sms_send_rejected' => '短信发送未成功，请在官方 App 检查后再试。',
    'quick_login_rejected' => '登录未成功，请重新进行短信验证。',
    'invalid_captcha' || 'captcha_reused' => '安全验证无效或已使用，请重新验证。',
    'challenge_expired' || 'challenge_invalid' => '短信验证已过期或失效，请重新发送。',
    'network' || 'network_error' || 'http_error' => '连接失败或超时，请检查网络。短信不会自动重发。',
    'uncertain' => '请求结果未知，请先在官方 App 核对，不要重复领取。',
    'reward_rejected' => '领取未成功，请在官方 App 检查。',
    'integration_required' => '暂时无法安全切换账号，原账号已保留。',
    'credential_write_failed' => '安全凭据保存失败，原账号已保留。',
    'credential_mismatch' => '请导入该账号的 Cookie，并保留原设备 ID；其他账号不能恢复此记录。',
    'credential_read_failed' ||
    'credential_missing' ||
    'credential_invalid' => '无法读取登录信息，请重新导入原账号。',
    'paused' => '账号正在切换，请稍后重试。',
    _ => '操作未完成，原资料已保留。请检查网络或稍后重试。',
  };
}

void _recordAccountError(Object error, StackTrace stack) {
  AppLog.instance.trace("lib/pages/account_page.dart::_recordAccountError");

  final code = error is XmlyException
      ? error.code
      : error is AccountException
      ? error.code
      : null;
  if ((error is StorageException &&
          const {'too_large', 'secret_in_state'}.contains(error.code)) ||
      const {
        'invalid_credentials',
        'invalid_mobile',
        'invalid_code',
        'invalid_captcha',
        'captcha_reused',
        'challenge_expired',
        'challenge_invalid',
        'sms_cooldown',
        'not_loaded',
        'quota_invalid',
        'archive_invalid',
        'sms_verify_rejected',
        'sms_send_rejected',
        'quick_login_rejected',
        'login_expired',
        'login_required',
        'auth_required',
        'rate_limited',
        'uncertain',
        'reward_rejected',
        'credential_mismatch',
        'credential_missing',
        'missing',
        'paused',
        'closed',
        'request_cancelled',
        'client_closed',
      }.contains(code) ||
      AppLog.instance.errorWasRecorded(error))
    return;
  AppLog.instance.write(
    AppLogLevel.error,
    'account',
    'Account action failed',
    error: error,
    stackTrace: stack,
    promptUser: true,
  );
}

Future<bool> _confirm(
  BuildContext context,
  String title,
  String message, {
  String action = '确认',
}) {
  AppLog.instance.trace("lib/pages/account_page.dart::_confirm");
  return showConfirmationDialog(
    context,
    Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
    content: SingleChildScrollView(child: Text(message)),
    confirmLabel: action,
  );
}

class _ClaimResult {
  const _ClaimResult(this.outcome, this.quota);
  final RewardOutcome outcome;
  final Quota? quota;
}

class AccountPage extends StatefulWidget {
  const AccountPage({
    required this.storage,
    required this.accounts,
    this.onChanged,
    this.updates,
    this.queryQuota,
    this.embedded = false,
    super.key,
  });

  final AppStorage storage;
  final AccountService accounts;
  final VoidCallback? onChanged;
  final Listenable? updates;
  final Future<Quota?> Function(String identity)? queryQuota;

  /// 宽屏（设置页右侧分栏）外层没有导航栏，需要页内标题；
  /// 窄屏是一个带 AppTopBar 的路由，再画一遍标题就重复了。
  final bool embedded;

  @override
  State<AccountPage> createState() {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::AccountPage.createState",
    );
    return _AccountPageState();
  }
}

class _AccountPageState extends State<AccountPage> {
  XmlyLogin get _login {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_AccountPageState._login.get",
    );
    return widget.accounts.smsLogin;
  }

  bool _busy = false;
  String? _error;
  late String _viewKey;
  final _profiles = <String, PublicProfile>{};
  final _profileClients = <String, XmlyClient>{};
  final _profileRequests = <String, XmlyClient>{};

  bool get _autoClaim {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_AccountPageState._autoClaim.get",
    );
    return (widget.storage.state['settings'] as Map)['autoClaim'] == true;
  }

  String _accountViewKey() {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_AccountPageState._accountViewKey",
    );

    final records = widget.storage.state['accounts'] as Map;
    return jsonEncode([
      widget.accounts.primaryAccountId,
      widget.accounts.activeClient?.identity,
      widget.accounts.accountIds,
      _autoClaim,
      for (final identity in widget.accounts.accountIds)
        [
          identity,
          if (records[identity] case final Map record)
            for (final field in ['uid', 'deviceHint', 'quota']) record[field],
        ],
    ]);
  }

  @override
  void initState() {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_AccountPageState.initState",
    );

    super.initState();
    _viewKey = _accountViewKey();
    widget.updates?.addListener(_changed);
    _refreshProfiles();
  }

  @override
  void didUpdateWidget(covariant AccountPage oldWidget) {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_AccountPageState.didUpdateWidget",
    );

    super.didUpdateWidget(oldWidget);
    if (oldWidget.updates != widget.updates) {
      oldWidget.updates?.removeListener(_changed);
      widget.updates?.addListener(_changed);
    }
    if (oldWidget.accounts != widget.accounts ||
        oldWidget.storage != widget.storage) {
      _profiles.clear();
      _profileClients.clear();
      _profileRequests.clear();
    }
    _refreshProfiles();
    _viewKey = _accountViewKey();
  }

  void _changed() {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_AccountPageState._changed",
    );

    if (!mounted) return;
    _refreshProfiles();
    final key = _accountViewKey();
    if (key != _viewKey)
      setState(() {
        AppLog.instance.trace(
          "lib/pages/account_page.dart::_AccountPageState._changed.closure#1",
        );
        _viewKey = key;
      });
  }

  void _refreshProfiles({String? identity}) {
    AppLog.instance.trace(
      'lib/pages/account_page.dart::_AccountPageState._refreshProfiles',
    );
    if (!mounted) return;
    final accounts = widget.accounts;
    final ids = accounts.accountIds;
    final visibleIds = {...ids, ...accounts.missingCredentialAccountIds};
    _profiles.removeWhere((id, _) {
      AppLog.instance.trace(
        'lib/pages/account_page.dart::_AccountPageState._refreshProfiles.closure#1',
      );
      return !visibleIds.contains(id);
    });
    _profileClients.removeWhere((id, _) {
      AppLog.instance.trace(
        'lib/pages/account_page.dart::_AccountPageState._refreshProfiles.closure#2',
      );
      return !ids.contains(id);
    });
    _profileRequests.removeWhere((id, _) {
      AppLog.instance.trace(
        'lib/pages/account_page.dart::_AccountPageState._refreshProfiles.closure#3',
      );
      return !ids.contains(id);
    });
    final records = widget.storage.state['accounts'] as Map;
    for (final id in ids) {
      final record = records[id];
      final uid = record is Map ? record['uid'] : null;
      if (uid is! String) continue;
      final client = accounts.clientFor(id);
      if (identical(_profileClients[id], client) &&
          (id != identity || identical(_profileRequests[id], client))) {
        continue;
      }
      _profileClients[id] = client;
      _profileRequests[id] = client;
      unawaited(_loadProfile(id, uid, client, accounts));
    }
  }

  Future<void> _loadProfile(
    String identity,
    String uid,
    XmlyClient client,
    AccountService accounts,
  ) async {
    AppLog.instance.trace(
      'lib/pages/account_page.dart::_AccountPageState._loadProfile',
    );
    try {
      final profile = await XmlyProfile(client).load(uid);
      if (!mounted ||
          widget.accounts != accounts ||
          !identical(_profileRequests[identity], client)) {
        return;
      }
      final record = (widget.storage.state['accounts'] as Map)[identity];
      if (record is! Map || record['uid'] != profile.uid) return;
      setState(() {
        AppLog.instance.trace(
          'lib/pages/account_page.dart::_AccountPageState._loadProfile.closure#1',
        );
        final previous = _profiles[identity];
        _profiles[identity] = PublicProfile(
          uid: profile.uid,
          nickname: profile.nickname ?? previous?.nickname,
          avatarUrl: profile.avatarUrl ?? previous?.avatarUrl,
        );
      });
      final nickname = profile.nickname?.trim();
      if (nickname != null && nickname.isNotEmpty) {
        try {
          await widget.storage.transaction((state) {
            final accounts = state['accounts'];
            final current = accounts is Map ? accounts[identity] : null;
            if (current is Map && current['uid'] == profile.uid) {
              current['nickname'] = nickname;
              current['nicknameCheckedAt'] = DateTime.now()
                  .toUtc()
                  .millisecondsSinceEpoch;
            }
          });
        } catch (_) {
          // 昵称缓存失败不影响账号操作，下一次刷新会再补。
        }
      }
    } catch (error, stack) {
      if (!AppLog.instance.errorWasRecorded(error)) {
        AppLog.instance.write(
          AppLogLevel.warning,
          'account',
          'Optional public account profile unavailable',
          data: {'uid': uid},
          error: error,
          stackTrace: stack,
          promptUser: false,
        );
      }
    } finally {
      if (identical(_profileRequests[identity], client)) {
        _profileRequests.remove(identity);
      }
    }
  }

  @override
  void dispose() {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_AccountPageState.dispose",
    );

    widget.updates?.removeListener(_changed);
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_AccountPageState._run",
    );
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/pages/account_page.dart::_AccountPageState._run.closure#1",
      );

      if (_busy) return;
      setState(() {
        AppLog.instance.trace(
          "lib/pages/account_page.dart::_AccountPageState._run.closure#1.closure#1",
        );

        _busy = true;
        _error = null;
      });
      try {
        await action();
        _refreshProfiles();
        widget.onChanged?.call();
      } catch (error, stack) {
        _recordAccountError(error, stack);
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/account_page.dart::_AccountPageState._run.closure#1.closure#2",
            );
            _error = _accountError(error);
          });
      } finally {
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/account_page.dart::_AccountPageState._run.closure#1.closure#3",
            );
            _busy = false;
          });
      }
    });
  }

  Future<void> _openImport({String? recoveryIdentity}) async {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_AccountPageState._openImport",
    );

    final onChanged = widget.onChanged;
    final changed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) {
        AppLog.instance.trace(
          "lib/pages/account_page.dart::_AccountPageState._openImport.closure#1",
        );
        return _CredentialDialog(
          accounts: widget.accounts,
          recoveryIdentity: recoveryIdentity,
        );
      },
    );
    if (changed != true) return;
    onChanged?.call();
    if (mounted) {
      _refreshProfiles();
      setState(() {
        AppLog.instance.trace(
          "lib/pages/account_page.dart::_AccountPageState._openImport.closure#2",
        );
        _error = null;
      });
    }
  }

  Future<void> _openSms() async {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_AccountPageState._openSms",
    );

    final onChanged = widget.onChanged;
    final changed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) {
        AppLog.instance.trace(
          "lib/pages/account_page.dart::_AccountPageState._openSms.closure#1",
        );
        return _SmsLoginDialog(
          accounts: widget.accounts,
          dataDirectory: widget.storage.directory,
          login: _login,
        );
      },
    );
    if (changed != true) return;
    onChanged?.call();
    if (mounted) {
      _refreshProfiles();
      setState(() {
        AppLog.instance.trace(
          "lib/pages/account_page.dart::_AccountPageState._openSms.closure#2",
        );
        _error = null;
      });
    }
  }

  Future<void> _storeQuota(String identity, Quota quota) {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_AccountPageState._storeQuota",
    );
    return widget.storage.transaction((state) {
      AppLog.instance.trace(
        "lib/pages/account_page.dart::_AccountPageState._storeQuota.closure#1",
      );

      final record = (state['accounts'] as Map)[identity];
      if (record is Map && record['credentialRef'] is String)
        record['quota'] = quota.toJson();
    });
  }

  Future<void> _quota(String identity) {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_AccountPageState._quota",
    );
    return _run(() async {
      AppLog.instance.trace(
        "lib/pages/account_page.dart::_AccountPageState._quota.closure#1",
      );

      final quota = await widget.accounts.runWithAccount<Quota?>(identity, (
        client,
      ) {
        AppLog.instance.trace(
          "lib/pages/account_page.dart::_AccountPageState._quota.closure#1.closure#1",
        );
        return widget.queryQuota?.call(identity) ?? client.queryQuota();
      });
      if (quota == null) return;
      await _storeQuota(identity, quota);
      _refreshProfiles(identity: identity);
    });
  }

  Quota? _storedQuota(String identity) {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_AccountPageState._storedQuota",
    );
    final accounts = widget.storage.state['accounts'];
    final record = accounts is Map ? accounts[identity] : null;
    final raw = record is Map ? record['quota'] : null;
    if (raw is! Map) return null;
    try {
      return Quota.fromJson(Map<String, dynamic>.from(raw));
    } catch (_) {
      return null;
    }
  }

  Future<void> _claim(String identity, String uid) async {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_AccountPageState._claim",
    );
    await _run(() async {
      AppLog.instance.trace(
        "lib/pages/account_page.dart::_AccountPageState._claim.closure#1",
      );

      final result = await widget.accounts.runWithAccount<_ClaimResult>(
        identity,
        (client) async {
          AppLog.instance.trace(
            "lib/pages/account_page.dart::_AccountPageState._claim.closure#1.closure#1",
          );
          // 带上已有余额（包括本地核验过的记录），领取响应若直接返回最新余额
          // 就能立即采用，无需为“不知道设备状态”再补查一次 config。
          Quota? previous = client.cachedQuota;
          if (previous == null) {
            previous = _storedQuota(identity);
            if (previous != null) client.adoptQuota(previous);
          }
          final outcome = await XmlyRewards(client)
              .claimOnce(beforeSeconds: previous?.remainingSeconds);
          Quota? quota = outcome.quota;
          if (outcome.ok || outcome.dailyLimitReached) {
            // 领取成功但响应未带余额，或当日档位已发完需要核对是否满额时，
            // 补查一次最新余额；失败不影响已拿到的结果。
            if (quota == null) {
              try {
                quota = await client.queryQuota();
              } catch (_) {
                // 补查失败时沿用已有结果与提示。
              }
            }
          }
          return _ClaimResult(outcome, quota);
        },
      );
      if (result.quota != null) await _storeQuota(identity, result.quota!);
      _refreshProfiles(identity: identity);
      if (result.outcome.ok) {
        _notify(rewardSuccessMessage(result.quota));
      } else {
        AppLog.instance.write(
          AppLogLevel.info,
          'reward',
          'Manual reward claim rejected',
          data: {
            'identity': identity,
            'error': result.outcome.errorCode,
            'serverCode': result.outcome.serverCode,
            'serverMessage': result.outcome.serverMessage,
            'uncertain': result.outcome.uncertain,
          },
          localOnly: true,
          promptUser: false,
        );
        _notify(
          rewardFailureMessage(
            result.outcome,
            remainingSeconds: result.quota?.remainingSeconds,
          ),
        );
      }
    });
  }

  Future<void> _toggleAuto(bool value) async {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_AccountPageState._toggleAuto",
    );

    if (value &&
        (!await _confirm(
              context,
              '开启自动领取',
              '对所有已登录账号生效：当天首次使用时查询剩余听时，不足当天所需时长时自动补领；当天已足够则不再查询。领取失败会自动重试一次，仍失败则稍后重试。',
              action: '开启',
            ) ||
            !mounted))
      return;
    await _run(() {
      AppLog.instance.trace(
        "lib/pages/account_page.dart::_AccountPageState._toggleAuto.closure#1",
      );
      return widget.storage.transaction((state) {
        AppLog.instance.trace(
          "lib/pages/account_page.dart::_AccountPageState._toggleAuto.closure#1.closure#1",
        );
        (state['settings'] as Map)['autoClaim'] = value;
      });
    });
  }

  Future<void> _remove(String identity, String uid) async {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_AccountPageState._remove",
    );

    if (!await _confirm(
          context,
          '移除此账号',
          '移除账号「${accountLabel(widget.storage, identity)}」的登录信息？已有扣时记录会保留。移除主账号时会优先选取剩余可用账号作为主账号。',
          action: '移除',
        ) ||
        !mounted)
      return;
    await _run(() {
      AppLog.instance.trace(
        "lib/pages/account_page.dart::_AccountPageState._remove.closure#1",
      );
      return widget.accounts.remove(identity);
    });
  }

  void _notify(String message) {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_AccountPageState._notify",
    );
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 3)),
    );
  }

  Future<void> _copyDeviceId(String deviceId) async {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_AccountPageState._copyDeviceId",
    );
    await Clipboard.setData(ClipboardData(text: deviceId));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(content: Text('已复制设备号'), duration: Duration(seconds: 2)),
    );
  }

  Widget _account(String identity, Map record) {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_AccountPageState._account",
    );

    final uid =
        record['uid'] is String &&
            RegExp(r'^[0-9]{1,20}$').hasMatch(record['uid'])
        ? record['uid'] as String
        : '未知';
    final rawHint = record['deviceHint'];
    final hint =
        rawHint is String &&
            RegExp(r'^(?:\*{4}|…[A-Za-z0-9_.:\-]{4})$').hasMatch(rawHint)
        ? rawHint
        : '****';
    final primary = widget.accounts.primaryAccountId == identity;
    final missing = widget.accounts.missingCredentialAccountIds.contains(
      identity,
    );
    final active = widget.accounts.activeClient?.identity == identity;
    final quota = record['quota'];
    Quota? verified;
    try {
      if (quota is Map)
        verified = Quota.fromJson(Map<String, dynamic>.from(quota));
    } catch (error, stack) {
      AppLog.instance.write(
        AppLogLevel.warning,
        'account',
        'Stored quota unavailable',
        error: error,
        stackTrace: stack,
        promptUser: false,
      );
    }
    final remaining = verified?.remainingSeconds;
    final checked = verified?.checkedAt.toLocal();
    final profile = _profiles[identity];
    final avatar = profile?.avatarUrl;
    final nickname = profile?.nickname?.replaceAll(RegExp(r'\s+'), ' ').trim();
    final cached = record['nickname'];
    final cachedName = cached is String
        ? cached.replaceAll(RegExp(r'\s+'), ' ').trim()
        : '';
    final displayName = nickname != null && nickname.isNotEmpty
        ? nickname
        : cachedName.isNotEmpty
        ? cachedName
        : accountLabel(widget.storage, identity);
    final fullDevice = widget.accounts.deviceIdFor(identity);
    final palette = AppPalette.of(context);
    Widget tag(String label) {
      AppLog.instance.trace(
        "lib/pages/account_page.dart::_AccountPageState._account.tag",
      );
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: palette.accentSoft,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 8.5,
            height: 1.2,
            fontWeight: FontWeight.w600,
            color: palette.accent,
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: AppGroup(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 13),
            child: Row(
              children: [
                ClipOval(
                  child: SizedBox.square(
                    dimension: 42,
                    child: avatar == null
                        ? Icon(
                            Icons.account_circle_outlined,
                            size: 42,
                            color: palette.textFaint,
                          )
                        : Image(
                            image: LoggedNetworkImage(avatar.toString()),
                            fit: BoxFit.cover,
                            errorBuilder: (context, error, stack) {
                              AppLog.instance.trace(
                                "lib/pages/account_page.dart::_AccountPageState._account.closure#1",
                              );
                              return Icon(
                                Icons.account_circle_outlined,
                                size: 40,
                                color: palette.textFaint,
                              );
                            },
                          ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                height: 1.3,
                                fontWeight: FontWeight.w600,
                                color: palette.textPrimary,
                              ),
                            ),
                          ),
                          if (primary) ...[
                            const SizedBox(width: 6),
                            tag('主账号'),
                          ],
                          if (active && !primary) ...[
                            const SizedBox(width: 6),
                            tag('当前使用'),
                          ],
                          if (!primary || !active) ...[
                            const SizedBox(width: 6),
                            Flexible(
                              child: Tooltip(
                                message: primary ? '切回主账号' : '设为主账号',
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(4),
                                  onTap: _busy
                                      ? null
                                      : () {
                                          AppLog.instance.trace(
                                            "lib/pages/account_page.dart::_AccountPageState._account.closure#5",
                                          );
                                          _run(() {
                                            AppLog.instance.trace(
                                              "lib/pages/account_page.dart::_AccountPageState._account.closure#5.closure#1",
                                            );
                                            return widget.accounts.setPrimary(
                                              identity,
                                            );
                                          });
                                        },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      border: Border.all(
                                        color: palette.accent.withValues(
                                          alpha: 0.55,
                                        ),
                                      ),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      primary ? '切回主账号' : '设为主账号',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 8.5,
                                        height: 1.2,
                                        fontWeight: FontWeight.w600,
                                        color: palette.accent,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 4),
                      if (fullDevice == null)
                        Text(
                          '设备 $hint',
                          style: TextStyle(
                            fontSize: 11.5,
                            height: 1.3,
                            color: palette.textFaint,
                          ),
                        )
                      else
                        Tooltip(
                          message: '点击复制设备号',
                          child: InkWell(
                            borderRadius: BorderRadius.circular(4),
                            onTap: () {
                              AppLog.instance.trace(
                                "lib/pages/account_page.dart::_AccountPageState._account.copyDevice",
                              );
                              _copyDeviceId(fullDevice);
                            },
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Text(
                                    '设备 $fullDevice',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      height: 1.4,
                                      color: palette.textFaint,
                                    ),
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.only(left: 4),
                                  child: Icon(
                                    Icons.copy_rounded,
                                    size: 12,
                                    color: palette.textFaint,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (missing) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 13, 14, 12),
              child: Text(
                '安全凭据缺失，可重新导入原账号或移除登录记录。已有资料、下载和扣时记录均已保留。',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.6,
                  color: palette.textSecondary,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: _busy
                        ? null
                        : () {
                            AppLog.instance.trace(
                              "lib/pages/account_page.dart::_AccountPageState._account.closure#2",
                            );
                            _openImport(recoveryIdentity: identity);
                          },
                    icon: const Icon(Icons.key, size: 18),
                    label: const Text('恢复此账号登录'),
                  ),
                  OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () {
                            AppLog.instance.trace(
                              "lib/pages/account_page.dart::_AccountPageState._account.closure#3",
                            );
                            _remove(identity, uid);
                          },
                    child: const Text('移除'),
                  ),
                ],
              ),
            ),
          ] else ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 13, 14, 0),
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      remaining == null
                          ? '可用听时：未核验'
                          : '可用听时：${remaining ~/ 3600} 小时 ${(remaining % 3600) ~/ 60} 分 ${remaining % 60} 秒',
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.35,
                        fontWeight: FontWeight.w600,
                        color: palette.textPrimary,
                      ),
                    ),
                  ),
                  if (remaining != null) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: palette.sunken,
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        '已核对',
                        style: TextStyle(
                          fontSize: 9.5,
                          height: 1.2,
                          color: palette.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (checked != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 4, 14, 0),
                child: Text(
                  '核验于 ${checked.toString().split('.').first}',
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.3,
                    color: palette.textFaint,
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
              child: Row(
                children: [
                  OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () {
                            AppLog.instance.trace(
                              "lib/pages/account_page.dart::_AccountPageState._account.closure#6",
                            );
                            _quota(identity);
                          },
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      minimumSize: const Size(0, 36),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text('查询听时'),
                  ),
                  const SizedBox(width: 6),
                  FilledButton(
                    onPressed: _busy
                        ? null
                        : () {
                            AppLog.instance.trace(
                              "lib/pages/account_page.dart::_AccountPageState._account.closure#7",
                            );
                            _claim(identity, uid);
                          },
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      minimumSize: const Size(0, 36),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text('领取一次'),
                  ),
                  const SizedBox(width: 6),
                  OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () {
                            AppLog.instance.trace(
                              "lib/pages/account_page.dart::_AccountPageState._account.closure#4",
                            );
                            _openImport(recoveryIdentity: identity);
                          },
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      minimumSize: const Size(0, 36),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text('更新登录'),
                  ),
                  const SizedBox(width: 6),
                  OutlinedButton(
                    onPressed: _busy
                        ? null
                        : () {
                            AppLog.instance.trace(
                              "lib/pages/account_page.dart::_AccountPageState._account.closure#9",
                            );
                            _remove(identity, uid);
                          },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Theme.of(context).colorScheme.error,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      minimumSize: const Size(0, 36),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text('移除'),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_AccountPageState.build",
    );

    _viewKey = _accountViewKey();
    final records = widget.storage.state['accounts'] as Map;
    final ids = [
      ...widget.accounts.accountIds,
      ...widget.accounts.missingCredentialAccountIds,
    ];
    final palette = AppPalette.of(context);
    return PopScope(
      canPop: !_busy,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: EdgeInsets.all(
              MediaQuery.sizeOf(context).width < 320 ? 8 : 16,
            ),
            children: [
              if (widget.embedded)
                Padding(
                  padding: const EdgeInsets.fromLTRB(2, 6, 2, 4),
                  child: Text(
                    '账号与听时',
                    style: TextStyle(
                      fontSize: 17,
                      height: 1.28,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -.2,
                      color: palette.textPrimary,
                    ),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 0, 2, 16),
                child: Text(
                  '多账号并存、切换与听时领取',
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.4,
                    color: palette.textFaint,
                  ),
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Container(
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFDF3F2),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: const Color(0xFFB03A32).withValues(alpha: .14),
                      ),
                    ),
                    child: Text(
                      _error!,
                      style: const TextStyle(
                        fontSize: 12,
                        height: 1.6,
                        color: Color(0xFF9E3329),
                      ),
                    ),
                  ),
                ),
              if (_busy)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: LinearProgressIndicator(),
                ),
              for (final id in ids)
                if (records[id] is Map) _account(id, records[id] as Map),
              if (ids.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: AppEmptyState(
                    icon: Icons.person_add_alt_1_outlined,
                    title: '还没有登录账号',
                    description: '登录后可使用收藏、订阅与听时领取等完整功能。',
                    primaryLabel: 'Cookie 登录',
                    onPrimary: _busy ? null : _openImport,
                    secondaryLabel: '短信登录',
                    onSecondary: _busy ? null : _openSms,
                    scrollable: false,
                  ),
                ),
              AppGroup(
                title: '登录方式',
                children: [
                  AppFieldRow(
                    title: '短信登录',
                    caption: '手机号 + 验证码，需先完成安全验证',
                    onTap: _busy ? null : _openSms,
                    child: Icon(
                      Icons.chevron_right,
                      color: palette.textFaint,
                      size: 20,
                    ),
                  ),
                  AppFieldRow(
                    title: 'Cookie 登录',
                    caption: '粘贴 Cookie 或请求头，自动提取字段',
                    onTap: _busy ? null : _openImport,
                    child: Icon(
                      Icons.chevron_right,
                      color: palette.textFaint,
                      size: 20,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              AppGroup(
                children: [
                  AppFieldRow(
                    title: '自动领取听时',
                    caption: '每天首次使用时按当天剩余时间自动补足，余额足够当天不再领取',
                    child: Switch(
                      value: _autoClaim,
                      onChanged: _busy ? null : _toggleAuto,
                    ),
                  ),
                ],
                note: '主账号用于默认请求；切换失败时原账号保留',
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }
}

class _CredentialDialog extends StatefulWidget {
  const _CredentialDialog({required this.accounts, this.recoveryIdentity});
  final AccountService accounts;
  final String? recoveryIdentity;
  @override
  State<_CredentialDialog> createState() {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_CredentialDialog.createState",
    );
    return _CredentialDialogState();
  }
}

class _CredentialDialogState extends State<_CredentialDialog> {
  final _cookie = TextEditingController();
  bool _primary = true, _busy = false;
  String? _error;
  bool _switchBlocked = false;

  @override
  void dispose() {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_CredentialDialogState.dispose",
    );

    _cookie.clear();
    _cookie.dispose();
    super.dispose();
  }

  Future<void> _save() {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_CredentialDialogState._save",
    );
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/pages/account_page.dart::_CredentialDialogState._save.closure#1",
      );

      if (_busy) return;
      setState(() {
        AppLog.instance.trace(
          "lib/pages/account_page.dart::_CredentialDialogState._save.closure#1.closure#1",
        );

        _busy = true;
        _error = null;
        _switchBlocked = false;
      });
      try {
        final candidate = Credentials.parse(_cookie.text);
        await widget.accounts.commit(
          candidate,
          makePrimary: _primary,
          recoveryIdentity: widget.recoveryIdentity,
        );
        if (mounted) Navigator.pop(context, true);
      } catch (error, stack) {
        _recordAccountError(error, stack);
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/account_page.dart::_CredentialDialogState._save.closure#1.closure#2",
            );
            _error = _accountError(error);
            _switchBlocked =
                error is AccountException && error.code == 'unsettled' ||
                error is XmlyException && error.code == 'usage_uncertain';
          });
      } finally {
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/account_page.dart::_CredentialDialogState._save.closure#1.closure#3",
            );
            _busy = false;
          });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_CredentialDialogState.build",
    );
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: Text(
          widget.recoveryIdentity == null ? 'Cookie 登录' : '恢复原账号登录',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _cookie,
                  enabled: !_busy,
                  minLines: 4,
                  maxLines: 8,
                  keyboardType: TextInputType.multiline,
                  autocorrect: false,
                  // 不设 enableSuggestions:false：该标志会让国产 ROM 将字段判定
                  // 为隐私输入并强制弹出系统安全键盘，导致 Cookie 无法粘贴。
                  smartDashesType: SmartDashesType.disabled,
                  smartQuotesType: SmartQuotesType.disabled,
                  enableIMEPersonalizedLearning: false,
                  inputFormatters: [LengthLimitingTextInputFormatter(65536)],
                  decoration: const InputDecoration(
                    // 不覆盖全局输入框主题：跟随应用的填充式样式（无描边）。
                    hintText: '1&_token=UID&令牌; 1&_device=android&设备ID&3.4.10;',
                    helperText: '可粘贴多行 Cookie 或请求头，自动提取登录字段',
                    hintMaxLines: 2,
                    helperMaxLines: 3,
                  ),
                ),
                if (widget.recoveryIdentity != null)
                  const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: Text('使用原账号和原设备 ID。恢复后保留主账号选择；结果未知的扣时仍需核对。'),
                  )
                else
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('设为主账号'),
                    value: _primary,
                    onChanged: _busy
                        ? null
                        : (value) {
                            AppLog.instance.trace(
                              "lib/pages/account_page.dart::_CredentialDialogState.build.closure#1",
                            );
                            setState(() {
                              AppLog.instance.trace(
                                "lib/pages/account_page.dart::_CredentialDialogState.build.closure#1.closure#1",
                              );
                              _primary = value!;
                            });
                          },
                  ),
                if (_error != null)
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                if (_switchBlocked && widget.recoveryIdentity == null)
                  const Text('仅添加新账号时，可取消勾选“设为主账号”后重试。'),
                if (_busy) const LinearProgressIndicator(),
              ],
            ),
          ),
        ),
        actions: [
          OutlinedButton(
            onPressed: _busy
                ? null
                : () {
                    AppLog.instance.trace(
                      "lib/pages/account_page.dart::_CredentialDialogState.build.closure#2",
                    );
                    Navigator.pop(context);
                  },
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: _busy ? null : _save,
            child: const Text('核验并保存'),
          ),
        ],
      ),
    );
  }
}

class _SmsLoginDialog extends StatefulWidget {
  const _SmsLoginDialog({
    required this.accounts,
    required this.dataDirectory,
    required this.login,
  });
  final AccountService accounts;
  final String dataDirectory;
  final XmlyLogin login;
  @override
  State<_SmsLoginDialog> createState() {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_SmsLoginDialog.createState",
    );
    return _SmsLoginDialogState();
  }
}

class _SmsLoginDialogState extends State<_SmsLoginDialog> {
  XmlyLogin get _login {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_SmsLoginDialogState._login.get",
    );
    return widget.login;
  }

  final _phone = TextEditingController(), _code = TextEditingController();
  final _watch = Stopwatch()..start();
  Timer? _timer;
  Duration _expiresAt = Duration.zero;
  String? _challenge, _error;
  Credentials? _candidate;
  bool _busy = false, _committing = false, _primary = true, _cancelled = false;
  bool _switchBlocked = false;

  int get _cooldown {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_SmsLoginDialogState._cooldown.get",
    );
    return _login.smsCooldownSeconds(_phone.text.trim());
  }

  void _invalidate() {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_SmsLoginDialogState._invalidate",
    );

    _cancelled = true;
    _login.clear();
    _challenge = null;
    _candidate = null;
    _phone.clear();
    _code.clear();
  }

  @override
  void initState() {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_SmsLoginDialogState.initState",
    );

    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      AppLog.instance.trace(
        "lib/pages/account_page.dart::_SmsLoginDialogState.initState.closure#1",
      );

      if (!mounted || _candidate != null) return;
      if (_challenge != null && _watch.elapsed >= _expiresAt && !_committing) {
        _login.clear();
        _challenge = null;
        _code.clear();
        _error = '短信验证已过期，请重新发送。';
      }
      setState(() {
        AppLog.instance.trace(
          "lib/pages/account_page.dart::_SmsLoginDialogState.initState.closure#1.closure#1",
        );
      });
    });
  }

  @override
  void dispose() {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_SmsLoginDialogState.dispose",
    );

    _timer?.cancel();
    _login.clear();
    _watch.stop();
    _challenge = null;
    _candidate = null;
    _phone.clear();
    _code.clear();
    _phone.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _send() {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_SmsLoginDialogState._send",
    );
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/pages/account_page.dart::_SmsLoginDialogState._send.closure#1",
      );

      if (_busy || _cancelled || _candidate != null || _cooldown > 0) return;
      final mobile = _phone.text.trim();
      if (!RegExp(r'^\+?[0-9]{6,18}$').hasMatch(mobile)) {
        setState(() {
          AppLog.instance.trace(
            "lib/pages/account_page.dart::_SmsLoginDialogState._send.closure#1.closure#1",
          );
          _error = '请输入有效手机号（6–18 位数字，可含国际区号 +）。';
        });
        return;
      }
      setState(() {
        AppLog.instance.trace(
          "lib/pages/account_page.dart::_SmsLoginDialogState._send.closure#1.closure#2",
        );

        _busy = true;
        _error = null;
      });
      try {
        final geetest = await GeetestDialog.show(
          context,
          captchaId: _login.config()['captcha_id'] as String,
          dataDirectory: widget.dataDirectory,
        );
        if (!mounted || _cancelled || geetest == null) return;
        if (!await _confirm(
              context,
              '发送短信',
              '向尾号 ${mobile.substring(mobile.length - 4)} 的手机号发送登录验证码？180 秒内不可重发。',
              action: '发送短信',
            ) ||
            !mounted ||
            _cancelled)
          return;
        // Keep the current code usable until the replacement send is confirmed.
        _login.clear();
        _challenge = null;
        _code.clear();
        final response = await _login.sendSms(mobile, geetest);
        if (!mounted || _cancelled) return;
        _challenge = response['challenge_id'] as String;
        _expiresAt = _watch.elapsed + const Duration(seconds: 600);
      } catch (error, stack) {
        _recordAccountError(error, stack);
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/account_page.dart::_SmsLoginDialogState._send.closure#1.closure#3",
            );
            _error = _accountError(error);
          });
      } finally {
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/account_page.dart::_SmsLoginDialogState._send.closure#1.closure#4",
            );
            _busy = false;
          });
      }
    });
  }

  Future<void> _verify() {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_SmsLoginDialogState._verify",
    );
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/pages/account_page.dart::_SmsLoginDialogState._verify.closure#1",
      );

      final challenge = _challenge;
      if (_busy || _cancelled || (_candidate == null && challenge == null))
        return;
      setState(() {
        AppLog.instance.trace(
          "lib/pages/account_page.dart::_SmsLoginDialogState._verify.closure#1.closure#1",
        );

        _busy = true;
        _error = null;
        _switchBlocked = false;
      });
      try {
        var candidate = _candidate;
        if (candidate == null) {
          candidate = await _login.verifySms(challenge!, _code.text.trim());
          if (!mounted || _cancelled) return;
          _candidate = candidate;
          _code.clear();
          _phone.clear();
          _challenge = null;
        }
        setState(() {
          AppLog.instance.trace(
            "lib/pages/account_page.dart::_SmsLoginDialogState._verify.closure#1.closure#2",
          );
          _committing = true;
        });
        await widget.accounts.commit(candidate, makePrimary: _primary);
        _candidate = null;
        if (mounted) Navigator.pop(context, true);
      } catch (error, stack) {
        _recordAccountError(error, stack);
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/account_page.dart::_SmsLoginDialogState._verify.closure#1.closure#3",
            );

            _error = _accountError(error);
            _switchBlocked =
                error is AccountException && error.code == 'unsettled' ||
                error is XmlyException && error.code == 'usage_uncertain';
            if (error is XmlyException &&
                [
                  'challenge_invalid',
                  'challenge_expired',
                ].contains(error.code)) {
              _challenge = null;
              _code.clear();
            }
          });
      } finally {
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/account_page.dart::_SmsLoginDialogState._verify.closure#1.closure#4",
            );

            _busy = false;
            _committing = false;
          });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/account_page.dart::_SmsLoginDialogState.build",
    );
    final palette = AppPalette.of(context);
    final scheme = Theme.of(context).colorScheme;
    final screenHeight = MediaQuery.sizeOf(context).height;

    Widget fieldLabel(String text) => Padding(
      padding: const EdgeInsets.only(left: 2, bottom: 7),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          height: 1.2,
          fontWeight: FontWeight.w500,
          color: palette.textSecondary,
        ),
      ),
    );

    final cooldown = _cooldown;
    final canRequest = !_busy && cooldown <= 0 && _candidate == null;
    final codeEnabled = !_busy && _challenge != null;

    return PopScope(
      canPop: !_committing,
      onPopInvokedWithResult: (didPop, _) {
        AppLog.instance.trace(
          "lib/pages/account_page.dart::_SmsLoginDialogState.build.closure#1",
        );
        if (didPop) _invalidate();
      },
      child: Dialog(
        insetPadding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
        backgroundColor: palette.raised,
        surfaceTintColor: Colors.transparent,
        elevation: 18,
        shadowColor: Colors.black.withValues(alpha: .18),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: palette.hairline),
        ),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 420,
            maxHeight: screenHeight * 0.82,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 8, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '短信登录',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 17,
                          height: 1.2,
                          fontWeight: FontWeight.w600,
                          color: palette.textPrimary,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '关闭',
                      onPressed: _committing
                          ? null
                          : () {
                              _invalidate();
                              Navigator.pop(context);
                            },
                      icon: Icon(
                        Icons.close_rounded,
                        size: 20,
                        color: palette.textFaint,
                      ),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, thickness: 1, color: palette.hairline),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '先完成安全验证，再由你确认发送短信。登录后仍需核验极速版可用听时；失败不替换原账号。',
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.6,
                          color: palette.textFaint,
                        ),
                      ),
                      const SizedBox(height: 16),
                      if (_candidate != null)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: palette.accentSoft,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            '短信验证已完成，可直接重试登录，无需重新发送短信。',
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.5,
                              color: palette.textSecondary,
                            ),
                          ),
                        )
                      else ...[
                        fieldLabel('手机号'),
                        Container(
                          height: 48,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          decoration: BoxDecoration(
                            color: palette.sunken,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: TextField(
                            controller: _phone,
                            enabled: !_busy && _challenge == null,
                            onChanged: (_) {
                              AppLog.instance.trace(
                                "lib/pages/account_page.dart::_SmsLoginDialogState.build.closure#2",
                              );
                              setState(() {});
                            },
                            cursorColor: palette.accent,
                            textAlignVertical: TextAlignVertical.center,
                            autocorrect: false,
                                      enableIMEPersonalizedLearning: false,
                            keyboardType: TextInputType.phone,
                            inputFormatters: [
                              LengthLimitingTextInputFormatter(19),
                            ],
                            style: TextStyle(
                              fontSize: 14,
                              height: 1.2,
                              color: !_busy && _challenge == null
                                  ? palette.textPrimary
                                  : palette.textFaint,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: '请输入手机号',
                              hintStyle: TextStyle(
                                fontSize: 14,
                                height: 1.2,
                                color: palette.textFaint,
                              ),
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              disabledBorder: InputBorder.none,
                              contentPadding: const EdgeInsets.symmetric(
                                vertical: 15,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        fieldLabel('短信验证码'),
                        Container(
                          height: 48,
                          padding: const EdgeInsets.only(left: 12, right: 4),
                          decoration: BoxDecoration(
                            color: palette.sunken,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _code,
                                  enabled: codeEnabled,
                                  cursorColor: palette.accent,
                                  textAlignVertical: TextAlignVertical.center,
                                  autocorrect: false,
                                                  enableIMEPersonalizedLearning: false,
                                  keyboardType: TextInputType.number,
                                  inputFormatters: [
                                    FilteringTextInputFormatter.digitsOnly,
                                    LengthLimitingTextInputFormatter(8),
                                  ],
                                  style: TextStyle(
                                    fontSize: 14,
                                    height: 1.2,
                                    color: codeEnabled
                                        ? palette.textPrimary
                                        : palette.textFaint,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                  decoration: InputDecoration(
                                    isDense: true,
                                    hintText: _challenge == null
                                        ? '先获取验证码'
                                        : '输入验证码',
                                    hintStyle: TextStyle(
                                      fontSize: 14,
                                      height: 1.2,
                                      color: palette.textFaint,
                                    ),
                                    border: InputBorder.none,
                                    enabledBorder: InputBorder.none,
                                    focusedBorder: InputBorder.none,
                                    disabledBorder: InputBorder.none,
                                    contentPadding: const EdgeInsets.symmetric(
                                      vertical: 15,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              SizedBox(
                                height: 32,
                                child: TextButton(
                                  onPressed: canRequest ? _send : null,
                                  style: TextButton.styleFrom(
                                    minimumSize: const Size(0, 32),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                    ),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    foregroundColor: palette.accent,
                                    disabledForegroundColor: palette.textFaint,
                                    textStyle: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  child: Text(
                                    cooldown > 0
                                        ? '$cooldown 秒后重发'
                                        : _challenge == null
                                        ? '获取验证码'
                                        : '重新获取',
                                    maxLines: 1,
                                    style: const TextStyle(
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '验证码 10 分钟内有效，最多尝试 5 次。',
                          style: TextStyle(
                            fontSize: 10.5,
                            height: 1.4,
                            color: palette.textFaint,
                          ),
                        ),
                      ],
                      const SizedBox(height: 4),
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        controlAffinity: ListTileControlAffinity.leading,
                        title: const Text(
                          '设为主账号',
                          style: TextStyle(fontSize: 12.5),
                        ),
                        value: _primary,
                        onChanged: _busy
                            ? null
                            : (value) {
                                AppLog.instance.trace(
                                  "lib/pages/account_page.dart::_SmsLoginDialogState.build.closure#3",
                                );
                                setState(() {
                                  _primary = value!;
                                });
                              },
                      ),
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 2, bottom: 4),
                          child: Text(
                            _error!,
                            style: TextStyle(
                              fontSize: 11.5,
                              height: 1.5,
                              color: scheme.error,
                            ),
                          ),
                        ),
                      if (_switchBlocked)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            '仅添加新账号时，可取消勾选“设为主账号”后重试，无需重新发送短信。',
                            style: TextStyle(
                              fontSize: 11.5,
                              height: 1.5,
                              color: palette.textFaint,
                            ),
                          ),
                        ),
                      if (_busy)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: LinearProgressIndicator(
                            minHeight: 2,
                            color: palette.accent,
                            backgroundColor: palette.sunken,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Divider(height: 1, thickness: 1, color: palette.hairline),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 44,
                          child: OutlinedButton(
                            onPressed: _committing
                                ? null
                                : () {
                                    AppLog.instance.trace(
                                      "lib/pages/account_page.dart::_SmsLoginDialogState.build.closure#4",
                                    );
                                    _invalidate();
                                    Navigator.pop(context);
                                  },
                            style: OutlinedButton.styleFrom(
                              foregroundColor: palette.textSecondary,
                              side: BorderSide(color: palette.hairlineStrong),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                              textStyle: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            child: const Text('取消'),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 2,
                        child: SizedBox(
                          height: 44,
                          child: FilledButton(
                            onPressed:
                                _busy ||
                                    (_challenge == null && _candidate == null)
                                ? null
                                : _verify,
                            style: FilledButton.styleFrom(
                              backgroundColor: palette.accent,
                              foregroundColor: palette.onAccent,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                              textStyle: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            child: const Text('验证并登录'),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
