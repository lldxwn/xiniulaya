import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';

import '../api/xmly_client.dart';
import '../common/theme.dart';
import '../common/widgets/app_top_bar.dart';
import '../common/widgets/local_panel.dart';
import '../common/widgets/app_scrollbar.dart';
import '../models/xmly_models.dart';
import '../services/account_service.dart';
import '../services/app_log.dart';
import '../services/app_runtime.dart';
import '../services/download_service.dart';
import '../services/downloaded_file_scanner.dart';
import 'download_page.dart'
    show DownloadPage, requestDownloads, requestAlbumDownloads;

class AlbumBulkDownloadPage extends StatefulWidget {
  const AlbumBulkDownloadPage({
    required this.runtime,
    required this.album,
    this.accountIdentity,
    super.key,
  });

  final AppRuntime runtime;
  final Album album;
  final String? accountIdentity;

  @override
  State<AlbumBulkDownloadPage> createState() {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::AlbumBulkDownloadPage.createState",
    );
    return _AlbumBulkDownloadPageState();
  }
}

class _AlbumBulkDownloadPageState extends State<AlbumBulkDownloadPage> {
  static const _pageSize = 200;
  static const _groupSize = _pageSize;
  final _scroll = ScrollController(keepScrollOffset: false);
  static const _centerKey = ValueKey('bulk-download-center');
  final _pages = <int, AlbumPage>{};
  final _requests = <int, Future<AlbumPage>>{};
  final _groups = <int, List<Track>>{};
  final _expanded = <int>{};
  final _groupHeaders = <(bool, int), GlobalKey>{};
  final _loadingGroups = <int>{};
  final _groupErrors = <int, String>{};
  bool _adjustingScroll = false;
  final _selected = <String, Track>{};
  final _selectedGroups = <int>{};
  final _excludedPositions = <int>{};
  Map<String, DownloadTask> _tasks = {};
  Set<String> _downloaded = {};
  Set<String> _busy = {};
  Map<String, String> _completedPaths = {};
  Map<String, int> _fileSizes = {};
  int _fileScan = 0;
  Set<String> _diskNames = {};
  final Set<String> _diskMatched = {};
  final Map<String, Track> _diskTracks = {};
  String? _diskRoot;
  int _diskScan = 0;
  XmlyClient? _client;
  String _identity = 'anonymous', _clientKey = '';
  int _page = 1, _total = 0, _epoch = 0, _viewRequest = 0;
  int _firstPage = 1, _lastPage = 1;
  bool _loadingBefore = false, _loadingAfter = false;
  final _failedEdges = <int>{};
  bool? _retryBefore;
  bool _loading = false, _submitting = false, _pickerOpen = false;
  bool _initialPagePending = true;
  String? _error;
  final ValueNotifier<int> _revision = ValueNotifier<int>(0);
  bool _wasBlocked = false;
  bool _disposed = false;

  void _bumpRevision() {
    if (_disposed || !mounted) return;
    _revision.value++;
  }

