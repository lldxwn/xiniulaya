// Adapted from PiliPlus lib/common/widgets/... colour extraction behaviour,
// commit d9e9626f1a3f89cd9ca85e18f61aaba02634e12a.
// Original source: https://github.com/bggRGjQaUbCoE/PiliPlus (GNU GPL v3).
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import "../../services/app_log.dart";
import "../theme.dart";
import "logged_network_image.dart";

/// Remembers the dominant tint of a cover so the player page can paint its
/// wash without sampling the image again on every rebuild.
///
/// Sampling reuses the provider instance the visible cover already uses, so the
/// image cache serves the decoded frame and no second download happens. The
/// cache is tiny and evicts the least recently used cover, which is enough for
/// the one cover that is on screen plus a short back/forward history.
class CoverTintCache {
  /// Edge of the square bitmap the cover is reduced to before sampling.
  static const int sampleEdge = 24;

  /// Maximum number of remembered covers.
  static const int capacity = 12;

  /// How long a single cover may take before the wash falls back to accent.
  static const Duration sampleTimeout = Duration(seconds: 8);

  static final Map<String, Color> _tints = <String, Color>{};
  static final Map<String, Future<Color?>> _pending =
      <String, Future<Color?>>{};

  /// Returns the remembered tint of [url], or null when unknown.
  ///
  /// A hit refreshes the entry's recency so the visible cover survives eviction.
  static Color? peek(String? url) {
    AppLog.instance.trace(
      "lib/common/widgets/cover_playback_backdrop.dart::CoverTintCache.peek",
    );
    if (url == null || url.isEmpty) return null;
    final value = _tints.remove(url);
    if (value == null) return null;
    _tints[url] = value;
    return value;
  }

  /// Samples [provider] once and remembers the result for [cacheKey].
  ///
  /// Returns null when the image cannot be decoded; callers paint an accent
  /// fallback instead of failing.
  static Future<Color?> resolve(ImageProvider provider, String cacheKey) {
    AppLog.instance.trace(
      "lib/common/widgets/cover_playback_backdrop.dart::CoverTintCache.resolve",
    );
    final remembered = _tints[cacheKey];
    if (remembered != null) return Future<Color?>.value(remembered);
    final inflight = _pending[cacheKey];
    if (inflight != null) return inflight;
    final result = Completer<Color?>();
    final future = result.future;
    _pending[cacheKey] = future;
    unawaited(_decode(provider, cacheKey, result));
    return future;
  }

  /// Number of remembered covers.
  static int get length {
    AppLog.instance.trace(
      "lib/common/widgets/cover_playback_backdrop.dart::CoverTintCache.length.get",
    );
    return _tints.length;
  }

  /// Drops every remembered tint and pending sample.
  static void clear() {
    AppLog.instance.trace(
      "lib/common/widgets/cover_playback_backdrop.dart::CoverTintCache.clear",
    );
    _tints.clear();
    _pending.clear();
  }

  static void _remember(String cacheKey, Color tint) {
    AppLog.instance.trace(
      "lib/common/widgets/cover_playback_backdrop.dart::CoverTintCache._remember",
    );
    _tints
      ..remove(cacheKey)
      ..[cacheKey] = tint;
    while (_tints.length > capacity) {
      _tints.remove(_tints.keys.first);
    }
  }

