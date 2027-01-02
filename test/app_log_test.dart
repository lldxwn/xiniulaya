import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xmly_flutter/services/app_log.dart';

Directory _tempDir() {
  final dir = Directory.systemTemp.createTempSync('xmplus_log_test_');
  addTearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });
  return dir;
}

void main() {
  test('只保留最近 3 个历史会话文件', () async {
    final dir = _tempDir();
    for (var i = 1; i <= 5; i++) {
      File('${dir.path}/XMPlus-${1000 + i}-1-old$i.log').writeAsStringSync('');
    }
    final log = AppLog(
      directory: dir,
      sessionId: 'session-new',
      startedAt: DateTime.utc(2026, 1, 1).add(const Duration(seconds: 1)),
      processId: 2,
    );
    await log.initialize();
    final names = dir
        .listSync()
        .map((entity) => entity.path.split('/').last)
        .where(
          (name) =>
              name.startsWith('XMPlus-') || name.startsWith('Xiniulaya-'),
        )
        .toList();
    expect(names.length, 4);
    expect(names.where((name) => name.contains('-old')).toList()..sort(), [
      'XMPlus-1003-1-old3.log',
      'XMPlus-1004-1-old4.log',
      'XMPlus-1005-1-old5.log',
    ]);
    await log.close();
  });

  test('未正常关闭后下次启动记录提示，正常关闭不记录', () async {
    final dir = _tempDir();
    final first = AppLog(
      directory: dir,
      sessionId: 'session-a',
      startedAt: DateTime.utc(2026, 1, 1),
      processId: 1,
    );
    await first.initialize();
    await first.flush();
    await first.close();
    expect(File('${dir.path}/.clean-exit').existsSync(), isTrue);

    // 模拟异常退出：标记文件没有被写下。
    File('${dir.path}/.clean-exit').deleteSync();
    final second = AppLog(
      directory: dir,
      sessionId: 'session-b',
      startedAt: DateTime.utc(2026, 1, 1, 0, 1),
      processId: 2,
    );
    await second.initialize();
    await second.flush();
    final secondText = File(second.currentFilePath!).readAsStringSync();
    expect(secondText, contains('上次运行未正常结束'));
    await second.close();

    final third = AppLog(
      directory: dir,
      sessionId: 'session-c',
      startedAt: DateTime.utc(2026, 1, 1, 0, 2),
      processId: 3,
    );
    await third.initialize();
    await third.flush();
    final thirdText = File(third.currentFilePath!).readAsStringSync();
    expect(thirdText, isNot(contains('上次运行未正常结束')));
    await third.close();
  });

  test('可删除历史日志但不能删除当前日志', () async {
    final dir = _tempDir();
    File('${dir.path}/XMPlus-1001-1-old1.log').writeAsStringSync('');
    File('${dir.path}/XMPlus-1002-1-old2.log').writeAsStringSync('');
    final log = AppLog(
      directory: dir,
      sessionId: 'session-x',
      startedAt: DateTime.utc(2026, 1, 1),
      processId: 1,
    );
    await log.initialize();
    await log.flush();
    expect(File('${dir.path}/XMPlus-1001-1-old1.log').existsSync(), isTrue);

    expect(await log.deleteSession('XMPlus-1001-1-old1.log'), isTrue);
    expect(File('${dir.path}/XMPlus-1001-1-old1.log').existsSync(), isFalse);
    expect(await log.deleteSession(log.currentFileName!), isFalse);
    expect(File(log.currentFilePath!).existsSync(), isTrue);

    expect(await log.clearHistory(), 1);
    expect(File('${dir.path}/XMPlus-1002-1-old2.log').existsSync(), isFalse);
    expect(File(log.currentFilePath!).existsSync(), isTrue);
    await log.close();
  });
}
