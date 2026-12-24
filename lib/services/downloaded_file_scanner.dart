import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/xmly_models.dart';
import 'album_title_store.dart';
import 'download_paths.dart';
import 'file_paths.dart';

/// Matches tracks against audio files that already exist in the album folder.
///
/// Download task records can be lost (for example after clearing app data)
/// while the public download folder keeps its files. This scanner only lists
/// the current album folder once and compares file names; it never reads audio
/// contents or walks unrelated albums.
class DownloadedFileScanner {
  static const _defaultPattern = '{index} - {title}';
  static const _legacyPattern = '{index} - {title} [{trackId}]';

  static String _normalize(String value) =>
      value.replaceAll(RegExp(r'\s+'), ' ').trim();

  static List<String> albumTitles({
    required String albumId,
    String? albumTitle,
    Iterable<String> extra = const [],
  }) {
    final titles = <String>{
      ...AlbumTitleStore.instance.knownTitles(albumId),
      if (albumTitle != null) _normalize(albumTitle),
      for (final title in extra) _normalize(title),
    }.where((title) => title.isNotEmpty).toList(growable: false);
    return titles;
  }

  static Map<String, dynamic> _settingsWithPattern(
    Map<String, dynamic> settings,
    String pattern,
  ) {
    final raw = settings['download'];
    final download = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{};
    download['filenamePattern'] = pattern;
    return {...settings, 'download': download};
  }

  static List<String> _folderNames(String albumId, Iterable<String> titles) {
    final names = <String>{};
    for (final title in titles) {
      try {
        names.add(DownloadPaths.safeComponent(title, maxLength: 120));
      } catch (_) {}
      if (albumId.isNotEmpty) {
        try {
          names.add(
            DownloadPaths.safeComponent(title, id: albumId, maxLength: 120),
          );
        } catch (_) {}
      }
    }
    return names.toList(growable: false);
  }

  /// Lists file basenames (without extension) in the album's existing folders.
  /// Returns an empty set when the download folder is missing or unreadable.
  static Future<Set<String>> albumFileNames({
    required String root,
    required String albumId,
    required Iterable<String> titles,
    required Map<String, dynamic> settings,
  }) async {
    final names = <String>{};
    try {
      final base = absoluteFilePath(root);
      final directory = Directory(base);
      if (!await directory.exists()) return names;
      final download = settings['download'];
      final albumFolders = download is Map
          ? download['albumFolders'] != false
          : true;
      if (!albumFolders) {
        await _collectFiles(directory, names);
        return names;
      }
      final folders = _folderNames(albumId, titles).toSet();
      await for (final entity in directory.list(followLinks: false)) {
        if (entity is! Directory) continue;
        final name = p.basename(entity.path);
        final legacyIdMatch =
            albumId.isNotEmpty && name.endsWith(' [$albumId]');
        if (!folders.contains(name) && !legacyIdMatch) continue;
        await _collectFiles(entity, names);
      }
    } catch (_) {
      return names;
    }
    return names;
  }

  static Future<void> _collectFiles(
    Directory directory,
    Set<String> names,
  ) async {
    try {
      await for (final entity in directory.list(followLinks: false)) {
        if (entity is! File) continue;
        if (p.basename(entity.path).startsWith('.xmplus-media-')) continue;
        names.add(p.basenameWithoutExtension(entity.path));
      }
    } catch (_) {}
  }

  static Track _withAlbumTitle(Track track, String title) {
    return Track(
      id: track.number,
      title: track.title,
      artist: track.artist,
      album: title,
      albumId: track.albumId,
      duration: track.duration,
      orderNo: track.orderNo,
      episode: track.episode,
      isPaid: track.isPaid,
      isAuthorized: track.isAuthorized,
      coverUrl: track.coverUrl,
      albumCoverUrl: track.albumCoverUrl,
      intro: track.intro,
      raw: track.raw,
    );
  }

  static List<String> candidateNames(
    Track track, {
    required String root,
    required Iterable<String> titles,
    required Map<String, dynamic> settings,
    int? totalTracks,
  }) {
    final raw = settings['download'];
    final download = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{};
    final saved = download['filenamePattern'];
    final currentPattern = saved is String && saved.isNotEmpty
        ? saved
        : _defaultPattern;
    final patterns = <String>{currentPattern, _legacyPattern};
    final usableTitles = <String>{
      if (track.album.isNotEmpty) _normalize(track.album),
      for (final title in titles) _normalize(title),
    }.where((title) => title.isNotEmpty).toList(growable: false);
    if (usableTitles.isEmpty) usableTitles.add('未分类');
    final totals = <int?>{
      if (totalTracks != null && totalTracks > 0) totalTracks,
      null,
    };
    final names = <String>{};
    for (final pattern in patterns) {
      final options = _settingsWithPattern(settings, pattern);
      for (final title in usableTitles) {
        final variant = _withAlbumTitle(track, title);
        for (final total in totals) {
          try {
            final path = DownloadPaths().targetPath(
              root: root,
              track: variant,
              extension: 'm4a',
              settings: options,
              totalTracks: total,
            );
            names.add(p.basenameWithoutExtension(path));
          } catch (_) {}
        }
      }
    }
    return names.toList(growable: false);
  }

  static bool matches(
    Track track,
    Set<String> existingNames, {
    required String root,
    required Iterable<String> titles,
    required Map<String, dynamic> settings,
    int? totalTracks,
  }) {
    if (existingNames.isEmpty) return false;
    final candidates = candidateNames(
      track,
      root: root,
      titles: titles,
      settings: settings,
      totalTracks: totalTracks,
    );
    return candidates.any(existingNames.contains);
  }
}
