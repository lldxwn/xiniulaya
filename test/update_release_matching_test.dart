import 'package:flutter_test/flutter_test.dart';
import 'package:xmly_flutter/services/update_service.dart';

Map<String, Object> _releaseJson(List<String> assetNames) => {
  'tag_name': 'v1.5.44',
  'draft': false,
  'prerelease': false,
  'body': 'notes',
  'assets': [
    for (final name in assetNames)
      {
        'name': name,
        'browser_download_url': 'https://github.com/lldxwn/xiniulaya/releases/download/v1.5.44/$name',
        'digest': null,
        'size': 1,
      },
  ],
};

void main() {
  group('UpdateRelease.downloadUri 资产匹配', () {
    test('匹配旧短后缀命名（历史 Release 资产）', () {
      final release = UpdateRelease.fromJson(
        _releaseJson([
          'xiniulaya-1.5.44-arm64.apk',
          'xiniulaya-1.5.44-armeabi-v7a.apk',
        ]),
      );
      final uri = release.downloadUri(
        platform: 'android',
        androidAbis: ['arm64-v8a'],
      );
      expect(uri.path, contains('xiniulaya-1.5.44-arm64.apk'));
    });

    test('匹配新全后缀命名（带 android- 平台段）', () {
      final release = UpdateRelease.fromJson(
        _releaseJson([
          'Xiniulaya-1.5.44-android-arm64-v8a.apk',
          'Xiniulaya-1.5.44-android-armeabi-v7a.apk',
        ]),
      );
      final arm64 = release.downloadUri(
        platform: 'android',
        androidAbis: ['arm64-v8a'],
      );
      expect(arm64.path, contains('android-arm64-v8a.apk'));
      final armv7 = release.downloadUri(
        platform: 'android',
        androidAbis: ['armeabi-v7a'],
      );
      expect(armv7.path, contains('android-armeabi-v7a.apk'));
    });

    test('大小写不敏感', () {
      final release = UpdateRelease.fromJson(
        _releaseJson(['Xiniulaya-1.5.44-windows-x64-setup.exe']),
      );
      final uri = release.downloadUri(platform: 'windows-x64');
      expect(uri.path, contains('windows-x64-setup.exe'));
    });

    test('无匹配资产时回退发布页', () {
      final release = UpdateRelease.fromJson(
        _releaseJson(['xiniulaya-1.5.44-macos-arm64.zip']),
      );
      final uri = release.downloadUri(
        platform: 'android',
        androidAbis: ['arm64-v8a'],
      );
      expect(uri.host, 'github.com');
      expect(uri.path, contains('/releases/tag/v1.5.44'));
    });

    test('架构隔离：armv7 设备不会选中 arm64 包', () {
      final release = UpdateRelease.fromJson(
        _releaseJson([
          'xiniulaya-1.5.44-arm64.apk',
          'xiniulaya-1.5.44-armeabi-v7a.apk',
        ]),
      );
      final uri = release.downloadUri(
        platform: 'android',
        androidAbis: ['armeabi-v7a'],
      );
      expect(uri.path, contains('armeabi-v7a.apk'));
      expect(uri.path, isNot(contains('arm64')));
    });
  });
}
