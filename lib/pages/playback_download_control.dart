import 'dart:async';

import 'package:flutter/material.dart';

import '../common/theme.dart';
import '../common/widgets/app_icon.dart';
import '../common/widgets/app_toast.dart';
import '../common/widgets/local_panel.dart';
import '../common/widgets/playback_action_button.dart';
import '../models/xmly_models.dart';
import '../services/app_log.dart';
import '../services/app_runtime.dart';
import '../services/download_service.dart';
import '../services/downloaded_file_scanner.dart';
import 'album_bulk_download_page.dart';

/// Player tool for downloading the current episode or opening batch download.
///
/// States: none -> download; queued/running -> "下载中" (disabled);
/// completed -> "已下载" with a check (disabled). Missing files fall back to
/// none once the verifier marks the task.
class PlaybackDownloadControl extends StatefulWidget {
  const PlaybackDownloadControl({
    required this.runtime,
    required this.track,
    this.size = 66,
    this.width,
    this.height,
    super.key,
  });

  final AppRuntime runtime;
  final Track? track;
  final double size;
  final double? width;
  final double? height;

  @override
  State<PlaybackDownloadControl> createState() =>
      _PlaybackDownloadControlState();
}

class _PlaybackDownloadControlState extends State<PlaybackDownloadControl> {
  bool _requesting = false;
  bool _openingBulk = false;
  bool _onDisk = false;
  int _diskCheck = 0;

  @override
  void initState() {
    super.initState();
    _verifyCurrent(force: false);
  }

