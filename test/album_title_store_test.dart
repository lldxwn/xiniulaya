import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:xmly_flutter/models/xmly_models.dart';
import 'package:xmly_flutter/services/album_title_store.dart';
import 'package:xmly_flutter/services/downloaded_file_scanner.dart';

void main() {
  test('优先记住列表卡片里的短专辑标题', () {
    AlbumTitleStore.instance.remember(
      '4520927',
      '话说宋朝 | 大宇茶馆全新演绎，趣说大宋三百余年历史|兴衰荣辱',
    );
    AlbumTitleStore.instance.remember('4520927', '话说宋朝 _ 大宇茶馆全新演绎');
    expect(AlbumTitleStore.instance.shortTitle('4520927'), '话说宋朝 _ 大宇茶馆全新演绎');
    // A later long detail title must not replace the concise one.
    AlbumTitleStore.instance.remember(
      '4520927',
      '话说宋朝 | 大宇茶馆全新演绎，趣说大宋三百余年历史|兴衰荣辱',
    );
    expect(AlbumTitleStore.instance.shortTitle('4520927'), '话说宋朝 _ 大宇茶馆全新演绎');
  });

  test('任务记录丢失时也能按专辑目录识别已有音频', () async {
    final root = await Directory.systemTemp.createTemp('xmly-scan-');
    try {
      final albumDir = Directory(p.join(root.path, '话说宋朝 _ 大宇茶馆全新演绎'));
      await albumDir.create();
      await File(p.join(albumDir.path, '001 - 主角登场.m4a'))
          .writeAsBytes(const [1]);

      AlbumTitleStore.instance.remember('4520927', '话说宋朝 _ 大宇茶馆全新演绎');
      final track = Track(
        id: '17072374',
        title: '主角登场',
        album: '话说宋朝 | 大宇茶馆全新演绎，趣说大宋三百余年历史|兴衰荣辱',
        albumId: '4520927',
        orderNo: 1,
      );
      const settings = {
        'download': {'filenamePattern': '{index} - {title}'},
      };
      final titles = DownloadedFileScanner.albumTitles(
        albumId: '4520927',
        albumTitle: track.album,
      );
      final names = await DownloadedFileScanner.albumFileNames(
        root: root.path,
        albumId: '4520927',
        titles: titles,
        settings: settings,
      );
      expect(
        DownloadedFileScanner.matches(
          track,
          names,
          root: root.path,
          titles: titles,
          settings: settings,
          totalTracks: 100,
        ),
        isTrue,
      );
    } finally {
      await root.delete(recursive: true);
    }
  });
}
