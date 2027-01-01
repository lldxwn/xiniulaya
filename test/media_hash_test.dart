import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xmly_flutter/services/media_hash.dart';

void main() {
  test('字节哈希与标准 SHA-256 一致', () async {
    final data = Uint8List.fromList(List.generate(4096, (i) => i % 251));
    expect(await MediaHash.bytes(data), sha256.convert(data).toString());
  });

  test('文件哈希分块读取后与标准 SHA-256 一致', () async {
    final dir = await Directory.systemTemp.createTemp('media-hash-test-');
    try {
      final file = File('${dir.path}/sample.bin');
      final data = List.generate(300 * 1024, (i) => (i * 7) % 256);
      await file.writeAsBytes(data);
      expect(await MediaHash.file(file.path), sha256.convert(data).toString());
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('文件哈希在检查点取消时抛出异常', () async {
    final dir = await Directory.systemTemp.createTemp('media-hash-cancel-');
    try {
      final file = File('${dir.path}/sample.bin');
      await file.writeAsBytes(List.filled(1024 * 1024, 1));
      var calls = 0;
      await expectLater(
        MediaHash.file(
          file.path,
          checkpoint: () async {
            calls++;
            if (calls > 1) throw StateError('cancelled');
          },
        ),
        throwsStateError,
      );
    } finally {
      await dir.delete(recursive: true);
    }
  });
}