  static Future<void> _decode(
    ImageProvider provider,
    String cacheKey,
    Completer<Color?> result,
  ) async {
    AppLog.instance.trace(
      "lib/common/widgets/cover_playback_backdrop.dart::CoverTintCache._decode",
    );
    final stream = provider.resolve(ImageConfiguration.empty);
    final loaded = Completer<ui.Image?>();
    final listener = ImageStreamListener(
      (image, synchronousCall) {
        AppLog.instance.trace(
          "lib/common/widgets/cover_playback_backdrop.dart::CoverTintCache._decode.closure#1",
        );
        if (!loaded.isCompleted) loaded.complete(image.image);
      },
      onError: (error, stack) {
        AppLog.instance.trace(
          "lib/common/widgets/cover_playback_backdrop.dart::CoverTintCache._decode.closure#2",
        );
        if (loaded.isCompleted) return;
        _record('Cover tint image failed', error, stack ?? StackTrace.empty);
        loaded.complete(null);
      },
    );
    stream.addListener(listener);
    Color? tint;
    try {
      final image = await loaded.future.timeout(sampleTimeout);
      if (image != null) tint = await _tintOf(image);
    } catch (error, stack) {
      _record('Cover tint sampling failed', error, stack);
    } finally {
      // The frame belongs to the image cache; only stop listening.
      stream.removeListener(listener);
      if (tint != null) _remember(cacheKey, tint);
      _pending.remove(cacheKey);
      if (!result.isCompleted) result.complete(tint);
    }
  }

  /// Reduces [image] to [sampleEdge]² and reads a tint out of it.
  static Future<Color?> _tintOf(ui.Image image) async {
    AppLog.instance.trace(
      "lib/common/widgets/cover_playback_backdrop.dart::CoverTintCache._tintOf",
    );
    if (image.width <= 0 || image.height <= 0) return null;
    final edge = sampleEdge.toDouble();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      Rect.fromLTWH(0, 0, edge, edge),
      Paint()..filterQuality = FilterQuality.medium,
    );
    final picture = recorder.endRecording();
    final scaled = picture.toImageSync(sampleEdge, sampleEdge);
    picture.dispose();
    try {
      final data = await scaled.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) return null;
      return _histogram(data);
    } finally {
      scaled.dispose();
    }
  }

  /// Picks the most representative colour of a downsampled RGBA bitmap.
  ///
  /// Chromatic mid-tones are weighted up because a wash built from the average
  /// of a mostly white or mostly black cover looks identical to the fallback.
  static Color? _histogram(ByteData data) {
    AppLog.instance.trace(
      "lib/common/widgets/cover_playback_backdrop.dart::CoverTintCache._histogram",
    );
    final bytes = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    final weights = <int, double>{};
    final counts = <int, int>{};
    final sums = <int, List<double>>{};
    var pixels = 0;
    for (var offset = 0; offset + 3 < bytes.length; offset += 4) {
      if (bytes[offset + 3] < 32) continue;
      final red = bytes[offset].toDouble();
      final green = bytes[offset + 1].toDouble();
      final blue = bytes[offset + 2].toDouble();
      pixels++;
      final high = math.max(red, math.max(green, blue));
      final low = math.min(red, math.min(green, blue));
      final lightness = (high + low) / 510;
      if (lightness < .08 || lightness > .96) continue;
      final saturation = high <= 0 ? 0.0 : (high - low) / high;
      final weight =
          .2 + saturation * 2 + (1 - (lightness - .5).abs() * 2) * .6;
      final bucket =
          ((bytes[offset] >> 4) << 8) |
          ((bytes[offset + 1] >> 4) << 4) |
          (bytes[offset + 2] >> 4);
      weights[bucket] = (weights[bucket] ?? 0) + weight;
      counts[bucket] = (counts[bucket] ?? 0) + 1;
      final sum = sums[bucket] ?? (sums[bucket] = <double>[0, 0, 0]);
      sum[0] += red;
      sum[1] += green;
      sum[2] += blue;
    }
    if (pixels == 0 || weights.isEmpty) return null;
    var best = -1;
    var bestWeight = 0.0;
    for (final entry in weights.entries) {
      if (entry.value <= bestWeight) continue;
      best = entry.key;
      bestWeight = entry.value;
    }
    final sum = sums[best];
    final count = counts[best];
    if (sum == null || count == null || count <= 0) return null;
    return _normalize(
      Color.fromARGB(
        255,
        (sum[0] / count).round(),
        (sum[1] / count).round(),
        (sum[2] / count).round(),
      ),
    );
  }

  /// Keeps a sampled colour inside the range that reads as a tint in both
  /// brightness modes rather than as a grey smudge or a neon patch.
  static Color _normalize(Color color) {
    AppLog.instance.trace(
      "lib/common/widgets/cover_playback_backdrop.dart::CoverTintCache._normalize",
    );
    final hsl = HSLColor.fromColor(color);
    return hsl
        .withSaturation(hsl.saturation.clamp(.24, .68))
        .withLightness(hsl.lightness.clamp(.40, .60))
        .toColor();
  }

  static void _record(String operation, Object error, StackTrace stack) {
    AppLog.instance.trace(
      "lib/common/widgets/cover_playback_backdrop.dart::CoverTintCache._record",
    );
    final log = AppLog.instance;
    if (log.errorWasRecorded(error)) return;
    log.write(
      AppLogLevel.warning,
      'cover_tint',
      operation,
      error: error,
      stackTrace: stack,
    );
  }
}

