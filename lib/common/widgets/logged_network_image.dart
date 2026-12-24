// Image loading follows Flutter's painting/_network_image_io.dart.
// Copyright 2014 The Flutter Authors; BSD-3-Clause licensed.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../services/http_log_attempt.dart';
import "../../services/app_log.dart";

@immutable
class LoggedNetworkImage extends ImageProvider<LoggedNetworkImage> {
  const LoggedNetworkImage(this.url, {this.scale = 1.0, this.headers});

  final String url;
  final double scale;
  final Map<String, String>? headers;

  static final HttpClient _httpClient = HttpClient()..autoUncompress = false;

  static String? _diskCacheDirectory;
  static int _diskWrites = 0;
  static Future<void> _diskQueue = Future<void>.value();
  static const int _diskCacheMaxBytes = 96 * 1024 * 1024;

  /// Optional bounded cover cache shared by everything that loads through
  /// [LoggedNetworkImage]. Keeps home/list covers instant after memory eviction
  /// and across restarts.
  static void configureDiskCache(String? directory) {
    _diskCacheDirectory = directory;
  }

  static File? _diskFile(String url) {
    final directory = _diskCacheDirectory;
    if (directory == null || directory.isEmpty) return null;
    final uri = Uri.tryParse(url);
    if (uri == null || !const ['http', 'https'].contains(uri.scheme)) {
      return null;
    }
    final name = sha1.convert(utf8.encode(url)).toString();
    return File('$directory/$name.img');
  }

  static Future<Uint8List?> _readDisk(String url) async {
    final file = _diskFile(url);
    if (file == null) return null;
    try {
      if (!await file.exists()) return null;
      final length = await file.length();
      if (length <= 0 || length > 24 * 1024 * 1024) return null;
      final bytes = await file.readAsBytes();
      // Best-effort LRU touch for pruning.
      unawaited(file.setLastModified(DateTime.now()).catchError((_) {}));
      return bytes;
    } catch (_) {
      return null;
    }
  }

