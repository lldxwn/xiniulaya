import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../common/theme.dart';
import '../models/manuscript.dart';
import '../services/app_log.dart';

/// Index of the segment currently being played.
///
/// A segment stays active after its own end until the next one starts, so the
/// two-line preview and the full-screen reader never blank out between lines.
/// Before the first segment starts the first line is treated as active (and
/// fully unread); after the last one it stays active (and fully read).
int manuscriptActiveIndex(Manuscript manuscript, int positionMs) {
  final segments = manuscript.segments;
  if (segments.isEmpty) return -1;
  var low = 0;
  var high = segments.length;
  while (low < high) {
    final mid = (low + high) ~/ 2;
    if (segments[mid].start <= positionMs) {
      low = mid + 1;
    } else {
      high = mid;
    }
  }
  return math.max(0, low - 1);
}

/// Number of characters of [segment] that have already been spoken at
/// [positionMs]. Words are interpolated by character so highlighting advances
/// character by character even when the service only reports word timings.
int manuscriptReadCharacters(ManuscriptSegment segment, int positionMs) {
  final textLength = segment.text.length;
  if (textLength == 0) return 0;
  if (positionMs <= segment.start) return 0;
  if (positionMs >= segment.end) return textLength;
  final words = segment.words;
  if (words.isEmpty) {
    final span = segment.end - segment.start;
    if (span <= 0) return textLength;
    final ratio = ((positionMs - segment.start) / span).clamp(0.0, 1.0);
    return (textLength * ratio).floor().clamp(0, textLength);
  }
  var low = 0;
  var high = words.length;
  while (low < high) {
    final mid = (low + high) ~/ 2;
    if (words[mid].start <= positionMs) {
      low = mid + 1;
    } else {
      high = mid;
    }
  }
  final index = low - 1;
  if (index < 0) return 0;
  final word = words[index];
  final wordEnd = math.min(textLength, word.offset + word.text.length);
  if (positionMs >= word.end) return math.max(0, wordEnd).clamp(0, textLength);
  final span = word.end - word.start;
  if (span <= 0) return math.max(0, wordEnd).clamp(0, textLength);
  final ratio = ((positionMs - word.start) / span).clamp(0.0, 1.0);
  final shown = (ratio * word.text.length).ceil();
  return (word.offset + shown).clamp(0, math.max(0, wordEnd));
}

/// Builds the inline span for [segment] with the played prefix in [readColor]
/// and the remaining suffix in [unreadColor].
TextSpan manuscriptTimedSpan(
  ManuscriptSegment segment,
  int positionMs, {
  required TextStyle baseStyle,
  required Color readColor,
  required Color unreadColor,
}) {
  final text = segment.text;
  final read = manuscriptReadCharacters(segment, positionMs);
  if (read <= 0) {
    return TextSpan(
      text: text,
      style: baseStyle.copyWith(color: unreadColor),
    );
  }
  if (read >= text.length) {
    return TextSpan(
      text: text,
      style: baseStyle.copyWith(color: readColor),
    );
  }
  return TextSpan(
    style: baseStyle,
    children: [
      TextSpan(
        text: text.substring(0, read),
        style: baseStyle.copyWith(color: readColor),
      ),
      TextSpan(
        text: text.substring(read),
        style: baseStyle.copyWith(color: unreadColor),
      ),
    ],
  );
}

/// Breaks [text] into the visual lines it will actually render as at
/// [maxWidth]. The compact preview uses these ranges to show exactly two
/// single-line rows of continuous text instead of whole paragraphs.
List<TextRange> manuscriptVisualLines({
  required String text,
  required TextStyle style,
  required TextScaler textScaler,
  required double maxWidth,
}) {
  if (text.isEmpty) return const [];
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    textScaler: textScaler,
    maxLines: null,
  )..layout(maxWidth: math.max(1, maxWidth));
  final ranges = <TextRange>[];
  var start = 0;
  while (start < text.length) {
    final boundary = painter.getLineBoundary(TextPosition(offset: start));
    final end = boundary.end > start
        ? math.min(boundary.end, text.length)
        : start + 1;
    ranges.add(TextRange(start: start, end: end));
    start = end;
  }
  painter.dispose();
  return ranges;
}

