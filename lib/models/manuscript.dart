import '../services/app_log.dart';
import 'xmly_models.dart';

class Manuscript {
  final String content;
  final List<ManuscriptSegment> segments;

  const Manuscript({required this.content, this.segments = const []});

  /// The service's paragraph text is authoritative; word pieces only add timing.
  static Manuscript? fromTimedJson(Object? value) {
    AppLog.instance.trace(
      'lib/models/manuscript.dart::Manuscript.fromTimedJson',
    );
    var payload = value;
    if (payload is Map) {
      payload =
          payload['segments'] ?? payload['data'] ?? payload['list'] ?? payload;
    }
    if (payload is! List) {
      throw const XmlyException('protocol', '定时文稿响应格式无效');
    }
    final paragraphs = <({int index, ManuscriptSegment segment})>[];
    var hasText = false;
    for (final (index, raw) in payload.indexed) {
      if (raw is! Map) continue;
      final rawText = raw['text'];
      final rawPieces = raw['wordPieces'] ?? raw['words'];
      if (rawText is! String && rawPieces is! List) continue;
      final start = _time(raw['start']), end = _time(raw['end']);
      if (end < start) {
        throw const XmlyException('protocol', '定时文稿段落时间无效');
      }
      final pieces = rawPieces;
      if (pieces != null && pieces is! List) {
        throw const XmlyException('protocol', '定时文稿词语格式无效');
      }
      final parsedPieces = <({int index, int start, int end, String text})>[];
      if (pieces is List) {
        for (final (wordIndex, piece) in pieces.indexed) {
          if (piece is! Map) continue;
          final word = piece['word'];
          if (word is! String || word.isEmpty) continue;
          final wordStart = piece['start'];
          final wordEnd = piece['end'];
          if (wordStart is! int ||
              wordEnd is! int ||
              wordStart < 0 ||
              wordEnd < wordStart) {
            continue;
          }
          parsedPieces.add((
            index: wordIndex,
            start: wordStart,
            end: wordEnd,
            text: word,
          ));
        }
      }
      final text = rawText is String
          ? rawText
          : parsedPieces.map((piece) => piece.text).join();
      hasText = hasText || text.trim().isNotEmpty;
      final words = <({int index, ManuscriptWord word})>[];
      var cursor = 0;
      for (final piece in parsedPieces) {
        final offset = text.indexOf(piece.text, cursor);
        // Unaligned recognition pieces must not replace or truncate the text.
        if (offset < 0) continue;
        cursor = offset + piece.text.length;
        words.add((
          index: piece.index,
          word: ManuscriptWord(
            start: piece.start,
            end: piece.end,
            text: piece.text,
            offset: offset,
          ),
        ));
      }
      words.sort((a, b) {
        AppLog.instance.trace(
          'lib/models/manuscript.dart::Manuscript.fromTimedJson.closure#1',
        );
        final time = a.word.start.compareTo(b.word.start);
        return time != 0 ? time : a.index.compareTo(b.index);
      });
      paragraphs.add((
        index: index,
        segment: ManuscriptSegment(
          start: start,
          end: end,
          text: text,
          words: List.unmodifiable([for (final entry in words) entry.word]),
        ),
      ));
    }
    if (!hasText) return null;
    paragraphs.sort((a, b) {
      AppLog.instance.trace(
        'lib/models/manuscript.dart::Manuscript.fromTimedJson.closure#2',
      );
      final time = a.segment.start.compareTo(b.segment.start);
      return time != 0 ? time : a.index.compareTo(b.index);
    });
    final segments = List<ManuscriptSegment>.unmodifiable([
      for (final entry in paragraphs) entry.segment,
    ]);
    return Manuscript(
      content: [for (final segment in segments) segment.text].join('\n\n'),
      segments: segments,
    );
  }

  static int _time(Object? value) {
    AppLog.instance.trace('lib/models/manuscript.dart::Manuscript._time');
    if (value is! int || value < 0) {
      throw const XmlyException('protocol', '定时文稿时间格式无效');
    }
    return value;
  }
}

class ManuscriptSegment {
  final int start;
  final int end;
  final String text;
  final List<ManuscriptWord> words;

  const ManuscriptSegment({
    required this.start,
    required this.end,
    required this.text,
    this.words = const [],
  });
}

class ManuscriptWord {
  final int start;
  final int end;
  final String text;
  final int offset;

  const ManuscriptWord({
    required this.start,
    required this.end,
    required this.text,
    required this.offset,
  });
}