/// A restrained background for the player: one vertical wash derived from the
/// current cover that fades into the page surface.
///
/// Only a tint is painted — never a blurred copy of the artwork — so the text
/// above it keeps its contrast on every cover.
class CoverPlaybackBackdrop extends StatefulWidget {
  const CoverPlaybackBackdrop({required this.coverUrl, this.child, super.key});

  /// Current cover; may be null before playback starts.
  final String? coverUrl;
  final Widget? child;

  @override
  State<CoverPlaybackBackdrop> createState() {
    AppLog.instance.trace(
      "lib/common/widgets/cover_playback_backdrop.dart::CoverPlaybackBackdrop.createState",
    );
    return _CoverPlaybackBackdropState();
  }
}

class _CoverPlaybackBackdropState extends State<CoverPlaybackBackdrop> {
  Color? _tint;

  @override
  void initState() {
    AppLog.instance.trace(
      "lib/common/widgets/cover_playback_backdrop.dart::_CoverPlaybackBackdropState.initState",
    );
    super.initState();
    _tint = CoverTintCache.peek(widget.coverUrl);
    unawaited(_resolve());
  }

  @override
  void didUpdateWidget(covariant CoverPlaybackBackdrop oldWidget) {
    AppLog.instance.trace(
      "lib/common/widgets/cover_playback_backdrop.dart::_CoverPlaybackBackdropState.didUpdateWidget",
    );
    super.didUpdateWidget(oldWidget);
    if (oldWidget.coverUrl == widget.coverUrl) return;
    _tint = CoverTintCache.peek(widget.coverUrl);
    unawaited(_resolve());
  }

  Future<void> _resolve() {
    AppLog.instance.trace(
      "lib/common/widgets/cover_playback_backdrop.dart::_CoverPlaybackBackdropState._resolve",
    );
    final url = widget.coverUrl;
    if (url == null || url.isEmpty) return Future<void>.value();
    if (CoverTintCache.peek(url) != null) return Future<void>.value();
    return CoverTintCache.resolve(LoggedNetworkImage(url), url)
        .then<void>((tint) {
          AppLog.instance.trace(
            "lib/common/widgets/cover_playback_backdrop.dart::_CoverPlaybackBackdropState._resolve.closure#1",
          );
          if (!mounted || tint == null || url != widget.coverUrl) return;
          setState(() {
            AppLog.instance.trace(
              "lib/common/widgets/cover_playback_backdrop.dart::_CoverPlaybackBackdropState._resolve.closure#1.closure#1",
            );
            _tint = tint;
          });
        })
        .catchError((Object error, StackTrace stack) {
          AppLog.instance.trace(
            "lib/common/widgets/cover_playback_backdrop.dart::_CoverPlaybackBackdropState._resolve.closure#2",
          );
          // A missing tint is decorative only; the accent fallback stays.
        });
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/common/widgets/cover_playback_backdrop.dart::_CoverPlaybackBackdropState.build",
    );
    final palette = AppPalette.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final base = dark ? palette.bg : palette.surface;
    final wash = _tint ?? palette.accent;
    final top = Color.alphaBlend(
      wash.withValues(alpha: dark ? .22 : .14),
      base,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [top, base, base],
          stops: const [0, .46, 1],
        ),
      ),
      child: widget.child ?? const SizedBox.expand(),
    );
  }
}