  static Future<void> _removeDisk(String url) async {
    final file = _diskFile(url);
    if (file == null) return;
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  static void _writeDisk(String url, Uint8List bytes) {
    final file = _diskFile(url);
    if (file == null) return;
    _diskQueue = _diskQueue.then((_) async {
      try {
        final parent = file.parent;
        if (!await parent.exists()) await parent.create(recursive: true);
        final temp = File(
          '${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
        );
        await temp.writeAsBytes(bytes, flush: false);
        await temp.rename(file.path);
        if (++_diskWrites % 12 == 0) await _pruneDisk(parent);
      } catch (_) {
        // Caching is an optimization; failures never block image display.
      }
    });
  }

  static Future<void> _pruneDisk(Directory directory) async {
    try {
      final entries = <({File file, int modified, int size})>[];
      await for (final entity in directory.list(followLinks: false)) {
        if (entity is! File || !entity.path.endsWith('.img')) continue;
        final stat = await entity.stat();
        entries.add((
          file: entity,
          modified: stat.modified.millisecondsSinceEpoch,
          size: stat.size,
        ));
      }
      var total = entries.fold<int>(0, (sum, item) => sum + item.size);
      if (total <= _diskCacheMaxBytes) return;
      entries.sort((a, b) => a.modified.compareTo(b.modified));
      for (final item in entries) {
        if (total <= _diskCacheMaxBytes * 4 ~/ 5) break;
        try {
          await item.file.delete();
          total -= item.size;
        } catch (_) {}
      }
    } catch (_) {}
  }

  @override
  Future<LoggedNetworkImage> obtainKey(ImageConfiguration configuration) {
    AppLog.instance.trace(
      "lib/common/widgets/logged_network_image.dart::LoggedNetworkImage.obtainKey",
    );
    return SynchronousFuture<LoggedNetworkImage>(this);
  }

  @override
  ImageStreamCompleter loadImage(
    LoggedNetworkImage key,
    ImageDecoderCallback decode,
  ) {
    AppLog.instance.trace(
      "lib/common/widgets/logged_network_image.dart::LoggedNetworkImage.loadImage",
    );

    final chunkEvents = StreamController<ImageChunkEvent>();
    return MultiFrameImageStreamCompleter(
      codec: _loadAsync(key, chunkEvents, decode),
      chunkEvents: chunkEvents.stream,
      scale: key.scale,
      debugLabel: key.url,
      informationCollector: () {
        AppLog.instance.trace(
          "lib/common/widgets/logged_network_image.dart::LoggedNetworkImage.loadImage.closure#1",
        );
        return <DiagnosticsNode>[
          DiagnosticsProperty<ImageProvider>('Image provider', this),
          DiagnosticsProperty<LoggedNetworkImage>('Image key', key),
        ];
      },
    );
  }

  Future<ui.Codec> _loadAsync(
    LoggedNetworkImage key,
    StreamController<ImageChunkEvent> chunkEvents,
    ImageDecoderCallback decode,
  ) async {
    AppLog.instance.trace(
      "lib/common/widgets/logged_network_image.dart::LoggedNetworkImage._loadAsync",
    );

    final cacheable = key.headers == null || key.headers!.isEmpty;
    if (cacheable) {
      final cached = await _readDisk(key.url);
      if (cached != null) {
        try {
          return await decode(await ui.ImmutableBuffer.fromUint8List(cached));
        } catch (_) {
          await _removeDisk(key.url);
        }
      }
    }

    Map<String, dynamic> visibleHeaders =
        key.headers ?? const <String, String>{};
    HttpLogAttempt begin(String url) {
      AppLog.instance.trace(
        "lib/common/widgets/logged_network_image.dart::LoggedNetworkImage._loadAsync.begin",
      );
      return HttpLogAttempt(
          account: 'image',
          method: 'GET',
          url: url,
          reportFailure: false,
        )
        ..requestHeaders = visibleHeaders
        ..requestHeaderAvailability = '显式图片请求头；底层 HTTP 库补充的请求头不可见'
        ..responseIsBinary = true;
    }

    var attempt = begin(key.url);
    try {
      final initialUri = Uri.base.resolve(key.url);
      var resolved = initialUri;
      attempt.url = resolved.toString();
      attempt.started();
      final request = await _httpClient.getUrl(resolved);
      key.headers?.forEach(request.headers.add);
      // Keep native header/authentication forwarding while observing each hop.
      request.followRedirects = false;
      final maxRedirects = request.maxRedirects;
      var response = await request.close();
      while (true) {
        attempt.status = response.statusCode;
        response.headers.forEach((name, values) {
          AppLog.instance.trace(
            "lib/common/widgets/logged_network_image.dart::LoggedNetworkImage._loadAsync.closure#1",
          );

          attempt.responseHeaders[name] = values;
        });
        attempt.completeness = '响应体接收中';
        if (response.isRedirect) {
          attempt.responseByteCount = 0;
          await response.fold<int>(0, (count, chunk) {
            AppLog.instance.trace(
              "lib/common/widgets/logged_network_image.dart::LoggedNetworkImage._loadAsync.closure#2",
            );

            final total = count + chunk.length;
            attempt.responseByteCount = total;
            return total;
          });
          attempt.completeness = '完整响应体；仅记录媒体类型和字节数';
          if (response.redirects.length >= maxRedirects) {
            throw RedirectException(
              'Redirect limit exceeded',
              response.redirects,
            );
          }
          final location = response.headers.value(HttpHeaders.locationHeader);
          if (location == null) {
            throw RedirectException(
              'Server response has no Location header for redirect',
              response.redirects,
            );
          }
          final redirect = Uri.parse(location);
          if (response.redirects.any((entry) {
            AppLog.instance.trace(
              "lib/common/widgets/logged_network_image.dart::LoggedNetworkImage._loadAsync.closure#3",
            );
            return entry.location == redirect;
          })) {
            throw RedirectException(
              'Redirect loop detected',
              response.redirects,
            );
          }
          final next = resolved.resolveUri(redirect);
          attempt.succeeded();
          if (next.scheme != resolved.scheme ||
              next.host != resolved.host ||
              next.port != resolved.port) {
            // Match dart:io's same-origin forwarding in the observation too.
            visibleHeaders = Map<String, dynamic>.from(visibleHeaders)
              ..removeWhere((name, _) {
                AppLog.instance.trace(
                  "lib/common/widgets/logged_network_image.dart::LoggedNetworkImage._loadAsync.closure#4",
                );
                return const {
                  'authorization',
                  'www-authenticate',
                  'proxy-authorization',
                  'proxy-authenticate',
                  'cookie',
                  'cookie2',
                }.contains(name.toLowerCase());
              });
          }
          resolved = next;
          attempt = begin(resolved.toString());
          attempt.started();
          response = await response.redirect();
          continue;
        }
        final contentTypes = response.headers[HttpHeaders.contentTypeHeader];
        final contentType = contentTypes == null || contentTypes.isEmpty
            ? ''
            : contentTypes.first.split(';').first.trim().toLowerCase();
        attempt.responseIsBinary =
            !(contentType.startsWith('text/') ||
                contentType == 'application/json' ||
                contentType.endsWith('+json') ||
                contentType == 'application/xml' ||
                contentType.endsWith('+xml') ||
                contentType == 'application/x-www-form-urlencoded');
        if (response.statusCode != HttpStatus.ok) {
          attempt.responseByteCount = 0;
          if (!attempt.responseIsBinary) {
            final bytes = await consolidateHttpClientResponseBytes(
              response,
              onBytesReceived: (count, total) {
                AppLog.instance.trace(
                  "lib/common/widgets/logged_network_image.dart::LoggedNetworkImage._loadAsync.closure#5",
                );

                attempt.responseByteCount = count;
              },
            );
            attempt.responseByteCount = bytes.lengthInBytes;
            attempt.responseBytes = () {
              AppLog.instance.trace(
                "lib/common/widgets/logged_network_image.dart::LoggedNetworkImage._loadAsync.closure#6",
              );
              return bytes;
            };
          } else {
            final captured = BytesBuilder(copy: false);
            attempt.responseBytes = captured.toBytes;
            await for (final chunk in response) {
              attempt.responseByteCount =
                  attempt.responseByteCount! + chunk.length;
              final room = 64 * 1024 - captured.length;
              if (chunk.length <= room) {
                captured.add(chunk);
              } else if (room > 0) {
                captured.add(chunk.sublist(0, room));
              }
            }
          }
          attempt.completeness = attempt.responseIsBinary
              ? '完整响应体；失败时最多保留前 64 KiB'
              : '完整响应体';
          throw NetworkImageLoadException(
            statusCode: response.statusCode,
            uri: initialUri,
          );
        }
        final bytes = await consolidateHttpClientResponseBytes(
          response,
          onBytesReceived: (cumulative, total) {
            AppLog.instance.trace(
              "lib/common/widgets/logged_network_image.dart::LoggedNetworkImage._loadAsync.closure#7",
            );

            attempt.responseByteCount = cumulative;
            chunkEvents.add(
              ImageChunkEvent(
                cumulativeBytesLoaded: cumulative,
                expectedTotalBytes: total,
              ),
            );
          },
        );
        attempt
          ..responseByteCount = bytes.lengthInBytes
          ..completeness = attempt.responseIsBinary
              ? '完整响应体；失败时最多保留前 64 KiB'
              : '完整响应体'
          ..responseBytes = () {
            AppLog.instance.trace(
              "lib/common/widgets/logged_network_image.dart::LoggedNetworkImage._loadAsync.closure#8",
            );
            return Uint8List.sublistView(
              bytes,
              0,
              !attempt.responseIsBinary || bytes.lengthInBytes < 64 * 1024
                  ? bytes.lengthInBytes
                  : 64 * 1024,
            );
          };
        if (bytes.lengthInBytes == 0) {
          throw Exception('NetworkImage is an empty file: $initialUri');
        }
        final codec = await decode(
          await ui.ImmutableBuffer.fromUint8List(bytes),
        );
        attempt
          ..responseIsBinary = true
          ..succeeded();
        if (cacheable) _writeDisk(key.url, Uint8List.fromList(bytes));
        return codec;
      }
    } catch (error, stackTrace) {
      await attempt.fail(error, stackTrace);
      // Give the cache time to register the key before evicting, as Flutter does.
      scheduleMicrotask(() {
        AppLog.instance.trace(
          "lib/common/widgets/logged_network_image.dart::LoggedNetworkImage._loadAsync.closure#9",
        );

        PaintingBinding.instance.imageCache.evict(key);
      });
      rethrow;
    } finally {
      unawaited(
        chunkEvents.close().catchError((Object error, StackTrace stack) {
          AppLog.instance.trace(
            "lib/common/widgets/logged_network_image.dart::LoggedNetworkImage._loadAsync.closure#10",
          );

          FlutterError.reportError(
            FlutterErrorDetails(
              exception: error,
              stack: stack,
              library: 'painting library',
              context: ErrorDescription(
                'while closing chunkEvents stream in LoggedNetworkImage.loadImage',
              ),
            ),
          );
        }),
      );
    }
  }

  @override
  bool operator ==(Object other) {
    AppLog.instance.trace(
      "lib/common/widgets/logged_network_image.dart::LoggedNetworkImage.operator==",
    );
    return other.runtimeType == runtimeType &&
        other is LoggedNetworkImage &&
        other.url == url &&
        other.scale == scale &&
        mapEquals(other.headers, headers);
  }

  @override
  int get hashCode {
    AppLog.instance.trace(
      "lib/common/widgets/logged_network_image.dart::LoggedNetworkImage.hashCode.get",
    );

    var headersHash = 0;
    final values = headers;
    if (values != null) {
      for (final name in values.keys) {
        headersHash ^= Object.hash(name, values[name]);
      }
    }
    return Object.hash(url, scale, headersHash);
  }

  @override
  String toString() {
    AppLog.instance.trace(
      "lib/common/widgets/logged_network_image.dart::LoggedNetworkImage.toString",
    );
    return '${objectRuntimeType(this, 'LoggedNetworkImage')}("$url", scale: ${scale.toStringAsFixed(1)}, headers: $headers)';
  }
}

/// Shared cover widget: decodes at display size (so the in-memory image cache
/// is not churned by full-size artwork), keeps the previous frame while
/// reloading, fades in newly loaded covers, and dims artwork slightly in dark
/// mode.
class AppCoverImage extends StatelessWidget {
  const AppCoverImage({
    super.key,
    this.uri,
    this.localPath,
    this.size = 48,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.borderRadius,
    this.fallback,
    this.dim = true,
  });

