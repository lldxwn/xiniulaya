import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xmly_flutter/pages/player_shortcuts.dart';
import 'package:xmly_flutter/services/app_runtime.dart';
import 'package:xmly_flutter/storage/app_storage.dart';
import 'package:xmly_flutter/storage/credential_store.dart';

class _FakeSecrets implements CredentialStore {
  @override
  Future<void> delete(String key) async {}
  @override
  Future<String?> read(String key) async => null;
  @override
  Future<void> write(String key, String value) async {}
}

void main() {
  test('快捷操作保存后能完整读回，未配置时使用默认六项', () async {
    final dir = await Directory.systemTemp.createTemp('xm_shortcuts');
    final storage = await AppStorage.open(dir.path);
    final runtime = AppRuntime(storage: storage, secrets: _FakeSecrets());
    try {
      expect(playerQuickActions(runtime), const [
        PlayerQuickAction.speed,
        PlayerQuickAction.sleep,
        PlayerQuickAction.download,
        PlayerQuickAction.mode,
        PlayerQuickAction.queue,
        PlayerQuickAction.comments,
      ]);
      await storage.transaction((state) {
        final settings = state['settings'] as Map;
        final appearance = Map<String, dynamic>.from(
          settings['appearance'] as Map? ?? const {},
        );
        appearance['playerShortcuts'] = [
          'speed',
          'sleep',
          'download',
          'bookmark',
        ];
        settings['appearance'] = appearance;
      });
      expect(playerQuickActions(runtime), const [
        PlayerQuickAction.speed,
        PlayerQuickAction.sleep,
        PlayerQuickAction.download,
        PlayerQuickAction.bookmark,
      ]);
    } finally {
      await storage.close();
      await dir.delete(recursive: true);
    }
    expect(
      PlayerQuickAction.values.map((action) => action.label),
      containsAll(['文稿', '评论', '片头片尾', '播放设置', '查看专辑', '查看主播']),
    );
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('更多菜单里的功能都能保存为快捷按钮并读回', () async {
    final dir = await Directory.systemTemp.createTemp('xm_shortcuts_more');
    final storage = await AppStorage.open(dir.path);
    final runtime = AppRuntime(storage: storage, secrets: _FakeSecrets());
    try {
      await storage.transaction((state) {
        final settings = state['settings'] as Map;
        final appearance = Map<String, dynamic>.from(
          settings['appearance'] as Map? ?? const {},
        );
        appearance['playerShortcuts'] = [
          'manuscript',
          'comments',
          'segments',
          'settings',
        ];
        settings['appearance'] = appearance;
      });
      expect(playerQuickActions(runtime), const [
        PlayerQuickAction.manuscript,
        PlayerQuickAction.comments,
        PlayerQuickAction.segments,
        PlayerQuickAction.settings,
      ]);
    } finally {
      await storage.close();
      await dir.delete(recursive: true);
    }
  }, timeout: const Timeout(Duration(seconds: 30)));

  test('快捷按钮最多保留 8 个，超出部分忽略', () async {
    final dir = await Directory.systemTemp.createTemp('xm_shortcuts_max');
    final storage = await AppStorage.open(dir.path);
    final runtime = AppRuntime(storage: storage, secrets: _FakeSecrets());
    try {
      await storage.transaction((state) {
        final settings = state['settings'] as Map;
        final appearance = Map<String, dynamic>.from(
          settings['appearance'] as Map? ?? const {},
        );
        appearance['playerShortcuts'] = [
          for (final action in PlayerQuickAction.values) action.name,
        ];
        settings['appearance'] = appearance;
      });
      final selected = playerQuickActions(runtime);
      expect(selected.length, kMaxPlayerQuickActions);
      expect(selected, const [
        PlayerQuickAction.speed,
        PlayerQuickAction.sleep,
        PlayerQuickAction.download,
        PlayerQuickAction.mode,
        PlayerQuickAction.bookmark,
        PlayerQuickAction.like,
        PlayerQuickAction.queue,
        PlayerQuickAction.manuscript,
      ]);
    } finally {
      await storage.close();
      await dir.delete(recursive: true);
    }
  }, timeout: const Timeout(Duration(seconds: 30)));
}