  @override
  void didUpdateWidget(covariant PlaybackDownloadControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.runtime != widget.runtime ||
        oldWidget.track?.id != widget.track?.id) {
      if (oldWidget.track?.id != widget.track?.id) {
        _diskCheck++;
        _onDisk = false;
      }
      _verifyCurrent(force: oldWidget.track?.id != widget.track?.id);
    }
  }

  @override
  void dispose() {
    widget.runtime.downloadVerifier.unregisterScope(this);
    super.dispose();
  }

  void _verifyCurrent({required bool force}) {
    final track = widget.track;
    if (track == null) {
      widget.runtime.downloadVerifier.unregisterScope(this);
      return;
    }
    unawaited(
      widget.runtime.downloadVerifier.verifyScope(this, [
        track.id,
      ], force: force),
    );
    unawaited(_checkDisk(track));
  }

  Future<bool> _hasFileOnDisk(Track track) {
    return _hasFileOnDiskFor(widget.runtime, track);
  }

  Future<void> _checkDisk(Track track) async {
    final token = ++_diskCheck;
    final found = await _hasFileOnDisk(track);
    if (!mounted || token != _diskCheck || widget.track?.id != track.id) return;
    if (found != _onDisk) setState(() => _onDisk = found);
  }

  Future<void> _choose(Track track) async {
    if (_requesting || _openingBulk) return;
    final position = track.officialPosition ?? track.episode ?? track.orderNo;
    final episode = position == null || position <= 0
        ? (track.title.isEmpty ? '当前声音' : track.title)
        : '第 $position 集 · ${track.title.isEmpty ? '当前声音' : track.title}';
    await showLocalPanel<void>(
      context: context,
      title: '下载',
      width: 460,
      height: 234,
      builder: (sheetContext) {
        final palette = AppPalette.of(sheetContext);
        return Column(
          children: [
            Expanded(
              child: _DownloadChoice(
                icon: AppIcon('i-dl', size: 22, color: palette.textSecondary),
                title: '下载当前',
                subtitle: episode,
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  unawaited(_downloadCurrent(track));
                },
              ),
            ),
            Divider(height: 1, thickness: 1, color: palette.hairline),
            Expanded(
              child: _DownloadChoice(
                icon: AppIcon('i-list', size: 22, color: palette.textSecondary),
                title: '批量下载',
                subtitle: '选择集数或整部专辑',
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  unawaited(_openBulk(track));
                },
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _downloadCurrent(Track track) async {
    if (_requesting) return;
    setState(() => _requesting = true);
    try {
      if (await _hasFileOnDisk(track)) {
        if (mounted) {
          setState(() => _onDisk = true);
          AppToast.show(context, '该声音已下载');
        }
        return;
      }
      final runtime = widget.runtime;
      final identity = runtime.player.libraryIdentity;
      final settings = runtime.storage.state['settings'] as Map;
      final polling =
          identity != 'anonymous' &&
          ((settings['download'] as Map?)?['polling'] != false);
      final batch = await runtime.prepareDownloads(
        [track],
        accountIdentity: identity,
        polling: polling,
        previewBilling: false,
      );
      if (!mounted) return;
      if (batch.items.isEmpty) {
        AppToast.show(context, '该声音已下载或已在下载列表中');
        return;
      }
      await runtime.downloads.enqueue(batch, confirmed: true);
    } catch (error, stack) {
      AppLog.instance.write(
        AppLogLevel.warning,
        'download',
        'Starting single episode download failed',
        error: error,
        stackTrace: stack,
      );
      if (mounted) {
        AppToast.show(
          context,
          error is XmlyException ? error.message : '下载失败，请稍后重试',
        );
      }
    } finally {
      if (mounted) setState(() => _requesting = false);
    }
  }

  Future<void> _openBulk(Track track) async {
    if (_openingBulk) return;
    if (track.albumId.isEmpty) {
      AppToast.show(context, '该声音没有专辑信息，无法批量下载');
      return;
    }
    setState(() => _openingBulk = true);
    try {
      final runtime = widget.runtime;
      final identity = runtime.player.libraryIdentity;
      final client = identity == 'anonymous'
          ? runtime.anonymous
          : runtime.accounts.clientFor(identity);
      final page = await client.album(track.albumId, page: 1);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => AlbumBulkDownloadPage(
            runtime: runtime,
            album: page.album,
            accountIdentity: identity,
          ),
        ),
      );
    } catch (error, stack) {
      AppLog.instance.write(
        AppLogLevel.warning,
        'download',
        'Opening batch download failed',
        error: error,
        stackTrace: stack,
      );
      if (mounted) AppToast.show(context, '打开批量下载失败，请重试');
    } finally {
      if (mounted) setState(() => _openingBulk = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.runtime,
      builder: (context, _) {
        final palette = AppPalette.of(context);
        final track = widget.track;
        final status = track == null
            ? TrackDownloadStatus.none
            : widget.runtime.downloads.trackStatus(track.id);
        final busy =
            _requesting ||
            _openingBulk ||
            status == TrackDownloadStatus.downloading;
        final downloaded =
            status == TrackDownloadStatus.downloaded ||
            (status == TrackDownloadStatus.none && _onDisk);
        final enabled = track != null && !busy && !downloaded;
        final color = enabled ? palette.textSecondary : palette.textFaint;
        return PlaybackActionButton(
          width: widget.width,
          height: widget.height,
          tooltip: downloaded
              ? '已下载'
              : busy
              ? '正在下载'
              : '下载',
          icon: AppIcon('i-dl', size: 20, color: color),
          label: downloaded
              ? '已下载'
              : busy
              ? '下载中'
              : '下载',
          trailing: downloaded
              ? AppIcon('i-check', size: 10, color: palette.textFaint)
              : null,
          onPressed: enabled ? () => _choose(track) : null,
        );
      },
    );
  }
}

Future<bool> _hasFileOnDiskFor(AppRuntime runtime, Track track) async {
  try {
    final root = await runtime.downloadRoot(requestAccess: false);
    final raw = runtime.storage.state['settings'];
    final settings = raw is Map
        ? Map<String, dynamic>.from(raw)
        : <String, dynamic>{};
    final cachedTitle = track.albumId.isEmpty
        ? null
        : runtime.albumCache[track.albumId]?.album.title;
    final names = await DownloadedFileScanner.albumFileNames(
      root: root,
      albumId: track.albumId,
      titles: DownloadedFileScanner.albumTitles(
        albumId: track.albumId,
        albumTitle: track.album,
        extra: [if (cachedTitle != null) cachedTitle],
      ),
      settings: settings,
    );
    if (names.isEmpty) return false;
    final rawTotal = track.raw['totalCount'] ?? track.raw['total'];
    final totalTracks = rawTotal is int && rawTotal > 0 ? rawTotal : null;
    return DownloadedFileScanner.matches(
      track,
      names,
      root: root,
      titles: DownloadedFileScanner.albumTitles(
        albumId: track.albumId,
        albumTitle: track.album,
        extra: [if (cachedTitle != null) cachedTitle],
      ),
      settings: settings,
      totalTracks: totalTracks,
    );
  } catch (_) {
    return false;
  }
}

Future<void> downloadCurrentTrackFromPlayer(
  BuildContext context,
  AppRuntime runtime,
  Track track,
) async {
  try {
    if (await _hasFileOnDiskFor(runtime, track)) {
      if (context.mounted) AppToast.show(context, '该声音已下载');
      return;
    }
    final identity = runtime.player.libraryIdentity;
    final settings = runtime.storage.state['settings'] as Map;
    final polling =
        identity != 'anonymous' &&
        ((settings['download'] as Map?)?['polling'] != false);
    final batch = await runtime.prepareDownloads(
      [track],
      accountIdentity: identity,
      polling: polling,
      previewBilling: false,
    );
    if (!context.mounted) return;
    if (batch.items.isEmpty) {
      AppToast.show(context, '该声音已下载或已在下载列表中');
      return;
    }
    await runtime.downloads.enqueue(batch, confirmed: true);
  } catch (error, stack) {
    AppLog.instance.write(
      AppLogLevel.warning,
      'download',
      'Starting single episode download failed',
      error: error,
      stackTrace: stack,
    );
    if (context.mounted) {
      AppToast.show(
        context,
        error is XmlyException ? error.message : '下载失败，请稍后重试',
      );
    }
  }
}

Future<void> openBulkDownloadFromPlayer(
  BuildContext context,
  AppRuntime runtime,
  Track track,
) async {
  if (track.albumId.isEmpty) {
    AppToast.show(context, '该声音没有专辑信息，无法批量下载');
    return;
  }
  try {
    final identity = runtime.player.libraryIdentity;
    final client = identity == 'anonymous'
        ? runtime.anonymous
        : runtime.accounts.clientFor(identity);
    final page = await client.album(track.albumId, page: 1);
    if (!context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AlbumBulkDownloadPage(
          runtime: runtime,
          album: page.album,
          accountIdentity: identity,
        ),
      ),
    );
  } catch (error, stack) {
    AppLog.instance.write(
      AppLogLevel.warning,
      'download',
      'Opening batch download failed',
      error: error,
      stackTrace: stack,
    );
    if (context.mounted) AppToast.show(context, '打开批量下载失败，请重试');
  }
}

Future<void> showPlaybackDownloadOptions(
  BuildContext context,
  AppRuntime runtime,
  Track track,
) async {
  final position = track.officialPosition ?? track.episode ?? track.orderNo;
  final episode = position == null || position <= 0
      ? (track.title.isEmpty ? '当前声音' : track.title)
      : '第 $position 集 · ${track.title.isEmpty ? '当前声音' : track.title}';
  await showLocalPanel<void>(
    context: context,
    title: '下载',
    width: 460,
    height: 234,
    builder: (sheetContext) {
      final palette = AppPalette.of(sheetContext);
      return Column(
        children: [
          Expanded(
            child: _DownloadChoice(
              icon: AppIcon('i-dl', size: 22, color: palette.textSecondary),
              title: '下载当前',
              subtitle: episode,
              onTap: () {
                Navigator.of(sheetContext).pop();
                unawaited(
                  downloadCurrentTrackFromPlayer(context, runtime, track),
                );
              },
            ),
          ),
          Divider(height: 1, thickness: 1, color: palette.hairline),
          Expanded(
            child: _DownloadChoice(
              icon: AppIcon('i-list', size: 22, color: palette.textSecondary),
              title: '批量下载',
              subtitle: '选择集数或整部专辑',
              onTap: () {
                Navigator.of(sheetContext).pop();
                unawaited(openBulkDownloadFromPlayer(context, runtime, track));
              },
            ),
          ),
        ],
      );
    },
  );
}

class _DownloadChoice extends StatelessWidget {
  const _DownloadChoice({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final Widget icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Row(
          children: [
            SizedBox(width: 28, child: Center(child: icon)),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15.5,
                      height: 1.25,
                      fontWeight: FontWeight.w600,
                      color: palette.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.25,
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              size: 22,
              color: palette.textFaint,
            ),
          ],
        ),
      ),
    );
  }
}
