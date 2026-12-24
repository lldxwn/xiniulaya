import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:xmly_flutter/models/xmly_models.dart';
import 'package:xmly_flutter/services/download_paths.dart';

void main() {
  test('默认下载路径不带专辑或声音编号', () {
    final paths = DownloadPaths();
    final track = Track(
      id: '17072374',
      title: '主角登场',
      album: '话说宋朝',
      albumId: '4520927',
      orderNo: 1,
    );
    final target = paths.targetPath(
      root: p.join(Directory.systemTemp.path, 'download'),
      track: track,
      extension: 'm4a',
      settings: const {
        'download': {'filenamePattern': '{index} - {title}'},
      },
      totalTracks: 100,
    );
    expect(p.basename(p.dirname(target)), '话说宋朝');
    expect(p.basename(target), '001 - 主角登场.m4a');
  });

  test('同名文件自动追加序号而不覆盖', () async {
    final paths = DownloadPaths();
    final root = await Directory.systemTemp.createTemp('xmly-name-');
    try {
      final existing = File(p.join(root.path, '001 - 主角登场.m4a'));
      await existing.writeAsBytes(const [1]);
      final next = await paths.chooseDestination(
        existing.path,
        conflict: 'number',
      );
      expect(p.basename(next), '001 - 主角登场 (1).m4a');
    } finally {
      await root.delete(recursive: true);
    }
  });
}
