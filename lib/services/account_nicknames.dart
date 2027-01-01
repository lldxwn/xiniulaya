import 'package:flutter/foundation.dart';

import '../api/xmly_profile.dart';
import '../storage/app_storage.dart';
import 'app_log.dart';

/// 拉取并缓存各账号的公开昵称，供书架、下载等列表显示账号归属。
///
/// 昵称只用于展示：结果写入账号记录，失败静默保留旧值；
/// 已缓存且未过期的账号不会重复请求，连续失败按间隔节流。
class AccountNicknames extends ChangeNotifier {
  AccountNicknames({
    required this.storage,
    required this.load,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  static const refreshAfter = Duration(days: 7);
  static const retryAfter = Duration(minutes: 10);

  final AppStorage storage;

  /// 通过对应账号的客户端读取公开资料；由运行时注入。
  final Future<PublicProfile> Function(String identity, String uid) load;
  final DateTime Function() _clock;

  final Set<String> _running = {};
  final Map<String, DateTime> _attempted = {};
  bool _closed = false;

  void close() {
    if (_closed) return;
    _closed = true;
    dispose();
  }

  Future<void> refresh({bool force = false}) async {
    if (_closed) return;
    final accounts = storage.state['accounts'];
    if (accounts is! Map) return;
    final now = _clock().toUtc();
    final started = <Future<void>>[];
    for (final entry in accounts.entries) {
      if (_closed) return;
      final identity = entry.key;
      final record = entry.value;
      if (identity is! String || record is! Map) continue;
      if (record['archived'] == true) continue;
      final uid = record['uid'];
      if (uid is! String || uid.isEmpty) continue;
      if (_running.contains(identity)) continue;
      final nickname = _normalize(record['nickname']);
      final checked = record['nicknameCheckedAt'];
      final checkedAt = checked is int
          ? DateTime.fromMillisecondsSinceEpoch(checked, isUtc: true)
          : null;
      if (!force &&
          nickname != null &&
          checkedAt != null &&
          now.difference(checkedAt) < refreshAfter) {
        continue;
      }
      final attempted = _attempted[identity];
      if (!force &&
          attempted != null &&
          now.difference(attempted) < retryAfter) {
        continue;
      }
      _running.add(identity);
      _attempted[identity] = now;
      started.add(_load(identity, uid));
    }
    if (started.isNotEmpty) await Future.wait(started);
  }

  Future<void> _load(String identity, String uid) async {
    try {
      final profile = await load(identity, uid);
      if (_closed || profile.uid != uid) return;
      final nickname = _normalize(profile.nickname);
      var changed = false;
      await storage.transaction((state) {
        final accounts = state['accounts'];
        final record = accounts is Map ? accounts[identity] : null;
        if (record is! Map || record['uid'] != uid) return;
        if (nickname != null && _normalize(record['nickname']) != nickname) {
          record['nickname'] = nickname;
          changed = true;
        }
        record['nicknameCheckedAt'] = _clock().toUtc().millisecondsSinceEpoch;
      });
      if (changed && !_closed) notifyListeners();
    } catch (error, stack) {
      if (!AppLog.instance.errorWasRecorded(error)) {
        AppLog.instance.write(
          AppLogLevel.warning,
          'account',
          'Account nickname unavailable',
          data: {'uid': uid},
          error: error,
          stackTrace: stack,
          promptUser: false,
        );
      }
    } finally {
      _running.remove(identity);
    }
  }

  static String? _normalize(Object? value) {
    if (value is! String) return null;
    final text = value.replaceAll(RegExp(r'[\s\u0000-\u001f]+'), ' ').trim();
    return text.isEmpty ? null : text;
  }
}
