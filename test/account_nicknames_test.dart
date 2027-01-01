import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xmly_flutter/api/xmly_profile.dart';
import 'package:xmly_flutter/services/account_nicknames.dart';
import 'package:xmly_flutter/storage/app_storage.dart';

void main() {
  late Directory directory;
  late AppStorage storage;
  late DateTime now;
  late int calls;
  late Future<PublicProfile> Function(String identity, String uid) loader;
  late AccountNicknames nicknames;

  const identity = 'account-1';
  const uid = '599633727';

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('xmly-nickname-');
    storage = await AppStorage.open(directory.path);
    await storage.transaction((state) {
      (state['accounts'] as Map)[identity] = <String, dynamic>{
        'uid': uid,
        'credentialRef': 'cred-1',
      };
    });
    now = DateTime.utc(2026, 12, 31, 12);
    calls = 0;
    loader = (id, accountUid) async {
      calls++;
      return const PublicProfile(uid: uid, nickname: ' 小明 ');
    };
    nicknames = AccountNicknames(
      storage: storage,
      load: (id, accountUid) => loader(id, accountUid),
      clock: () => now,
    );
  });

  tearDown(() async {
    nicknames.close();
    await storage.close();
    await directory.delete(recursive: true);
  });

  Map record() => (storage.state['accounts'] as Map)[identity] as Map;

  test('拉取成功后写入账号记录并通知界面', () async {
    var notified = 0;
    nicknames.addListener(() => notified++);
    await nicknames.refresh();
    expect(calls, 1);
    expect(record()['nickname'], '小明');
    expect(record()['nicknameCheckedAt'], isA<int>());
    expect(notified, 1);
  });

  test('已缓存的昵称在有效期内不再请求', () async {
    await nicknames.refresh();
    await nicknames.refresh();
    expect(calls, 1);
    now = now.add(const Duration(days: 6));
    await nicknames.refresh();
    expect(calls, 1);
    now = now.add(const Duration(days: 2));
    await nicknames.refresh();
    expect(calls, 2);
  });

  test('失败静默并在重试间隔内节流，到期后重试', () async {
    loader = (id, accountUid) async {
      calls++;
      throw Exception('network');
    };
    await nicknames.refresh();
    expect(calls, 1);
    now = now.add(const Duration(minutes: 5));
    await nicknames.refresh();
    expect(calls, 1);
    now = now.add(const Duration(minutes: 6));
    await nicknames.refresh();
    expect(calls, 2);
    expect(record()['nickname'], isNull);
  });

  test('账号记录已失效或 uid 不一致时不写入', () async {
    loader = (id, accountUid) async =>
        const PublicProfile(uid: '999', nickname: '别人');
    await nicknames.refresh();
    expect(record()['nickname'], isNull);
  });

  test('强制刷新会忽略缓存', () async {
    await nicknames.refresh();
    await nicknames.refresh(force: true);
    expect(calls, 2);
  });
}