  bool get _blocked {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._blocked.get",
    );
    return _submitting ||
        _loading ||
        _client == null ||
        widget.runtime.accounts.admissionPaused ||
        widget.runtime.closing ||
        widget.runtime.restoringBackup ||
        widget.runtime.restoreNeedsReload;
  }

  XmlyClient _resolveClient() {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._resolveClient",
    );
    final identity = widget.accountIdentity;
    if (identity == null) return widget.runtime.client;
    return identity == 'anonymous'
        ? widget.runtime.anonymous
        : widget.runtime.accounts.clientFor(identity);
  }

  @override
  void initState() {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState.initState",
    );
    super.initState();
    widget.runtime.addListener(_runtimeChanged);
    _bind();
    _wasBlocked = _blocked;
  }

  @override
  void didUpdateWidget(covariant AlbumBulkDownloadPage oldWidget) {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState.didUpdateWidget",
    );
    super.didUpdateWidget(oldWidget);
    if (oldWidget.runtime != widget.runtime ||
        oldWidget.album.id != widget.album.id ||
        oldWidget.accountIdentity != widget.accountIdentity) {
      oldWidget.runtime.removeListener(_runtimeChanged);
      widget.runtime.addListener(_runtimeChanged);
      _bind();
    }
  }

  @override
  void dispose() {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState.dispose",
    );
    widget.runtime.removeListener(_runtimeChanged);
    widget.runtime.downloadVerifier.unregisterScope(this);
    _disposed = true;
    _revision.dispose();
    _epoch++;
    _scroll.dispose();
    super.dispose();
  }

  void _bind({bool accountChanged = false}) {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._bind",
    );
    _epoch++;
    _viewRequest++;
    _pages.clear();
    _completedPaths = {};
    _fileSizes = {};
    _fileScan++;
    _diskScan++;
    _diskNames = {};
    _diskMatched.clear();
    _diskTracks.clear();
    _diskRoot = null;
    _requests.clear();
    _groups.clear();
    _selected.clear();
    _selectedGroups.clear();
    _excludedPositions.clear();
    _loadingGroups.clear();
    _groupErrors.clear();
    _expanded.clear();
    _groupHeaders.clear();
    _pickerOpen = false;
    _loading = false;
    _initialPagePending = true;
    _page = 1;
    _firstPage = _lastPage = 1;
    _loadingBefore = _loadingAfter = false;
    _failedEdges.clear();
    _retryBefore = null;
    _total = widget.album.total;
    _error = accountChanged ? '账号已变更，请重新选择下载声音' : null;
    try {
      _client = _resolveClient();
      _identity = _client!.identity;
      _clientKey = _client!.cacheIdentity;
      _refreshTasks();
      unawaited(_scanDisk());
      unawaited(
        widget.runtime.downloadVerifier.verifyScope(this, _completedTrackIds()),
      );
    } catch (error, stack) {
      _client = null;
      _tasks = {};
      _downloaded = {};
      _busy = {};
      _diskMatched.clear();
      _diskTracks.clear();
      _error = _message(error);
      _record(error, stack);
    }
  }

  void _refreshTasks() {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._refreshTasks",
    );
    final next = <String, DownloadTask>{};
    for (final task in widget.runtime.downloads.tasks) {
      if (task.track.albumId != widget.album.id ||
          task.state == DownloadState.cancelled) {
        continue;
      }
      final existing = next[task.track.id];
      if (existing == null || _taskRank(task) > _taskRank(existing)) {
        next[task.track.id] = task;
      }
    }
    _tasks = next;
    _downloaded = {
      for (final task in next.values)
        if (_isCompletedTask(task)) task.track.id,
      ..._diskMatched,
    };
    _busy = {
      for (final task in next.values)
        if (!_isCompletedTask(task)) task.track.id,
    };
    _selected.removeWhere(
      (id, _) => _downloaded.contains(id) || _busy.contains(id),
    );
    final paths = {
      for (final task in _tasks.values)
        if (_isCompletedTask(task)) task.track.id: task.finalPath!,
    };
    if (!mapEquals(paths, _completedPaths)) {
      _completedPaths = paths;
      unawaited(_readFileSizes(paths));
    }
    widget.runtime.downloadVerifier.registerScope(this, _completedTrackIds());
  }

  static bool _isCompletedTask(DownloadTask task) {
    return task.state == DownloadState.completed &&
        !task.outputMissing &&
        !task.outputDeleted &&
        task.finalPath != null;
  }

  static int _taskRank(DownloadTask task) {
    if (_isCompletedTask(task)) return 3;
    if (task.active) return 2;
    if (task.state == DownloadState.paused) return 1;
    return 0;
  }

  bool _isSelectable(Track track) {
    return !_downloaded.contains(track.id) && !_busy.contains(track.id);
  }

  Set<String> _completedTrackIds() {
    return {
      for (final task in _tasks.values)
        if (_isCompletedTask(task)) task.track.id,
    };
  }

  Set<int> _unavailablePositions(int start) {
    final end = start + _groupCount(start);
    return {
      for (final task in _tasks.values)
        if (_position(task.track) >= start && _position(task.track) < end)
          _position(task.track),
      for (final track in _diskTracks.values)
        if (_position(track) >= start && _position(track) < end)
          _position(track),
    };
  }

  Future<void> _scanDisk() async {
    final epoch = _epoch, scan = ++_diskScan;
    var root = '';
    var names = <String>{};
    try {
      root = await widget.runtime.downloadRoot(requestAccess: false);
      final rawSettings = widget.runtime.storage.state['settings'];
      final settings = rawSettings is Map
          ? Map<String, dynamic>.from(rawSettings)
          : <String, dynamic>{};
      names = await DownloadedFileScanner.albumFileNames(
        root: root,
        albumId: widget.album.id,
        titles: DownloadedFileScanner.albumTitles(
          albumId: widget.album.id,
          albumTitle: widget.album.title,
        ),
        settings: settings,
      );
    } catch (_) {
      names = <String>{};
      root = '';
    }
    if (!mounted || epoch != _epoch || scan != _diskScan) return;
    if (root.isEmpty) return;
    _diskRoot = root;
    _diskNames = names;
    if (names.isNotEmpty) _applyDiskMatchesToLoaded();
  }

  void _applyDiskMatchesToLoaded() {
    final tracks = <String, Track>{};
    for (final page in _pages.values) {
      for (final track in page.tracks) tracks[track.id] = track;
    }
    for (final group in _groups.values) {
      for (final track in group) tracks[track.id] = track;
    }
    _applyDiskMatches(tracks.values);
  }

  void _applyDiskMatches(Iterable<Track> tracks) {
    final root = _diskRoot;
    if (_diskNames.isEmpty || root == null) return;
    final rawSettings = widget.runtime.storage.state['settings'];
    final settings = rawSettings is Map
        ? Map<String, dynamic>.from(rawSettings)
        : <String, dynamic>{};
    final titles = DownloadedFileScanner.albumTitles(
      albumId: widget.album.id,
      albumTitle: widget.album.title,
    );
    var changed = false;
    for (final track in tracks) {
      if (_diskMatched.contains(track.id) || _busy.contains(track.id)) continue;
      if (DownloadedFileScanner.matches(
        track,
        _diskNames,
        root: root,
        titles: titles,
        settings: settings,
        totalTracks: _total > 0 ? _total : null,
      )) {
        _diskMatched.add(track.id);
        _diskTracks[track.id] = track;
        _selected.remove(track.id);
        changed = true;
      }
    }
    if (!changed) return;
    _downloaded = {..._downloaded, ..._diskMatched};
    _selected.removeWhere(
      (id, _) => _downloaded.contains(id) || _busy.contains(id),
    );
    _bumpRevision();
  }

  int _selectableCountInGroup(int start) {
    final tracks = _groups[start];
    if (tracks != null) return tracks.where(_isSelectable).length;
    final unavailable = _unavailablePositions(start);
    return math.max(0, _groupCount(start) - unavailable.length);
  }

  Future<void> _readFileSizes(Map<String, String> paths) async {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._readFileSizes",
    );
    final scan = ++_fileScan, epoch = _epoch;
    final sizes = <String, int>{};
    for (final entry in paths.entries) {
      if (!mounted || epoch != _epoch || scan != _fileScan) return;
      try {
        final stat = await File(entry.value).stat();
        if (stat.type == FileSystemEntityType.file)
          sizes[entry.key] = stat.size;
      } on FileSystemException {
        // Unknown or missing local files have no size label, not a fake 0B.
      }
    }
    if (mounted && epoch == _epoch && scan == _fileScan) {
      _fileSizes = sizes;
      _bumpRevision();
    }
  }

  void _runtimeChanged() {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._runtimeChanged",
    );
    if (!mounted) return;
    try {
      final client = _resolveClient();
      if (!identical(client, _client) || client.cacheIdentity != _clientKey) {
        setState(() {
          AppLog.instance.trace(
            "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._runtimeChanged.closure#1",
          );
          return _bind(accountChanged: true);
        });
      } else {
        final blocked = _blocked;
        final blockedChanged = blocked != _wasBlocked;
        _wasBlocked = blocked;
        _refreshTasks();
        _bumpRevision();
        if (blockedChanged) setState(() {});
      }
    } catch (error, stack) {
      if (_client != null) {
        setState(() {
          AppLog.instance.trace(
            "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._runtimeChanged.closure#2",
          );
          return _bind(accountChanged: true);
        });
      } else if (_error == null) {
        _record(error, stack);
        setState(() {
          AppLog.instance.trace(
            "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._runtimeChanged.closure#3",
          );
          _error = _message(error);
        });
      }
    }
  }

  int _position(Track track) {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._position",
    );
    return track.officialPosition ?? 0;
  }

  Future<AlbumPage> _readPage(XmlyClient client, int page) async {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._readPage",
    );
    final result = await client.album(
      widget.album.id,
      page: page,
      pageSize: _pageSize,
      ascending: true,
    );
    final first = (page - 1) * _pageSize + 1;
    final last = math.min(page * _pageSize, result.total);
    final positions = <int>{};
    final ids = <String>{};
    var previous = first - 1;
    if (result.album.id != widget.album.id ||
        result.page != page ||
        result.pageSize != _pageSize ||
        result.total < 0 ||
        result.tracks.length > math.max(0, last - first + 1)) {
      throw const XmlyException('incomplete_catalogue', '专辑分页不完整，请重试');
    }
    for (final track in result.tracks) {
      final position = _position(track);
      if (track.albumId != widget.album.id ||
          track.orderNo != position ||
          position <= previous ||
          position < first ||
          position > last ||
          !positions.add(position) ||
          !ids.add(track.id)) {
        throw const XmlyException('catalogue_changed', '声音序号不完整，请重试');
      }
      previous = position;
    }
    assert(positions.length == result.tracks.length);
    return result;
  }

  Future<AlbumPage> _fetchPage(int page) async {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._fetchPage",
    );
    final cached = _pages[page];
    if (cached != null) return cached;
    final client = _client;
    if (client == null) {
      throw const XmlyException('account_changed', '账号已变更，请重试');
    }
    final epoch = _epoch;
    final pending = _requests.putIfAbsent(page, () {
      AppLog.instance.trace(
        "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._fetchPage.closure#1",
      );
      return _readPage(client, page);
    });
    try {
      final result = await pending;
      if (!mounted || epoch != _epoch) {
        throw const XmlyException('account_changed', '账号已变更，请重试');
      }
      if (!_pages.containsKey(page)) {
        final ids = result.tracks.map((track) {
          AppLog.instance.trace(
            "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._fetchPage.closure#2",
          );
          return track.id;
        }).toSet();
        if (_pages.values.any((loaded) {
          AppLog.instance.trace(
            "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._fetchPage.closure#3",
          );
          return loaded.total != result.total ||
              loaded.tracks.any((track) {
                AppLog.instance.trace(
                  "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._fetchPage.closure#3.closure#1",
                );
                return ids.contains(track.id);
              });
        })) {
          throw const XmlyException('catalogue_changed', '专辑声音已变更，请重新选择');
        }
        _pages[page] = result;
        final tracks = result.tracks.toList()
          ..sort((a, b) {
            AppLog.instance.trace(
              "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._fetchPage.closure#4",
            );
            return _position(a).compareTo(_position(b));
          });
        _groups[(page - 1) * _groupSize + 1] = tracks;
        for (final track in tracks) {
          if (_selected.containsKey(track.id)) _selected[track.id] = track;
        }
        _total = result.total;
        _applyDiskMatches(tracks);
      }
      _total = result.total;
      return result;
    } finally {
      if (epoch == _epoch && identical(_requests[page], pending)) {
        _requests.remove(page);
      }
    }
  }

  Future<void> _loadPage(int page, {bool keepError = false}) async {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._loadPage",
    );
    if (_client == null) return;
    final epoch = _epoch, request = ++_viewRequest;
    setState(() {
      AppLog.instance.trace(
        "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._loadPage.closure#1",
      );
      _page = _firstPage = _lastPage = page;
      _pickerOpen = false;
      _loading = true;
      _loadingBefore = _loadingAfter = false;
      _failedEdges.clear();
      _retryBefore = null;
      if (!keepError) _error = null;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    try {
      await _fetchPage(page);
      if (!mounted || epoch != _epoch || request != _viewRequest) return;
      setState(() {
        AppLog.instance.trace(
          "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._loadPage.closure#2",
        );
        _loading = false;
      });
    } catch (error, stack) {
      if (!mounted || epoch != _epoch || request != _viewRequest) return;
      _record(error, stack);
      setState(() {
        AppLog.instance.trace(
          "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._loadPage.closure#3",
        );
        _loading = false;
        _error = _message(error);
      });
    }
  }

  Future<void> _loadAdjacent(bool before, {bool retry = false}) async {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._loadAdjacent",
    );
    if (_blocked || (before ? _loadingBefore : _loadingAfter)) return;
    final page = before ? _firstPage - 1 : _lastPage + 1;
    if (page < 1 ||
        (page - 1) * _pageSize >= _total ||
        (!retry && _failedEdges.contains(page)))
      return;
    final epoch = _epoch, view = _viewRequest;
    setState(() {
      AppLog.instance.trace(
        "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._loadAdjacent.closure#1",
      );
      if (before) {
        _loadingBefore = true;
      } else {
        _loadingAfter = true;
      }
      _failedEdges.remove(page);
      if (retry) {
        _error = null;
        _retryBefore = null;
      }
    });
    try {
      await _fetchPage(page);
      if (!mounted || epoch != _epoch || view != _viewRequest) return;
      setState(() {
        AppLog.instance.trace(
          "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._loadAdjacent.closure#2",
        );
        if (before) {
          _firstPage = page;
        } else {
          _lastPage = page;
        }
      });
    } catch (error, stack) {
      if (!mounted || epoch != _epoch || view != _viewRequest) return;
      _record(error, stack);
      setState(() {
        AppLog.instance.trace(
          "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._loadAdjacent.closure#3",
        );
        _failedEdges.add(page);
        _retryBefore = before;
        _error = _message(error);
      });
    } finally {
      if (mounted && epoch == _epoch && view == _viewRequest) {
        setState(() {
          AppLog.instance.trace(
            "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._loadAdjacent.closure#4",
          );
          if (before) {
            _loadingBefore = false;
          } else {
            _loadingAfter = false;
          }
        });
      }
    }
  }

  bool _onScroll(ScrollNotification notification) {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._onScroll",
    );
    if (notification.depth != 0 || _blocked || _adjustingScroll) return false;
    final delta = switch (notification) {
      ScrollUpdateNotification() => notification.scrollDelta ?? 0,
      OverscrollNotification() => notification.overscroll,
      _ => 0.0,
    };
    if (delta < 0 && notification.metrics.extentBefore < 200) {
      unawaited(_loadAdjacent(true));
    } else if (delta > 0 && notification.metrics.extentAfter < 200) {
      unawaited(_loadAdjacent(false));
    }
    return false;
  }

  Widget _catalogueList({bool wide = false}) {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._catalogueList",
    );
    final beforeEntries = wide
        ? const <_BulkEntry>[]
        : _buildEntries(
            [for (var page = _firstPage; page < _page; page++) page],
            wide: false,
            reverse: true,
          );
    final afterEntries = _buildEntries(
      wide
          ? [for (var page = 1; (page - 1) * _pageSize < _total; page++) page]
          : [for (var page = _page; page <= _lastPage; page++) page],
      wide: wide,
    );
    return NotificationListener<ScrollNotification>(
      onNotification: wide ? null : _onScroll,
      child: AppScrollbar(
        controller: _scroll,
        child: CustomScrollView(
          key: ValueKey('$_epoch:$_viewRequest:$wide'),
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          center: wide ? null : _centerKey,
          slivers: [
            if (!wide)
              // Earlier pages grow upwards without shifting the anchor page.
              SliverList.builder(
                itemCount: beforeEntries.length,
                itemBuilder: (context, index) {
                  AppLog.instance.trace(
                    "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._catalogueList.closure#1",
                  );
                  return _buildEntry(beforeEntries[index]);
                },
              ),
            SliverList.builder(
              key: wide ? null : _centerKey,
              itemCount: afterEntries.length,
              itemBuilder: (context, index) {
                AppLog.instance.trace(
                  "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._catalogueList.closure#2",
                );
                return _buildEntry(afterEntries[index]);
              },
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 12)),
          ],
        ),
      ),
    );
  }

  List<_BulkEntry> _buildEntries(
    List<int> pages, {
    required bool wide,
    bool reverse = false,
  }) {
    final entries = <_BulkEntry>[];
    for (final page in pages) {
      final start = (page - 1) * _groupSize + 1;
      if (start < 1 || start > _total) continue;
      entries.addAll(_groupEntries(start, wide: wide));
    }
    if (reverse) return entries.reversed.toList(growable: false);
    return entries;
  }

  List<_BulkEntry> _groupEntries(int start, {required bool wide}) {
    if (!_expanded.contains(start)) {
      return [
        _BulkEntry(
          start: start,
          wide: wide,
          kind: _BulkEntryKind.header,
          isLast: true,
        ),
      ];
    }
    final error = _groupErrors[start];
    if (error != null) {
      return [
        _BulkEntry(start: start, wide: wide, kind: _BulkEntryKind.header),
        _BulkEntry(
          start: start,
          wide: wide,
          kind: _BulkEntryKind.error,
          message: error,
          isLast: true,
        ),
      ];
    }
    final tracks = _groups[start];
    if (tracks == null || _loadingGroups.contains(start)) {
      return [
        _BulkEntry(start: start, wide: wide, kind: _BulkEntryKind.header),
        _BulkEntry(
          start: start,
          wide: wide,
          kind: _BulkEntryKind.loading,
          isLast: true,
        ),
      ];
    }
    if (tracks.isEmpty) {
      return [
        _BulkEntry(
          start: start,
          wide: wide,
          kind: _BulkEntryKind.header,
          isLast: true,
        ),
      ];
    }
    return [
      _BulkEntry(start: start, wide: wide, kind: _BulkEntryKind.header),
      for (var index = 0; index < tracks.length; index++)
        _BulkEntry(
          start: start,
          wide: wide,
          kind: _BulkEntryKind.track,
          track: tracks[index],
          isLast: index == tracks.length - 1,
        ),
    ];
  }

  Widget _buildEntry(_BulkEntry entry) {
    switch (entry.kind) {
      case _BulkEntryKind.header:
        return _groupHeader(
          entry.start,
          wide: entry.wide,
          isLast: entry.isLast,
        );
      case _BulkEntryKind.loading:
      case _BulkEntryKind.error:
        return _groupStatus(entry);
      case _BulkEntryKind.track:
        return _trackRow(entry.track!, isLast: entry.isLast);
    }
  }

  int _groupCached(int start) {
    final tracks = _groups[start];
    if (tracks == null) return 0;
    var total = 0;
    for (final track in tracks) {
      total += _cachedBytes(track) ?? 0;
    }
    return total;
  }

  Widget _groupHeader(int start, {required bool wide, required bool isLast}) {
    final end = math.min(start + _groupSize - 1, _total);
    final expanded = _expanded.contains(start);
    final title = '第$start集 – 第$end集';
    final inlineCache =
        MediaQuery.sizeOf(context).width >= 400 &&
        MediaQuery.textScalerOf(context).scale(17) <= 22;
    final colors = Theme.of(context).colorScheme;
    final openBelow = expanded && !isLast;
    return Padding(
      padding: EdgeInsets.only(bottom: isLast ? 8 : 0),
      child: Material(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.vertical(
          top: const Radius.circular(16),
          bottom: Radius.circular(openBelow ? 0 : 16),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ConstrainedBox(
              key: _groupHeaders.putIfAbsent((wide, start), GlobalKey.new),
              constraints: const BoxConstraints(minHeight: 60),
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: _blocked
                          ? null
                          : () {
                              AppLog.instance.trace(
                                "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._group.closure#2",
                              );
                              return _toggleExpanded(start, wide: wide);
                            },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 14,
                        ),
                        child: Row(
                          children: [
                            Icon(
                              expanded
                                  ? Icons.expand_more
                                  : Icons.chevron_right,
                              size: 22,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: ListenableBuilder(
                                listenable: _revision,
                                builder: (context, _) {
                                  final cached = _groupCached(start);
                                  return Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        title,
                                        style: const TextStyle(fontSize: 17),
                                      ),
                                      if (cached > 0 && !inlineCache) ...[
                                        const SizedBox(height: 5),
                                        DefaultTextStyle.merge(
                                          style: TextStyle(
                                            color: colors.outline,
                                          ),
                                          child: _cacheLabel(cached),
                                        ),
                                      ],
                                    ],
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (inlineCache)
                    ListenableBuilder(
                      listenable: _revision,
                      builder: (context, _) {
                        final cached = _groupCached(start);
                        if (cached <= 0) return const SizedBox.shrink();
                        return ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 128),
                          child: DefaultTextStyle.merge(
                            style: TextStyle(color: colors.outline),
                            child: _cacheLabel(cached),
                          ),
                        );
                      },
                    ),
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ListenableBuilder(
                      listenable: _revision,
                      builder: (context, _) {
                        final count = _selectedInGroup(start);
                        final available = _selectableCountInGroup(start);
                        final selected = available > 0 && count == available;
                        return _selection(
                          label: available == 0
                              ? '$title 已全部下载'
                              : '${selected ? '取消选择' : '选择'}$title',
                          selected: selected,
                          partial: count > 0 && !selected,
                          onPressed: _blocked || available == 0
                              ? null
                              : () {
                                  AppLog.instance.trace(
                                    "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._group.closure#3",
                                  );
                                  return _toggleGroup(start);
                                },
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            if (openBelow)
              Divider(
                height: 1,
                indent: 46,
                color: Theme.of(context).dividerColor.withValues(alpha: .12),
              ),
          ],
        ),
      ),
    );
  }

  Widget _groupStatus(_BulkEntry entry) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(bottom: entry.isLast ? 8 : 0),
      child: Material(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.vertical(
          bottom: Radius.circular(entry.isLast ? 16 : 0),
        ),
        clipBehavior: entry.isLast ? Clip.antiAlias : Clip.none,
        child: entry.kind == _BulkEntryKind.loading
            ? const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CircularProgressIndicator()),
              )
            : Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    Expanded(child: Text(entry.message ?? '')),
                    TextButton(
                      onPressed: _blocked
                          ? null
                          : () {
                              AppLog.instance.trace(
                                "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._group.closure#4",
                              );
                              _loadGroup(entry.start);
                            },
                      child: const Text('重试'),
                    ),
                  ],
                ),
              ),
      ),
    );
  }

  int _groupStart(int position) {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._groupStart",
    );
    return (position - 1) ~/ _groupSize * _groupSize + 1;
  }

  int _groupCount(int start) {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._groupCount",
    );
    return _groups[start]?.length ??
        math.max(0, math.min(_groupSize, _total - start + 1));
  }

  bool _isSelected(Track track) {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._isSelected",
    );
    if (!_isSelectable(track)) return false;
    return _selectedGroups.contains(_groupStart(_position(track)))
        ? !_excludedPositions.contains(_position(track))
        : _selected.containsKey(track.id);
  }

  int _selectedInGroup(int start) {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._selectedInGroup",
    );
    if (!_selectedGroups.contains(start)) {
      return _selected.values.where((track) {
        AppLog.instance.trace(
          "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._selectedInGroup.closure#1",
        );
        return _groupStart(_position(track)) == start && _isSelectable(track);
      }).length;
    }
    final tracks = _groups[start];
    if (tracks != null) {
      return tracks.where((track) {
        AppLog.instance.trace(
          "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._selectedInGroup.closure#2",
        );
        return _isSelectable(track) &&
            !_excludedPositions.contains(_position(track));
      }).length;
    }
    final unavailable = _unavailablePositions(start);
    final excluded = _excludedPositions.where((position) {
      AppLog.instance.trace(
        "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._selectedInGroup.closure#3",
      );
      return position >= start &&
          position < start + _groupCount(start) &&
          !unavailable.contains(position);
    }).length;
    return math.max(0, _groupCount(start) - unavailable.length - excluded);
  }

  int get _selectedCount {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._selectedCount.get",
    );
    return _selectedGroups.fold<int>(0, (sum, start) {
          AppLog.instance.trace(
            "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._selectedCount.get.closure#1",
          );
          return sum + _selectedInGroup(start);
        }) +
        _selected.values.where((track) {
          AppLog.instance.trace(
            "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._selectedCount.get.closure#2",
          );
          return !_selectedGroups.contains(_groupStart(_position(track)));
        }).length;
  }

  void _toggleTrack(Track track) {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._toggleTrack",
    );
    if (_blocked || !_isSelectable(track)) return;
    final position = _position(track);
    if (_selectedGroups.contains(_groupStart(position))) {
      if (!_excludedPositions.add(position))
        _excludedPositions.remove(position);
    } else if (_selected.remove(track.id) == null) {
      _selected[track.id] = track;
    }
    _bumpRevision();
  }

  void _toggleGroup(int start) {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._toggleGroup",
    );
    final available = _selectableCountInGroup(start);
    if (_blocked || available == 0) return;
    final selected = _selectedInGroup(start) == available;
    _selected.removeWhere((_, track) {
      return _groupStart(_position(track)) == start;
    });
    _excludedPositions.removeWhere((position) {
      return _groupStart(position) == start;
    });
    if (selected) {
      _selectedGroups.remove(start);
    } else {
      _selectedGroups.add(start);
    }
    _bumpRevision();
  }

  Future<void> _loadGroup(int start) async {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._loadGroup",
    );
    final page = (start - 1) ~/ _pageSize + 1;
    if (_pages.containsKey(page) ||
        _loadingGroups.contains(start) ||
        _client == null)
      return;
    final epoch = _epoch;
    setState(() {
      AppLog.instance.trace(
        "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._loadGroup.closure#1",
      );
      _loadingGroups.add(start);
      _groupErrors.remove(start);
    });
    try {
      await _fetchPage(page);
    } catch (error, stack) {
      if (!mounted || epoch != _epoch) return;
      _record(error, stack);
      setState(() {
        AppLog.instance.trace(
          "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._loadGroup.closure#2",
        );
        _groupErrors[start] = _message(error);
      });
    } finally {
      if (mounted && epoch == _epoch) {
        setState(() {
          AppLog.instance.trace(
            "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._loadGroup.closure#3",
          );
          _loadingGroups.remove(start);
        });
      }
    }
  }

  void _toggleExpanded(int start, {bool wide = false}) {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._toggleExpanded",
    );
    final header = _groupHeaders[(wide, start)];
    final render = header?.currentContext?.findRenderObject();
    final top = render is RenderBox
        ? render.localToGlobal(Offset.zero).dy
        : null;
    final epoch = _epoch, view = _viewRequest;
    final viewport = _scroll.hasClients
        ? _scroll.position.viewportDimension
        : null;
    setState(() {
      AppLog.instance.trace(
        "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._toggleExpanded.closure#1",
      );
      if (!_expanded.add(start)) _expanded.remove(start);
    });
    if (_expanded.contains(start)) unawaited(_loadGroup(start));
    if (top == null) return;
    // Keep the tapped header anchored when either sliver direction changes size.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      AppLog.instance.trace(
        "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._toggleExpanded.closure#2",
      );
      if (!mounted ||
          epoch != _epoch ||
          view != _viewRequest ||
          !_scroll.hasClients ||
          _scroll.position.viewportDimension != viewport)
        return;
      final updated = header?.currentContext?.findRenderObject();
      if (updated is! RenderBox) return;
      final delta = updated.localToGlobal(Offset.zero).dy - top;
      if (delta.abs() < .5) return;
      _adjustingScroll = true;
      try {
        final position = _scroll.position;
        _scroll.jumpTo(
          (position.pixels + delta)
              .clamp(position.minScrollExtent, position.maxScrollExtent)
              .toDouble(),
        );
      } finally {
        _adjustingScroll = false;
      }
    });
  }

  Future<void> _chooseRange() async {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._chooseRange",
    );
    if (_blocked || _total == 0) return;
    if (_selectedGroups.isNotEmpty || _selected.isNotEmpty) return _download();
    final epoch = _epoch;
    final startCtl = TextEditingController(
      text: '${(_page - 1) * _pageSize + 1}',
    );
    final endCtl = TextEditingController(
      text: '${math.min(_page * _pageSize, _total)}',
    );
    final palette = AppPalette.of(context);
    final range = await showLocalPanel<({int start, int end})>(
      context: context,
      title: '下载范围',
      height: 404,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheet) {
          final first = int.tryParse(startCtl.text.trim());
          final last = int.tryParse(endCtl.text.trim());
          final valid =
              first != null &&
              last != null &&
              first >= 1 &&
              last <= _total &&
              last >= first;
          final count = valid ? last - first + 1 : 0;
          void apply(int start, int end) {
            setSheet(() {
              startCtl.text = '$start';
              endCtl.text = '$end';
            });
          }

          Widget box(TextEditingController controller, String label) {
            return Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 9.5,
                      height: 1.3,
                      color: palette.textFaint,
                    ),
                  ),
                  const SizedBox(height: 5),
                  SizedBox(
                    height: 42,
                    child: TextField(
                      controller: controller,
                      keyboardType: TextInputType.number,
                      onChanged: (_) => setSheet(() {}),
                      style: TextStyle(
                        fontSize: 13,
                        color: palette.textPrimary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                      decoration: InputDecoration(
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                        ),
                        filled: true,
                        fillColor: palette.sunken,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(
                            color: valid ? palette.hairline : palette.accent,
                          ),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(
                            color: valid ? palette.hairline : palette.accent,
                          ),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(
                            color: valid
                                ? palette.hairlineStrong
                                : palette.accent,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          }

          return Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(18, 2, 18, 8),
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        box(startCtl, '起始集'),
                        const Padding(
                          padding: EdgeInsets.fromLTRB(10, 0, 10, 13),
                          child: Text('—'),
                        ),
                        box(endCtl, '结束集'),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      valid
                          ? '将下载 第 $first 集 – 第 $last 集，共 $count 集'
                          : '请输入 1–$_total 之间的序号，结束集不小于起始集',
                      style: TextStyle(
                        fontSize: 10,
                        height: 1.5,
                        color: valid ? palette.textSecondary : palette.accent,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        _RangePreset(
                          label: '1–10',
                          onTap: () => apply(1, math.min(10, _total)),
                        ),
                        _RangePreset(
                          label: '11–20',
                          onTap: () =>
                              apply(math.min(11, _total), math.min(20, _total)),
                        ),
                        _RangePreset(
                          label: '21–$_total',
                          onTap: () => apply(math.min(21, _total), _total),
                        ),
                        _RangePreset(
                          label: '全部',
                          onTap: () => apply(1, _total),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                      decoration: BoxDecoration(
                        color: palette.sunken,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '已下载的集会自动跳过；本批会先预扣奖励听时，扣时结果不明时停止。',
                        style: TextStyle(
                          fontSize: 10.5,
                          height: 1.8,
                          color: palette.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 4, 18, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 42,
                          child: OutlinedButton(
                            onPressed: () => Navigator.pop(sheetContext),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: palette.textSecondary,
                              side: BorderSide(color: palette.hairlineStrong),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(11),
                              ),
                            ),
                            child: const Text('取消'),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: SizedBox(
                          height: 42,
                          child: FilledButton(
                            onPressed: valid
                                ? () => Navigator.pop(sheetContext, (
                                    start: first,
                                    end: last,
                                  ))
                                : null,
                            style: FilledButton.styleFrom(
                              backgroundColor: palette.accent,
                              foregroundColor: palette.onAccent,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(11),
                              ),
                            ),
                            child: const Text('下载此范围'),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
    startCtl.dispose();
    endCtl.dispose();
    if (range != null && mounted && epoch == _epoch) {
      await _download(range: range);
    }
  }

  Future<void> _download({
    bool wholeAlbum = false,
    ({int start, int end})? range,
  }) async {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._download",
    );
    if (_blocked ||
        (!wholeAlbum &&
            range == null &&
            _selectedGroups.isEmpty &&
            _selected.isEmpty))
      return;
    final identity = _identity, epoch = _epoch, total = _total;
    final groups = _selectedGroups.toSet();
    final exclusions = _excludedPositions.toSet();
    final individuals = Map<String, Track>.of(_selected);
    final tracks = <Track>[];
    setState(() {
      AppLog.instance.trace(
        "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._download.closure#1",
      );
      _submitting = true;
      _error = null;
    });
    try {
      if (wholeAlbum) {
        await requestAlbumDownloads(
          context,
          widget.runtime,
          widget.album.id,
          accountIdentity: identity,
        );
      } else {
        final pages = range != null
            ? <int>{
                for (
                  var page = (range.start - 1) ~/ _pageSize + 1;
                  page <= (range.end - 1) ~/ _pageSize + 1;
                  page++
                )
                  page,
              }
            : <int>{
                for (final start in groups) (start - 1) ~/ _pageSize + 1,
                for (final track in individuals.values)
                  (_position(track) - 1) ~/ _pageSize + 1,
              };
        final orderedPages = pages.toList()..sort();
        for (final page in orderedPages) {
          final result = await _fetchPage(page);
          if (!mounted || epoch != _epoch) return;
          if (result.total != total) {
            throw const XmlyException('catalogue_changed', '专辑声音已变更，请重新选择');
          }
          tracks.addAll(
            result.tracks.where((track) {
              AppLog.instance.trace(
                "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._download.closure#2",
              );
              if (!_isSelectable(track)) return false;
              final position = _position(track);
              if (range != null) {
                return position >= range.start && position <= range.end;
              }
              return groups.contains(_groupStart(position))
                  ? !exclusions.contains(position)
                  : individuals.containsKey(track.id) &&
                        _position(individuals[track.id]!) == position;
            }),
          );
        }
        final ids = tracks.map((track) {
          AppLog.instance.trace(
            "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._download.closure#3",
          );
          return track.id;
        }).toSet();
        if (tracks.isEmpty) {
          throw const XmlyException('empty_selection', '所选声音均已下载，没有可下载的内容');
        }
        if (ids.length != tracks.length ||
            tracks.map(_position).toSet().length != tracks.length ||
            (range == null &&
                individuals.values.where(_isSelectable).any((track) {
                  AppLog.instance.trace(
                    "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._download.closure#4",
                  );
                  return !ids.contains(track.id);
                }))) {
          throw const XmlyException('range_not_found', '部分声音序号不存在，请刷新后重试');
        }
        if (!mounted || epoch != _epoch) return;
        tracks.sort((a, b) {
          AppLog.instance.trace(
            "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._download.closure#5",
          );
          return _position(a).compareTo(_position(b));
        });
        // Keep entitlement, quota, confirmation and deduplication in the
        // existing admission flow; catalogue flags are not authority.
        await requestDownloads(
          context,
          widget.runtime,
          tracks,
          accountIdentity: identity,
        );
      }
      if (!mounted || epoch != _epoch) return;
      setState(() {
        AppLog.instance.trace(
          "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._download.closure#6",
        );
        if (wholeAlbum || range == null) {
          _selected.clear();
          _selectedGroups.clear();
          _excludedPositions.clear();
        } else {
          for (final track in tracks) {
            _selected.remove(track.id);
          }
        }
        _refreshTasks();
      });
    } catch (error, stack) {
      if (!mounted || epoch != _epoch) return;
      _record(error, stack);
      setState(() {
        AppLog.instance.trace(
          "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._download.closure#7",
        );
        _error = _message(error);
      });
    } finally {
      if (mounted)
        setState(() {
          AppLog.instance.trace(
            "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._download.closure#8",
          );
          _submitting = false;
        });
    }
  }

  void _openDownloads() {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._openDownloads",
    );
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) {
          AppLog.instance.trace(
            "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._openDownloads.closure#1",
          );
          return Scaffold(
            appBar: const AppTopBar(title: '我的下载'),
            body: SafeArea(child: DownloadPage(runtime: widget.runtime)),
          );
        },
      ),
    );
  }

  int? _cachedBytes(Track track) {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._cachedBytes",
    );
    final task = _tasks[track.id];
    if (task == null || task.outputMissing || task.outputDeleted) return null;
    if (task.state == DownloadState.completed) return _fileSizes[track.id];
    return task.state == DownloadState.downloading && task.receivedBytes > 0
        ? task.receivedBytes
        : null;
  }

  Widget _cacheLabel(int bytes) {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._cacheLabel",
    );
    final value = bytes < 1024
        ? '${bytes}B'
        : bytes < 1024 * 1024
        ? '${(bytes / 1024).toStringAsFixed(1)}KB'
        : bytes < 1024 * 1024 * 1024
        ? '${(bytes / (1024 * 1024)).toStringAsFixed(1)}MB'
        : '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)}GB';
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.folder_outlined, size: 14),
        const SizedBox(width: 3),
        Flexible(
          child: Text('已缓存 $value', style: const TextStyle(fontSize: 12)),
        ),
      ],
    );
  }

  Widget _selection({
    required String label,
    required bool selected,
    bool partial = false,
    required VoidCallback? onPressed,
  }) {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._selection",
    );
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      label: label,
      checked: selected,
      child: IconButton(
        tooltip: label,
        onPressed: onPressed,
        color: colors.primary,
        icon: Icon(
          selected
              ? Icons.check_circle
              : partial
              ? Icons.remove_circle
              : Icons.radio_button_unchecked,
          color: selected || partial
              ? colors.primary
              : colors.outline.withValues(alpha: .55),
          size: 22,
        ),
      ),
    );
  }

  Widget _trackRow(Track track, {required bool isLast}) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(bottom: isLast ? 8 : 0),
      child: Material(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.vertical(
          bottom: Radius.circular(isLast ? 16 : 0),
        ),
        clipBehavior: isLast ? Clip.antiAlias : Clip.none,
        child: ListenableBuilder(
          listenable: _revision,
          builder: (context, _) => _trackRowContent(track),
        ),
      ),
    );
  }

  Widget _trackRowContent(Track track) {
    final selected = _isSelected(track);
    final cached = _cachedBytes(track);
    final downloaded = _downloaded.contains(track.id);
    final busy = _busy.contains(track.id);
    final selectable = !downloaded && !busy;
    final hint = busy ? '已在下载列表中' : null;
    final palette = AppPalette.of(context);
    final colors = Theme.of(context).colorScheme;
    return InkWell(
      onTap: _blocked || !selectable
          ? null
          : () {
              AppLog.instance.trace(
                "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._trackRow.closure#1",
              );
              return _toggleTrack(track);
            },
      child: Padding(
        padding: const EdgeInsets.only(left: 20, right: 8, top: 6, bottom: 6),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Row(
            children: [
              SizedBox(
                width: 42,
                child: Text(
                  '${_position(track)}',
                  style: Theme.of(context).textTheme.labelMedium
                      ?.copyWith(color: colors.onSurfaceVariant),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      track.title.isEmpty ? '声音 ${track.number}' : track.title,
                      style: downloaded || busy
                          ? TextStyle(
                              color: palette.textPrimary.withValues(alpha: .55),
                            )
                          : null,
                    ),
                    if (cached != null || hint != null) ...[
                      const SizedBox(height: 5),
                      DefaultTextStyle.merge(
                        style: TextStyle(
                          color: colors.onSurfaceVariant,
                          fontSize: 12,
                        ),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            if (cached != null) _cacheLabel(cached),
                            if (hint != null) Text(hint),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (downloaded)
                Padding(
                  padding: const EdgeInsets.only(left: 4, right: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.check_circle_rounded,
                        size: 17,
                        color: palette.textFaint,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '已下载',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: palette.textFaint,
                        ),
                      ),
                    ],
                  ),
                )
              else if (busy)
                Padding(
                  padding: const EdgeInsets.only(left: 4, right: 12),
                  child: Text(
                    '下载中',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: palette.textFaint,
                    ),
                  ),
                )
              else
                _selection(
                  label: '${selected ? '取消选择' : '选择'}第${_position(track)}集',
                  selected: selected,
                  onPressed: _blocked
                      ? null
                      : () {
                          AppLog.instance.trace(
                            "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._trackRow.closure#2",
                          );
                          return _toggleTrack(track);
                        },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _rangeGrid() {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._rangeGrid",
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        AppLog.instance.trace(
          "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._rangeGrid.closure#1",
        );
        final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
        final columns = (constraints.maxWidth / (90 * scale)).floor().clamp(
          1,
          4,
        );
        return AppScrollbar(
          child: GridView.builder(
            primary: false,
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
              mainAxisExtent: math.max(36, 20 * scale + 16),
            ),
            itemCount: (_total + _pageSize - 1) ~/ _pageSize,
            itemBuilder: (context, index) {
              AppLog.instance.trace(
                "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._rangeGrid.closure#1.closure#1",
              );
              final page = index + 1;
              final active = page == _page;
              return TextButton(
                onPressed: _blocked
                    ? null
                    : () {
                        AppLog.instance.trace(
                          "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._rangeGrid.closure#1.closure#1.closure#1",
                        );
                        _loadPage(page);
                      },
                style: TextButton.styleFrom(
                  foregroundColor: active
                      ? Theme.of(context).colorScheme.primary
                      : Theme.of(context).colorScheme.onSurface,
                  backgroundColor: active
                      ? Theme.of(context).colorScheme.primary
                            .withValues(alpha: .10)
                      : Theme.of(context).colorScheme.surfaceContainerLow,
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  textStyle: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.normal,
                  ),
                ),
                child: Text(
                  '${index * _pageSize + 1}–${math.min(page * _pageSize, _total)}',
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _rangePicker(double availableHeight) {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._rangePicker",
    );
    return Align(
      alignment: Alignment.topCenter,
      child: Material(
        color: Theme.of(context).colorScheme.surface,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: availableHeight * .68),
          child: _rangeGrid(),
        ),
      ),
    );
  }

  Widget _footer({bool wide = false}) {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._footer",
    );
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: ListenableBuilder(
          listenable: _revision,
          builder: (context, _) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (wide)
                OutlinedButton(
                  onPressed: _blocked || _total == 0
                      ? null
                      : () {
                          AppLog.instance.trace(
                            "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._footer.closure#1",
                          );
                          _download(wholeAlbum: true);
                        },
                  child: const Text('下载整个专辑', textAlign: TextAlign.center),
                )
              else
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    TextButton(
                      onPressed: _openDownloads,
                      style: TextButton.styleFrom(
                        foregroundColor: Theme.of(context)
                            .colorScheme
                            .onSurface,
                      ),
                      child: const Text('我的下载'),
                    ),
                    TextButton(
                      onPressed: _blocked || _total == 0
                          ? null
                          : () {
                              AppLog.instance.trace(
                                "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._footer.closure#2",
                              );
                              _download(wholeAlbum: true);
                            },
                      child: const Text('下载整个专辑'),
                    ),
                  ],
                ),
              if (wide) const SizedBox(height: 10),
              FilledButton(
                onPressed: _blocked || _total == 0 ? null : _chooseRange,
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.primary,
                  foregroundColor: Theme.of(context).colorScheme.onPrimary,
                  disabledBackgroundColor: Theme.of(context).colorScheme.primary
                      .withValues(alpha: .30),
                  disabledForegroundColor: Theme.of(context)
                      .colorScheme
                      .onPrimary,
                  minimumSize: const Size(0, 48),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                  shape: const StadiumBorder(),
                ),
                child: _submitting
                    ? SizedBox.square(
                        dimension: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Theme.of(context).colorScheme.onPrimary,
                        ),
                      )
                    : Text(
                        _selectedCount == 0
                            ? '下载选定范围声音'
                            : '下载选定范围声音（$_selectedCount）',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 16),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _rangeButton() {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._rangeButton",
    );
    final first = (_firstPage - 1) * _pageSize + 1;
    final end = math.min(_lastPage * _pageSize, _total);
    return TextButton(
      onPressed: _blocked || _total == 0
          ? null
          : () {
              AppLog.instance.trace(
                "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._rangeButton.closure#1",
              );
              return setState(() {
                AppLog.instance.trace(
                  "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._rangeButton.closure#1.closure#1",
                );
                _pickerOpen = !_pickerOpen;
              });
            },
      style: TextButton.styleFrom(
        foregroundColor: Theme.of(context).colorScheme.outline,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(child: Text(_total == 0 ? '选集' : '选集（$first–$end）')),
          Icon(_pickerOpen ? Icons.arrow_drop_up : Icons.arrow_drop_down),
        ],
      ),
    );
  }

  Widget _errorBanner() {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._errorBanner",
    );
    if (_error == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
          TextButton(
            onPressed:
                _submitting ||
                    _loading ||
                    widget.runtime.accounts.admissionPaused
                ? null
                : () {
                    AppLog.instance.trace(
                      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._errorBanner.closure#1",
                    );
                    if (_client == null) {
                      setState(() {
                        AppLog.instance.trace(
                          "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._errorBanner.closure#1.closure#1",
                        );
                        return _bind();
                      });
                    } else if (_retryBefore != null) {
                      _loadAdjacent(_retryBefore!, retry: true);
                    } else {
                      _loadPage(_page);
                    }
                  },
            child: const Text('重试'),
          ),
        ],
      ),
    );
  }

  Widget _catalogueBody({bool wide = false}) {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._catalogueBody",
    );
    return Column(
      children: [
        SizedBox(
          height: 2,
          child: _loadingBefore || _loadingAfter
              ? const LinearProgressIndicator(minHeight: 2)
              : null,
        ),
        Expanded(
          child: wide && _total > 0
              ? _catalogueList(wide: true)
              : _loading
              ? const Center(child: CircularProgressIndicator())
              : !_pages.containsKey(_page)
              ? const Center(child: Text('尚未加载声音列表'))
              : _total == 0
              ? const Center(child: Text('此专辑暂无声音'))
              : _catalogueList(),
        ),
        if (!wide) _footer(),
      ],
    );
  }

  Widget _wideRail() {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._wideRail",
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        AppLog.instance.trace(
          "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._wideRail.closure#1",
        );
        return SingleChildScrollView(
          primary: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 18, 16, 4),
                      child: Text(
                        '共$_total集',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      child: ListenableBuilder(
                        listenable: _revision,
                        builder: (context, _) => Text(
                          '已选择 $_selectedCount 集',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _openDownloads,
                      icon: const Icon(Icons.download_outlined),
                      label: const Text('我的下载'),
                    ),
                    _errorBanner(),
                  ],
                ),
                _footer(wide: true),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState.build",
    );
    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      appBar: const AppTopBar(title: '批量下载'),
      body: LayoutBuilder(
        builder: (context, constraints) {
          AppLog.instance.trace(
            "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState.build.closure#1",
          );
          final wide =
              constraints.maxWidth >= 720 &&
              MediaQuery.orientationOf(context) == Orientation.landscape;
          if (!wide && _initialPagePending && _client != null) {
            _initialPagePending = false;
            if (!_pages.containsKey(_page)) {
              final epoch = _epoch;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                AppLog.instance.trace(
                  "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState.build.closure#1.closure#1",
                );
                if (mounted && epoch == _epoch) {
                  unawaited(_loadPage(_page, keepError: _error != null));
                }
              });
            }
          }
          return Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: wide ? 1280 : 960),
              child: wide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(child: _catalogueBody(wide: true)),
                        const VerticalDivider(width: 1),
                        SizedBox(width: 260, child: _wideRail()),
                      ],
                    )
                  : Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 4,
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '共$_total集',
                                  style: TextStyle(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .outline,
                                  ),
                                ),
                              ),
                              Flexible(child: _rangeButton()),
                            ],
                          ),
                        ),
                        Divider(
                          height: 1,
                          color: Theme.of(context).dividerColor
                              .withValues(alpha: .12),
                        ),
                        _errorBanner(),
                        Expanded(
                          child: LayoutBuilder(
                            builder: (context, constraints) {
                              AppLog.instance.trace(
                                "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState.build.closure#1.closure#2",
                              );
                              return Stack(
                                children: [
                                  _catalogueBody(),
                                  if (_pickerOpen) ...[
                                    Positioned.fill(
                                      child: ModalBarrier(
                                        color: Colors.black.withValues(
                                          alpha: .68,
                                        ),
                                        dismissible: true,
                                        onDismiss: () {
                                          AppLog.instance.trace(
                                            "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState.build.closure#1.closure#2.closure#1",
                                          );
                                          return setState(() {
                                            AppLog.instance.trace(
                                              "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState.build.closure#1.closure#2.closure#1.closure#1",
                                            );
                                            _pickerOpen = false;
                                          });
                                        },
                                        semanticsLabel: '关闭选集范围',
                                      ),
                                    ),
                                    _rangePicker(constraints.maxHeight),
                                  ],
                                ],
                              );
                            },
                          ),
                        ),
                      ],
                    ),
            ),
          );
        },
      ),
    );
  }

  String _message(Object error) {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._message",
    );
    return switch (error) {
      XmlyException() => error.message,
      AccountException() => error.message,
      _ => '请求未完成，请稍后重试',
    };
  }

  void _record(Object error, StackTrace stack) {
    AppLog.instance.trace(
      "lib/pages/album_bulk_download_page.dart::_AlbumBulkDownloadPageState._record",
    );
    if (AppLog.instance.errorWasRecorded(error)) return;
    AppLog.instance.write(
      error is XmlyException || error is AccountException
          ? AppLogLevel.warning
          : AppLogLevel.error,
      'album_bulk_download',
      'Bulk download action failed',
      error: error,
      stackTrace: stack,
    );
  }
}

enum _BulkEntryKind { header, loading, error, track }

class _BulkEntry {
  const _BulkEntry({
    required this.start,
    required this.wide,
    required this.kind,
    this.track,
    this.message,
    this.isLast = false,
  });

  final int start;
  final bool wide;
  final _BulkEntryKind kind;
  final Track? track;
  final String? message;
  final bool isLast;
}

class _RangePreset extends StatelessWidget {
  const _RangePreset({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Material(
      color: palette.sunken,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 11),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 10,
              height: 1.2,
              color: palette.textSecondary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }
}