/// Two rolling lines of live manuscript shown above the progress bar.
///
/// The full manuscript is laid out at the current width and split into
/// visual lines, so each slot always holds exactly one line of text. The
/// first slot is the line being read and advances character by character;
/// the second slot is the preloaded next line. When the active line finishes
/// the next line slides up and the following line enters from below.
class ManuscriptLiveLines extends StatefulWidget {
  const ManuscriptLiveLines({
    required this.manuscript,
    required this.position,
    this.onTap,
    super.key,
  });

  final Manuscript manuscript;

  /// Playback position in milliseconds.
  final int position;
  final VoidCallback? onTap;

  /// Font size of the two-line preview.
  static const double fontSize = 16;

  /// Height of one fixed visual-line slot.
  static const double itemHeight = 28;

  /// Vertical gap between the two visual lines.
  static const double gap = 4;

  /// Total height occupied by the preview.
  static const double height = itemHeight * 2 + gap;

  @override
  State<ManuscriptLiveLines> createState() => _ManuscriptLiveLinesState();
}

class _ManuscriptLiveLinesState extends State<ManuscriptLiveLines>
    with SingleTickerProviderStateMixin {
  late final AnimationController _slide;
  int _active = 0;
  int? _from;

  String _text = '';
  List<int> _segmentStarts = const [];
  List<TextRange> _lines = const [];
  Object? _layoutKey;

  @override
  void initState() {
    super.initState();
    AppLog.instance.trace(
      'lib/pages/timed_manuscript_reader.dart::_ManuscriptLiveLinesState.initState',
    );
    _slide = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
    )..addStatusListener(_handleStatus);
    _prepareText();
  }

  void _prepareText() {
    final buffer = StringBuffer();
    final starts = <int>[];
    for (final segment in widget.manuscript.segments) {
      starts.add(buffer.length);
      buffer.write(segment.text);
    }
    _text = buffer.toString();
    _segmentStarts = starts;
    _lines = const [];
    _layoutKey = null;
  }

  int get _readCharacters {
    final segments = widget.manuscript.segments;
    final active = manuscriptActiveIndex(widget.manuscript, widget.position);
    if (active < 0 || active >= segments.length) return 0;
    final start = active < _segmentStarts.length ? _segmentStarts[active] : 0;
    return start + manuscriptReadCharacters(segments[active], widget.position);
  }

  int _lineForRead(int read) {
    if (_lines.isEmpty) return 0;
    for (var index = 0; index < _lines.length; index++) {
      if (read < _lines[index].end) return index;
    }
    return _lines.length - 1;
  }

  void _handleStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && _from != null && mounted) {
      setState(() => _from = null);
    }
  }

  void _advance({required bool animate}) {
    final next = _lineForRead(_readCharacters);
    if (next == _active) return;
    if (animate && next == _active + 1) {
      _from = _active;
      _active = next;
      _slide.forward(from: 0);
      return;
    }
    _slide.stop();
    _slide.value = 0;
    _from = null;
    _active = next;
  }

  @override
  void didUpdateWidget(covariant ManuscriptLiveLines oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.manuscript, widget.manuscript)) {
      _slide.stop();
      _slide.value = 0;
      _from = null;
      _active = 0;
      _prepareText();
      return;
    }
    if (widget.position == oldWidget.position || _lines.isEmpty) return;
    _advance(animate: true);
  }

  @override
  void dispose() {
    _slide.dispose();
    super.dispose();
  }

  void _syncLayout({
    required double width,
    required TextStyle style,
    required TextScaler scaler,
  }) {
    final key = (
      _text,
      width.toStringAsFixed(1),
      scaler.scale(ManuscriptLiveLines.fontSize).toStringAsFixed(2),
    );
    if (_layoutKey == key) return;
    _layoutKey = key;
    _lines = manuscriptVisualLines(
      text: _text,
      style: style,
      textScaler: scaler,
      maxWidth: width,
    );
    final next = _lineForRead(_readCharacters);
    if (next != _active) {
      _slide.stop();
      _slide.value = 0;
      _from = null;
      _active = next;
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final segments = widget.manuscript.segments;
    if (segments.isEmpty) {
      return const SizedBox(height: ManuscriptLiveLines.height);
    }
    const extent = ManuscriptLiveLines.itemHeight + ManuscriptLiveLines.gap;
    final base = DefaultTextStyle.of(context).style.merge(
      const TextStyle(
        fontSize: ManuscriptLiveLines.fontSize,
        height: 1.5,
        letterSpacing: .1,
      ),
    );

    Widget line(int index, {required int read}) {
      if (index < 0 || index >= _lines.length) {
        return const SizedBox(height: ManuscriptLiveLines.itemHeight);
      }
      final range = _lines[index];
      final text = _text.substring(range.start, range.end);
      final readInLine = (read - range.start).clamp(0, text.length);
      final readColor = palette.textPrimary;
      final unreadColor = index == _active
          ? palette.textFaint
          : palette.textFaint.withValues(alpha: .62);
      final TextSpan span;
      if (readInLine <= 0) {
        span = TextSpan(
          text: text,
          style: base.copyWith(color: unreadColor),
        );
      } else if (readInLine >= text.length) {
        span = TextSpan(
          text: text,
          style: base.copyWith(color: readColor),
        );
      } else {
        span = TextSpan(
          style: base,
          children: [
            TextSpan(
              text: text.substring(0, readInLine),
              style: base.copyWith(color: readColor),
            ),
            TextSpan(
              text: text.substring(readInLine),
              style: base.copyWith(color: unreadColor),
            ),
          ],
        );
      }
      return SizedBox(
        height: ManuscriptLiveLines.itemHeight,
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text.rich(
            span,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.clip,
            style: base,
          ),
        ),
      );
    }

    Widget pair(int start, int read) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          line(start, read: read),
          const SizedBox(height: ManuscriptLiveLines.gap),
          line(start + 1, read: read),
        ],
      );
    }

    // Compact preview text never grows past 1.1x so two single-line slots
    // always fit; the full-screen reader follows system scale.
    return MediaQuery.withClampedTextScaling(
      minScaleFactor: 1,
      maxScaleFactor: 1.1,
      child: Semantics(
        button: widget.onTap != null,
        label: '实时文稿',
        hint: '点击展开完整文稿',
        child: ExcludeSemantics(
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: widget.onTap,
              borderRadius: BorderRadius.circular(12),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final scaler = MediaQuery.textScalerOf(context);
                  _syncLayout(
                    width: math.max(1, constraints.maxWidth),
                    style: base,
                    scaler: scaler,
                  );
                  final read = _readCharacters;
                  return ClipRect(
                    child: SizedBox(
                      height: ManuscriptLiveLines.height,
                      child: AnimatedBuilder(
                        animation: _slide,
                        builder: (context, _) {
                          final t = _slide.value;
                          final from = _from;
                          final animating = from != null && t < 1;
                          return Stack(
                            clipBehavior: Clip.hardEdge,
                            children: [
                              if (animating)
                                Positioned(
                                  left: 0,
                                  right: 0,
                                  top: -t * extent,
                                  child: pair(from, read),
                                ),
                              Positioned(
                                left: 0,
                                right: 0,
                                top: animating ? (1 - t) * extent : 0,
                                child: pair(_active, read),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Time at the start of [offset] within [segment]. Used when the listener taps
/// a visual line in the full-screen reader to jump playback to that line.
int manuscriptTimeForOffset(ManuscriptSegment segment, int offset) {
  final length = segment.text.length;
  if (length == 0) return segment.start;
  if (offset <= 0) return segment.start;
  if (offset >= length) return segment.end;
  final words = segment.words;
  if (words.isNotEmpty) {
    for (final word in words) {
      final start = word.offset;
      final end = math.min(length, word.offset + word.text.length);
      if (offset >= start && offset < end) {
        if (end <= start) return word.start;
        final ratio = (offset - start) / (end - start);
        return (word.start + (word.end - word.start) * ratio).round();
      }
      if (offset < start) return word.start;
    }
    return segment.end;
  }
  final ratio = offset / length;
  return (segment.start + (segment.end - segment.start) * ratio).round();
}

/// One visual line of the full-screen reader, tied back to the paragraph and
/// character range it was laid out from.
class _ReaderLine {
  const _ReaderLine({
    required this.segmentIndex,
    required this.start,
    required this.end,
    required this.globalStart,
    required this.globalEnd,
    required this.segmentEnd,
  });

  final int segmentIndex;
  final int start;
  final int end;
  final int globalStart;
  final int globalEnd;
  final bool segmentEnd;
}

/// Full-screen timed manuscript. The text is split into visual lines at the
/// current width, the line being spoken stays in the vertical middle, and the
/// spoken prefix of that line advances character by character.
/// 文稿字号档位：前段每档 1.5–2.5 号，越往后跨度越大，便于在有限屏幕里
/// 调到足够醒目的特大字号。播放页与全屏文稿页共用这套档位。
class ManuscriptFontLevel {
  const ManuscriptFontLevel(this.name, this.size);
  final String name;
  final double size;
}

const List<ManuscriptFontLevel> kManuscriptFontLevels = [
  ManuscriptFontLevel('迷你', 12),
  ManuscriptFontLevel('小', 14),
  ManuscriptFontLevel('偏小', 16),
  ManuscriptFontLevel('略小', 18.5),
  ManuscriptFontLevel('标准', 21),
  ManuscriptFontLevel('偏大', 24),
  ManuscriptFontLevel('大', 28),
  ManuscriptFontLevel('较大', 33),
  ManuscriptFontLevel('巨大', 40),
  ManuscriptFontLevel('超大', 50),
  ManuscriptFontLevel('特大', 62),
  ManuscriptFontLevel('巨无霸', 76),
];

const double kMinManuscriptFontSize = 12;
const double kMaxManuscriptFontSize = 76;
const double kDefaultManuscriptFontSize = 21;

/// 离 [size] 最近的字号档位下标。
int manuscriptFontLevelIndex(double size) {
  var best = 0;
  var gap = double.infinity;
  for (var i = 0; i < kManuscriptFontLevels.length; i++) {
    final diff = (kManuscriptFontLevels[i].size - size).abs();
    if (diff < gap) {
      gap = diff;
      best = i;
    }
  }
  return best;
}

class TimedManuscriptReader extends StatefulWidget {
  const TimedManuscriptReader({
    required this.manuscript,
    required this.position,
    required this.onSeek,
    this.onTogglePlay,
    this.fontSize = kDefaultManuscriptFontSize,
    super.key,
  });

  final Manuscript manuscript;

  /// Playback position in milliseconds.
  final int position;
  final ValueChanged<int>? onSeek;

  /// Tapping the line currently being played toggles pause/resume instead of
  /// seeking, so the active line doubles as a playback control.
  final VoidCallback? onTogglePlay;

  /// Reading font size in logical pixels.
  final double fontSize;

  @override
  State<TimedManuscriptReader> createState() => _TimedManuscriptReaderState();
}

class _TimedManuscriptReaderState extends State<TimedManuscriptReader> {
  static const double _lineHeightFactor = 1.9;
  static const double _segmentGap = 20;
  static const double _horizontalPadding = 22;
  static const double _maxTextWidth = 720;

  /// 文本列宽：窄屏（手机）占满可用宽度；桌面宽屏随窗口按比例放大，
  /// 上限 1200dp，保证长行阅读体验，避免左右大片空白。
  static double _textColumnWidth(double available) {
    if (available <= _maxTextWidth) return available;
    return math.max(_maxTextWidth, math.min(available * 0.86, 1200));
  }

  final ScrollController _scroll = ScrollController();

  List<int> _segmentStarts = const [];
  List<_ReaderLine> _lines = const [];
  List<double> _tops = const [];
  Object? _geometryKey;
  int _active = -1;
  double _scheduledViewport = -1;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  int get _readCharacters {
    final segments = widget.manuscript.segments;
    final active = manuscriptActiveIndex(widget.manuscript, widget.position);
    if (active < 0 || active >= segments.length) return 0;
    final start = active < _segmentStarts.length ? _segmentStarts[active] : 0;
    return start + manuscriptReadCharacters(segments[active], widget.position);
  }

  int _lineForRead(int read) {
    if (_lines.isEmpty) return 0;
    for (var index = 0; index < _lines.length; index++) {
      if (read < _lines[index].globalEnd) return index;
    }
    return _lines.length - 1;
  }

  void _buildGeometry({
    required double contentWidth,
    required TextStyle style,
    required TextScaler scaler,
    required double lineHeight,
    required Object key,
  }) {
    final segments = widget.manuscript.segments;
    final starts = <int>[];
    final lines = <_ReaderLine>[];
    var globalOffset = 0;
    for (var index = 0; index < segments.length; index++) {
      final segment = segments[index];
      starts.add(globalOffset);
      final ranges = manuscriptVisualLines(
        text: segment.text,
        style: style,
        textScaler: scaler,
        maxWidth: contentWidth,
      );
      for (var lineIndex = 0; lineIndex < ranges.length; lineIndex++) {
        final range = ranges[lineIndex];
        lines.add(
          _ReaderLine(
            segmentIndex: index,
            start: range.start,
            end: range.end,
            globalStart: globalOffset + range.start,
            globalEnd: globalOffset + range.end,
            segmentEnd: lineIndex == ranges.length - 1,
          ),
        );
      }
      globalOffset += segment.text.length;
    }
    final tops = <double>[];
    var cursor = 0.0;
    for (final line in lines) {
      tops.add(cursor);
      cursor += lineHeight + (line.segmentEnd ? _segmentGap : 0);
    }
    _segmentStarts = starts;
    _lines = lines;
    _tops = tops;
    _geometryKey = key;
    _active = -1;
  }

  void _centerOn(int index, {required bool animate}) {
    if (!mounted || !_scroll.hasClients || index < 0 || index >= _tops.length) {
      return;
    }
    final target = _tops[index].clamp(0.0, _scroll.position.maxScrollExtent);
    if ((_scroll.offset - target).abs() < 1) return;
    if (!animate || MediaQuery.disableAnimationsOf(context)) {
      _scroll.jumpTo(target);
      return;
    }
    unawaited(
      _scroll.animateTo(
        target,
        duration: const Duration(milliseconds: 460),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      'lib/pages/timed_manuscript_reader.dart::_TimedManuscriptReaderState.build',
    );
    final palette = AppPalette.of(context);
    final segments = widget.manuscript.segments;
    if (segments.isEmpty) {
      return const Center(child: Text('此声音暂无文稿'));
    }
    final scaler = MediaQuery.textScalerOf(context);
    final fontSize = widget.fontSize.clamp(
      kMinManuscriptFontSize,
      kMaxManuscriptFontSize,
    );
    final scaledFont = scaler.scale(fontSize);
    final lineHeight = scaledFont * _lineHeightFactor;
    final base = DefaultTextStyle.of(context).style.merge(
      TextStyle(
        fontSize: fontSize,
        height: _lineHeightFactor,
        letterSpacing: .2,
        fontWeight: FontWeight.w500,
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewportHeight = constraints.maxHeight;
        final maxWidth = _textColumnWidth(constraints.maxWidth);
        // Leave a 12dp gutter on the left for the active-line marker and
        // measure with exactly the width the text will later be given.
        final contentWidth = math.max(
          80.0,
          maxWidth - _horizontalPadding * 2 - 12,
        );
        final geometryKey = (
          widget.manuscript,
          contentWidth.toStringAsFixed(1),
          scaledFont.toStringAsFixed(2),
        );
        final geometryChanged = _geometryKey != geometryKey;
        if (geometryChanged) {
          _buildGeometry(
            contentWidth: contentWidth,
            style: base,
            scaler: scaler,
            lineHeight: lineHeight,
            key: geometryKey,
          );
        }
        final read = _readCharacters;
        final active = _lineForRead(read);
        final viewportChanged =
            (_scheduledViewport - viewportHeight).abs() > .5;
        if (active != _active || viewportChanged) {
          final animate = active != _active && _active >= 0 && !geometryChanged;
          _active = active;
          _scheduledViewport = viewportHeight;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _centerOn(active, animate: animate);
          });
        }
        final edge = math.max(0.0, (viewportHeight - lineHeight) / 2);
        final list = ListView.builder(
          key: const ValueKey('timedManuscriptScroll'),
          controller: _scroll,
          physics: const ClampingScrollPhysics(),
          padding: EdgeInsets.only(top: edge, bottom: edge),
          itemCount: _lines.length,
          // 明确每行高度，让滚动范围精确可算；否则字号变化后按旧行高估算
          // 滚动范围，跳转到当前行时会被截断或偏移，把朗读行挤出屏幕。
          itemExtentBuilder: (index, _) {
            if (index < 0 || index >= _lines.length) return null;
            return lineHeight + (_lines[index].segmentEnd ? _segmentGap : 0);
          },
          itemBuilder: (context, index) =>
              _lineItem(index, active, read, base, scaler, palette, lineHeight),
        );
        return ClipRect(
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (bounds) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.transparent,
                Colors.transparent,
                Colors.black,
                Colors.black,
                Colors.transparent,
              ],
              stops: [0, .04, .2, .86, 1],
            ).createShader(bounds),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxWidth),
                child: list,
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _lineItem(
    int index,
    int active,
    int read,
    TextStyle base,
    TextScaler scaler,
    AppPalette palette,
    double lineHeight,
  ) {
    final line = _lines[index];
    final segment = widget.manuscript.segments[line.segmentIndex];
    final text = segment.text
        .substring(line.start, line.end)
        .replaceAll('\n', ' ');
    final current = index == active;
    final TextSpan span;
    if (current) {
      final readInLine = (read - line.globalStart).clamp(0, text.length);
      if (readInLine <= 0) {
        span = TextSpan(
          text: text,
          style: base.copyWith(color: palette.textFaint),
        );
      } else if (readInLine >= text.length) {
        span = TextSpan(
          text: text,
          style: base.copyWith(color: palette.textPrimary),
        );
      } else {
        span = TextSpan(
          style: base,
          children: [
            TextSpan(
              text: text.substring(0, readInLine),
              style: base.copyWith(color: palette.textPrimary),
            ),
            TextSpan(
              text: text.substring(readInLine),
              style: base.copyWith(color: palette.textFaint),
            ),
          ],
        );
      }
    } else {
      final played = line.globalEnd <= read;
      span = TextSpan(
        text: text,
        style: base.copyWith(
          color: palette.textFaint.withValues(alpha: played ? .58 : .38),
        ),
      );
    }
    final height = lineHeight + (line.segmentEnd ? _segmentGap : 0);
    return KeyedSubtree(
      key: current ? const ValueKey('manuscriptActiveLine') : null,
      child: SizedBox(
        key: ValueKey('manuscriptLine:$index'),
        height: height,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: _horizontalPadding),
          child: SizedBox(
            height: lineHeight,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                if (current)
                  Positioned.fill(
                    left: -10,
                    right: -10,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: palette.accent.withValues(alpha: .06),
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                if (current)
                  Positioned(
                    left: 0,
                    top: 5,
                    bottom: 5,
                    child: Container(
                      width: 3,
                      decoration: BoxDecoration(
                        color: palette.accent,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                Positioned.fill(
                  left: 12,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: current && widget.onTogglePlay != null
                        ? () {
                            AppLog.instance.trace(
                              'lib/pages/timed_manuscript_reader.dart::_TimedManuscriptReaderState._lineItem.togglePlay',
                            );
                            widget.onTogglePlay!();
                          }
                        : widget.onSeek == null
                        ? null
                        : () {
                            AppLog.instance.trace(
                              'lib/pages/timed_manuscript_reader.dart::_TimedManuscriptReaderState._lineItem.closure#1',
                            );
                            widget.onSeek!(
                              manuscriptTimeForOffset(segment, line.start),
                            );
                          },
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text.rich(
                        span,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: base,
                        textScaler: scaler,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