  final Uri? uri;
  final String? localPath;
  final double size;
  final double? width;
  final double? height;
  final BoxFit fit;
  final BorderRadius? borderRadius;
  final Widget? fallback;
  final bool dim;

  @override
  Widget build(BuildContext context) {
    final w = width ?? size;
    final h = height ?? size;
    final logical = math.max(w, h);
    final dpr = MediaQuery.maybeOf(context)?.devicePixelRatio ?? 2.0;
    final px = (logical * dpr).round().clamp(32, 1024);
    final placeholder =
        fallback ?? const Center(child: Icon(Icons.album_outlined, size: 20));
    Widget frameBuilder(
      BuildContext context,
      Widget child,
      int? frame,
      bool wasSynchronouslyLoaded,
    ) {
      if (wasSynchronouslyLoaded) return child;
      return AnimatedOpacity(
        opacity: frame == null ? 0 : 1,
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOut,
        child: child,
      );
    }

    Widget buildImage() {
      final path = localPath;
      if (path != null && path.isNotEmpty) {
        return Image(
          image: ResizeImage(
            FileImage(File(path)),
            width: px,
            height: px,
            allowUpscaling: false,
          ),
          width: w,
          height: h,
          fit: fit,
          gaplessPlayback: true,
          frameBuilder: frameBuilder,
          errorBuilder: (_, _, _) {
            final remote = uri;
            if (remote == null) return placeholder;
            return Image(
              image: ResizeImage(
                LoggedNetworkImage(remote.toString()),
                width: px,
                height: px,
                allowUpscaling: false,
              ),
              width: w,
              height: h,
              fit: fit,
              gaplessPlayback: true,
              frameBuilder: frameBuilder,
              errorBuilder: (_, _, _) => placeholder,
            );
          },
        );
      }
      final remote = uri;
      if (remote == null) return placeholder;
      return Image(
        image: ResizeImage(
          LoggedNetworkImage(remote.toString()),
          width: px,
          height: px,
          allowUpscaling: false,
        ),
        width: w,
        height: h,
        fit: fit,
        gaplessPlayback: true,
        frameBuilder: frameBuilder,
        errorBuilder: (_, _, _) => placeholder,
      );
    }

    final shaded = Theme.of(context).brightness == Brightness.dark && dim;
    Widget child = SizedBox(
      width: w,
      height: h,
      child: Stack(
        fit: StackFit.expand,
        children: [
          buildImage(),
          if (shaded)
            IgnorePointer(
              child: ColoredBox(
                color: Colors.black.withValues(
                  alpha: logical >= 120 ? .12 : .09,
                ),
              ),
            ),
        ],
      ),
    );
    final radius = borderRadius;
    if (radius != null) {
      child = ClipRRect(borderRadius: radius, child: child);
    }
    return child;
  }
}
