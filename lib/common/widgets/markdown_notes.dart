import 'package:flutter/material.dart';

import '../theme.dart';
import '../../services/app_log.dart';

/// A single block parsed from lightweight Markdown release notes.
class MarkdownBlock {
  const MarkdownBlock(this.kind, this.text, {this.level = 0, this.marker = ''});

  final MarkdownBlockKind kind;
  final String text;

  /// Heading level (1 for `#`, 2 for `##`, ...).
  final int level;

  /// Original ordered-list marker such as `1.`.
  final String marker;

  @override
  bool operator ==(Object other) {
    return other is MarkdownBlock &&
        other.kind == kind &&
        other.text == text &&
        other.level == level &&
        other.marker == marker;
  }

  @override
  int get hashCode => Object.hash(kind, text, level, marker);
}

enum MarkdownBlockKind {
  heading,
  bullet,
  ordered,
  paragraph,
  quote,
  code,
  divider,
}

final _headingPattern = RegExp(r'^(#{1,6})\s+(.*?)\s*#*\s*$');
final _bulletPattern = RegExp(r'^\s*[-*+•]\s+(.*)$');
final _orderedPattern = RegExp(r'^\s*(\d+)[.)]\s+(.*)$');
final _quotePattern = RegExp(r'^\s*>\s?(.*)$');
final _dividerPattern = RegExp(r'^\s*((\*\s*){3,}|(-\s*){3,}|(_\s*){3,})$');
final _commentPattern = RegExp(r'<!--.*?-->', dotAll: true);

/// Parses the small Markdown subset used by GitHub release notes.
///
/// Only headings, lists, quotes, fenced code and horizontal rules are turned
/// into blocks; inline emphasis, code spans and links are handled while
/// painting. Keeping a separate block parser lets the dialog render proper
/// typography instead of showing raw `##` or `- ` markers.
List<MarkdownBlock> parseMarkdownNotes(String source) {
  AppLog.instance.trace(
    'lib/common/widgets/markdown_notes.dart::parseMarkdownNotes',
  );
  final text = source.replaceAll('\r\n', '\n').replaceAll(_commentPattern, '');
  final blocks = <MarkdownBlock>[];
  final lines = text.split('\n');
  final paragraph = <String>[];
  final code = <String>[];
  var inCode = false;

  void flushParagraph() {
    if (paragraph.isEmpty) return;
    blocks.add(
      MarkdownBlock(MarkdownBlockKind.paragraph, paragraph.join(' ').trim()),
    );
    paragraph.clear();
  }

  void flushCode() {
    if (code.isEmpty) return;
    blocks.add(MarkdownBlock(MarkdownBlockKind.code, code.join('\n')));
    code.clear();
  }

  for (final raw in lines) {
    final line = raw.replaceFirst(RegExp(r'\s+$'), '');
    final fence =
        line.trimLeft().startsWith('```') || line.trimLeft().startsWith('~~~');
    if (fence) {
      if (inCode) {
        flushCode();
        inCode = false;
      } else {
        flushParagraph();
        inCode = true;
      }
      continue;
    }
    if (inCode) {
      code.add(raw);
      continue;
    }
    if (line.trim().isEmpty) {
      flushParagraph();
      continue;
    }
    final heading = _headingPattern.firstMatch(line);
    if (heading != null) {
      flushParagraph();
      blocks.add(
        MarkdownBlock(
          MarkdownBlockKind.heading,
          heading.group(2) ?? '',
          level: heading.group(1)!.length,
        ),
      );
      continue;
    }
    if (_dividerPattern.hasMatch(line)) {
      flushParagraph();
      blocks.add(const MarkdownBlock(MarkdownBlockKind.divider, ''));
      continue;
    }
    final bullet = _bulletPattern.firstMatch(line);
    if (bullet != null) {
      flushParagraph();
      blocks.add(
        MarkdownBlock(MarkdownBlockKind.bullet, bullet.group(1)!.trim()),
      );
      continue;
    }
    final ordered = _orderedPattern.firstMatch(line);
    if (ordered != null) {
      flushParagraph();
      blocks.add(
        MarkdownBlock(
          MarkdownBlockKind.ordered,
          ordered.group(2)!.trim(),
          marker: '${ordered.group(1)}.',
        ),
      );
      continue;
    }
    final quote = _quotePattern.firstMatch(line);
    if (quote != null) {
      flushParagraph();
      blocks.add(
        MarkdownBlock(MarkdownBlockKind.quote, quote.group(1)!.trim()),
      );
      continue;
    }
    paragraph.add(line.trim());
  }
  flushParagraph();
  flushCode();
  return blocks;
}

final _inlinePattern = RegExp(
  r'\*\*(.+?)\*\*|__(.+?)__|`([^`\n]+)`|\*([^*\n]+)\*|(?<![A-Za-z0-9_])_([^_\n]+)_(?![A-Za-z0-9_])|\[([^\]]+)\]\(([^)]+)\)',
);

/// Renders release notes with the app's own typography and palette.
class MarkdownNotes extends StatelessWidget {
  const MarkdownNotes({required this.source, super.key});

