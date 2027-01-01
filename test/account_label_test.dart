import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xmly_flutter/common/account_label.dart';
import 'package:xmly_flutter/storage/app_storage.dart';

void main() {
  late Directory directory;
  late AppStorage storage;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('xmly-account-label-');
    storage = await AppStorage.open(directory.path);
    await storage.transaction((state) {
      final accounts = state['accounts'] as Map;
      accounts['a'] = <String, dynamic>{'uid': '111', 'nickname': '小明'};
      accounts['b'] = <String, dynamic>{'uid': '222'};
    });
  });

  tearDown(() async {
    await storage.close();
    await directory.delete(recursive: true);
  });

  test('优先显示昵称，不再显示 UID', () {
    expect(accountLabel(storage, 'a'), '小明');
  });

  test('昵称缺失时用稳定的短标识，不暴露 UID', () {
    expect(accountLabel(storage, 'b'), '账号 2');
  });

  test('本地与失效账号保持原有称呼', () {
    expect(accountLabel(storage, 'anonymous'), '本地');
    expect(
      accountLabel(storage, 'anonymous', anonymous: '不登录（免费内容）'),
      '不登录（免费内容）',
    );
    expect(accountLabel(storage, 'missing'), '原账号');
  });

  test('缓存昵称的读取会清洗换行并忽略空值', () async {
    expect(cachedAccountNickname(storage, 'a'), '小明');
    expect(cachedAccountNickname(storage, 'b'), null);
    await storage.transaction((state) {
      (state['accounts'] as Map)['a']['nickname'] = '  叮当\n猫  ';
    });
    expect(cachedAccountNickname(storage, 'a'), '叮当 猫');
  });
}
