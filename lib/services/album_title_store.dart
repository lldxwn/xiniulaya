import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Remembers the concise album title shown by catalogue/list cards for each
/// album id, so downloads never fall back to the long promotional detail title
/// when a short one has been seen. Kept in memory and persisted under app data.
class AlbumTitleStore {
  AlbumTitleStore._();

  static final AlbumTitleStore instance = AlbumTitleStore._();
  static const _maxKnownPerAlbum = 8;

  final Map<String, String> _preferred = {};
  final Map<String, Set<String>> _known = {};
  String? _filePath;
  Future<void> _loading = Future<void>.value();
  Future<void> _writing = Future<void>.value();
  bool _dirty = false;

  static String _id(String value) =>
      value.trim().replaceFirst(RegExp(r'^xmly:'), '');

  static String _normalize(String value) =>
      value.replaceAll(RegExp(r'\s+'), ' ').trim();

  static bool _prefer(String candidate, String? current) {
    if (current == null || current.isEmpty) return true;
    if (candidate == current) return false;
    final candidatePromo = candidate.contains('|');
    final currentPromo = current.contains('|');
    // List/card titles normally omit the "|" promotional tail. Prefer them
    // over any detail title, then prefer the shorter concise variant.
    if (candidatePromo != currentPromo) return !candidatePromo;
    return candidate.length < current.length;
  }

  Future<void> load(String path) {
    _filePath = path;
    return _loading = _loading.then((_) async {
      try {
        final file = File(path);
        if (!await file.exists()) return;
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is! Map) return;
        final preferred = decoded['preferred'];
        if (preferred is Map) {
          for (final entry in preferred.entries) {
            final id = _id('${entry.key}');
            final title = _normalize('${entry.value}');
            if (id.isEmpty || title.isEmpty) continue;
            if (_prefer(title, _preferred[id])) _preferred[id] = title;
            _known.putIfAbsent(id, () => <String>{}).add(title);
          }
        }
        final known = decoded['known'];
        if (known is Map) {
          for (final entry in known.entries) {
            final id = _id('${entry.key}');
            if (id.isEmpty) continue;
            final titles = entry.value;
            if (titles is! List) continue;
            final set = _known.putIfAbsent(id, () => <String>{});
            for (final raw in titles) {
              final title = _normalize('$raw');
              if (title.isEmpty) continue;
              if (set.length >= _maxKnownPerAlbum && !set.contains(title)) {
                continue;
              }
              set.add(title);
              if (_prefer(title, _preferred[id])) _preferred[id] = title;
            }
          }
        }
      } catch (_) {
        // Title memory is a convenience; a corrupt cache is ignored safely.
      }
    });
  }

  void remember(String? albumId, String? rawTitle) {
    final id = _id(albumId ?? '');
    final title = _normalize(rawTitle ?? '');
    if (id.isEmpty || title.isEmpty) return;
    final known = _known.putIfAbsent(id, () => <String>{});
    var changed = false;
    if (!known.contains(title)) {
      if (known.length >= _maxKnownPerAlbum) return;
      known.add(title);
      changed = true;
    }
    if (_prefer(title, _preferred[id])) {
      _preferred[id] = title;
      changed = true;
    }
    if (changed) _scheduleWrite();
  }

  String? shortTitle(String? albumId) => _preferred[_id(albumId ?? '')];

  List<String> knownTitles(String? albumId) {
    final id = _id(albumId ?? '');
    final titles = <String>{
      ...?_known[id],
      if (_preferred[id] != null) _preferred[id]!,
    };
    return titles.toList(growable: false);
  }

  void _scheduleWrite() {
    final path = _filePath;
    if (path == null) return;
    if (_dirty) return;
    _dirty = true;
    _writing = _writing.then((_) async {
      _dirty = false;
      try {
        final file = File(path);
        final parent = file.parent;
        if (!await parent.exists()) await parent.create(recursive: true);
        final payload = jsonEncode({
          'preferred': _preferred,
          'known': {
            for (final entry in _known.entries)
              entry.key: entry.value.toList(growable: false),
          },
        });
        final temp = File('$path.${DateTime.now().microsecondsSinceEpoch}.tmp');
        await temp.writeAsString(payload, flush: false);
        if (await file.exists()) await file.delete();
        await temp.rename(path);
      } catch (_) {
        // Never let title caching interfere with downloads or playback.
      }
    });
  }
}

/// Exposed for tests and callers that only need the same sanitized id form.
String normalizeAlbumTitleId(String value) => AlbumTitleStore._id(value);

/// Exposed for tests that verify title preference decisions.
bool preferAlbumTitle(String candidate, String? current) =>
    AlbumTitleStore._prefer(AlbumTitleStore._normalize(candidate), current);
