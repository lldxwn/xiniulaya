import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import 'app_log.dart';
import 'windows_sha256.dart';

/// File and cache-block SHA-256 runs outside both the Dart UI and platform UI.
/// File reads use bounded buffers; cancellation drains the native reader first.
class MediaHash {
  static const _channel = MethodChannel('teikengstudio.xmplus/hash');
  static int _nextId = 0;

  static Future<String> file(
    String path, {
    Future<void> Function()? checkpoint,
  }) {
    AppLog.instance.trace('lib/services/media_hash.dart::MediaHash.file');
    if (Platform.isAndroid) {
      return _android('file', {'path': path}, checkpoint);
    }
    if (Platform.isWindows) {
      return WindowsSha256.file(path, checkpoint: checkpoint);
    }
    return _dartFile(path, checkpoint: checkpoint);
  }

  static Future<String> bytes(Uint8List bytes) {
    AppLog.instance.trace('lib/services/media_hash.dart::MediaHash.bytes');
    if (Platform.isAndroid) return _android('bytes', {'bytes': bytes}, null);
    if (Platform.isWindows) return WindowsSha256.bytes(bytes);
    return _dartBytes(bytes);
  }

  // Desktop platforms other than Windows have no native hash channel. Keep
  // the same digest for cache validation using the shared crypto package.
  static Future<String> _dartFile(
    String path, {
    Future<void> Function()? checkpoint,
  }) async {
    await checkpoint?.call();
    final output = _DigestSink();
    final input = sha256.startChunkedConversion(output);
    await for (final chunk in File(path).openRead()) {
      await checkpoint?.call();
      input.add(chunk);
    }
    input.close();
    await checkpoint?.call();
    return output.value.toString();
  }

  static Future<String> _dartBytes(Uint8List bytes) async {
    return sha256.convert(bytes).toString();
  }

  static Future<String> _android(
    String method,
    Map<String, Object> arguments,
    Future<void> Function()? checkpoint,
  ) async {
    AppLog.instance.trace('lib/services/media_hash.dart::MediaHash._android');
    if (!Platform.isAndroid) throw UnsupportedError('Native media SHA-256');
    await checkpoint?.call();
    final id = '${pid}-${_nextId++}';
    final pending = _channel
        .invokeMethod<String>(method, {'id': id, ...arguments})
        .then<Object>(
          (digest) {
            AppLog.instance.trace(
              'lib/services/media_hash.dart::MediaHash._android.closure#1',
            );
            return (digest!,);
          },
          onError: (Object error, StackTrace stack) {
            AppLog.instance.trace(
              'lib/services/media_hash.dart::MediaHash._android.closure#2',
            );
            return (error, stack);
          },
        );
    try {
      while (true) {
        final result = await Future.any<Object?>([
          pending,
          if (checkpoint != null)
            Future<void>.delayed(const Duration(milliseconds: 100)).then((_) {
              AppLog.instance.trace(
                'lib/services/media_hash.dart::MediaHash._android.closure#3',
              );
              return null;
            }),
        ]);
        await checkpoint?.call();
        if (result case (String digest,)) return digest;
        if (result case (Object error, StackTrace stack)) {
          Error.throwWithStackTrace(error, stack);
        }
      }
    } catch (error, stack) {
      // Preserve cancellation even if the activity/channel is already detached.
      try {
        await _channel.invokeMethod<void>('cancel', {'id': id});
      } catch (_) {}
      await pending;
      if (error is PlatformException && method == 'file') {
        throw FileSystemException(
          error.message ?? error.code,
          arguments['path'] as String,
        );
      }
      Error.throwWithStackTrace(error, stack);
    }
  }
}

class _DigestSink implements Sink<Digest> {
  Digest? _value;

  Digest get value => _value!;

  @override
  void add(Digest data) {
    _value = data;
  }

  @override
  void close() {}
}