  final String source;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      'lib/common/widgets/markdown_notes.dart::MarkdownNotes.build',
    );
    final palette = AppPalette.of(context);
    final blocks = parseMarkdownNotes(source);
    if (blocks.isEmpty) {
      return Text(
        '此版本未提供更新说明。',
        style: TextStyle(
          fontSize: 13.5,
          height: 1.6,
          color: palette.textSecondary,
        ),
      );
    }
    final body = TextStyle(
      fontSize: 13.5,
      height: 1.62,
      color: palette.textSecondary,
    );
    final children = <Widget>[];
    for (var index = 0; index < blocks.length; index++) {
      final block = blocks[index];
      final first = index == 0;
      switch (block.kind) {
        case MarkdownBlockKind.heading:
          final primary = block.level <= 2;
          children.add(
            Padding(
              padding: EdgeInsets.only(
                top: first ? 0 : (primary ? 14 : 10),
                bottom: 4,
              ),
              child: Text.rich(
                TextSpan(
                  children: _inlineSpans(
                    block.text,
                    TextStyle(
                      fontSize: primary ? 15 : 14,
                      height: 1.4,
                      fontWeight: FontWeight.w600,
                      color: palette.textPrimary,
                    ),
                    palette,
                    boldColor: palette.textPrimary,
                  ),
                ),
              ),
            ),
          );
        case MarkdownBlockKind.bullet:
          children.add(
            Padding(
              padding: EdgeInsets.only(
                top: first
                    ? 0
                    : (index > 0 &&
                              blocks[index - 1].kind == MarkdownBlockKind.bullet
                          ? 6
                          : 8),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 16,
                    child: Text(
                      '•',
                      style: body.copyWith(
                        color: palette.textFaint,
                        height: 1.62,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: _inlineSpans(
                          block.text,
                          body,
                          palette,
                          boldColor: palette.textPrimary,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        case MarkdownBlockKind.ordered:
          children.add(
            Padding(
              padding: EdgeInsets.only(top: first ? 0 : 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 24,
                    child: Text(
                      block.marker,
                      style: body.copyWith(
                        color: palette.textFaint,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: _inlineSpans(
                          block.text,
                          body,
                          palette,
                          boldColor: palette.textPrimary,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        case MarkdownBlockKind.paragraph:
          children.add(
            Padding(
              padding: EdgeInsets.only(top: first ? 0 : 8),
              child: Text.rich(
                TextSpan(
                  children: _inlineSpans(
                    block.text,
                    body,
                    palette,
                    boldColor: palette.textPrimary,
                  ),
                ),
              ),
            ),
          );
        case MarkdownBlockKind.quote:
          children.add(
            Padding(
              padding: EdgeInsets.only(top: first ? 0 : 8),
              child: Container(
                padding: const EdgeInsets.only(left: 10),
                decoration: BoxDecoration(
                  border: Border(
                    left: BorderSide(
                      color: palette.accent.withValues(alpha: .45),
                      width: 3,
                    ),
                  ),
                ),
                child: Text.rich(
                  TextSpan(
                    children: _inlineSpans(
                      block.text,
                      body.copyWith(color: palette.textSecondary),
                      palette,
                      boldColor: palette.textPrimary,
                    ),
                  ),
                ),
              ),
            ),
          );
        case MarkdownBlockKind.code:
          children.add(
            Padding(
              padding: EdgeInsets.only(top: first ? 0 : 8),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: palette.raised,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: palette.hairline),
                ),
                child: Text(
                  block.text,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12,
                    height: 1.5,
                    color: palette.textSecondary,
                  ),
                ),
              ),
            ),
          );
        case MarkdownBlockKind.divider:
          children.add(
            Padding(
              padding: EdgeInsets.symmetric(vertical: first ? 0 : 8),
              child: Divider(height: 1, thickness: 1, color: palette.hairline),
            ),
          );
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }

  List<InlineSpan> _inlineSpans(
    String text,
    TextStyle style,
    AppPalette palette, {
    required Color boldColor,
  }) {
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final match in _inlinePattern.allMatches(text)) {
      if (match.start > cursor) {
        spans.add(
          TextSpan(text: text.substring(cursor, match.start), style: style),
        );
      }
      final bold = match.group(1) ?? match.group(2);
      final code = match.group(3);
      final italic = match.group(4) ?? match.group(5);
      final link = match.group(6);
      if (bold != null) {
        spans.addAll(
          _inlineSpans(
            bold,
            style.copyWith(fontWeight: FontWeight.w600, color: boldColor),
            palette,
            boldColor: boldColor,
          ),
        );
      } else if (code != null) {
        spans.add(
          TextSpan(
            text: code,
            style: style.copyWith(
              fontFamily: 'monospace',
              fontSize: (style.fontSize ?? 13.5) - 1,
              color: palette.textPrimary,
              backgroundColor: palette.raised,
            ),
          ),
        );
      } else if (italic != null) {
        spans.add(
          TextSpan(
            text: italic,
            style: style.copyWith(fontStyle: FontStyle.italic),
          ),
        );
      } else if (link != null) {
        spans.add(
          TextSpan(
            text: link,
            style: style.copyWith(
              color: palette.accent,
              decoration: TextDecoration.underline,
              decorationColor: palette.accent,
            ),
          ),
        );
      }
      cursor = match.end;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor), style: style));
    }
    return spans;
  }
}
