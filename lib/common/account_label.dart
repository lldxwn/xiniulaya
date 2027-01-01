import '../storage/app_storage.dart';

/// 账号归属标签：优先使用已缓存的昵称，绝不把一长串 UID 直接摆给用户。
///
/// 昵称尚未拉取到时使用稳定的短标识「账号 N」（按账号记录顺序编号），
/// 昵称缓存写入后会立即替换；记录已不存在时沿用旧文案「原账号」。
String accountLabel(
  AppStorage storage,
  String? identity, {
  String anonymous = '本地',
}) {
  if (identity == null || identity.isEmpty) return '';
  if (identity == 'anonymous') return anonymous;
  final accounts = storage.state['accounts'];
  if (accounts is! Map) return '';
  final record = accounts[identity];
  if (record is! Map) return '原账号';
  final nickname = record['nickname'];
  if (nickname is String) {
    final value = nickname.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (value.isNotEmpty) return value;
  }
  final keys = accounts.entries
      .where(
        (entry) =>
            entry.key is String &&
            (entry.value is! Map || entry.value['archived'] != true),
      )
      .map((entry) => entry.key as String)
      .toList();
  final index = keys.indexOf(identity);
  return index < 0 ? '账号' : '账号 ${index + 1}';
}

/// 账号记录里已缓存的昵称；没有时返回 null。
String? cachedAccountNickname(AppStorage storage, String identity) {
  final accounts = storage.state['accounts'];
  final record = accounts is Map ? accounts[identity] : null;
  final nickname = record is Map ? record['nickname'] : null;
  if (nickname is! String) return null;
  final value = nickname.replaceAll(RegExp(r'\s+'), ' ').trim();
  return value.isEmpty ? null : value;
}
