import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../common/theme.dart';
import '../common/widgets/adaptive_text.dart';
import '../common/widgets/app_icon.dart';
import '../common/widgets/app_scrollbar.dart';
import '../models/xmly_models.dart';
import '../services/app_log.dart';
import '../services/app_runtime.dart';
import '../services/download_service.dart';
import '../services/player_service.dart';
import 'playback_mode_control.dart';

void _recordQueueError(
  String operation,
  Object error,
  StackTrace stack, {
  bool recoverable = false,
}) {
  final log = AppLog.instance;
  if (log.errorWasRecorded(error)) return;
  final expected =
      error is XmlyException &&
      const {
        'client_closed',
        'request_cancelled',
        'cancelled',
        'download_stopped',
        'stopped',
        'closed',
        'login_required',
        'login_expired',
        'auth_required',
        'account_changed',
        'account_mismatch',
        'missing_account',
        'confirmation_required',
        'confirmation_changed',
        'insufficient_quota',
        'usage_uncertain',
        'rate_limited',
        'queue_full',
        'catalogue_limit',
        'queue_changed',
        'catalogue_changed',
      }.contains(error.code);
  log.write(
    recoverable || expected ? AppLogLevel.warning : AppLogLevel.error,
    'player_queue_panel',
    operation,
    error: error,
    stackTrace: stack,
    promptUser: !recoverable && !expected,
  );
}

/// 跨展开/收起保留阅读位置。
final _positions = Expando<_QueuePosition>();

class _QueuePosition {
  String? trackId;
  double fraction = 0;
}

String _clock(double seconds) {
  final total = seconds.isFinite && seconds > 0 ? seconds.toInt() : 0;
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final rest = (total % 60).toString().padLeft(2, '0');
  return hours > 0
      ? '$hours:${minutes.toString().padLeft(2, '0')}:$rest'
      : '$minutes:$rest';
}

class PlayerQueuePanel extends StatefulWidget {
  const PlayerQueuePanel({required this.runtime, super.key});
  final AppRuntime runtime;

  @override
  State<PlayerQueuePanel> createState() => _PlayerQueuePanelState();
}

class _PlayerQueuePanelState extends State<PlayerQueuePanel> {
  late final _position = _positions[widget.runtime.player] ??= _QueuePosition();
  ScrollController? _scroll;
  List<Track> _tracks = const [];
  double _rowExtent = 56;
  bool _busy = false;
  bool _confirmClear = false;
  String? _error;
  Object? _runtimeSignature;
  bool _loadingHead = false, _loadingTail = false;
  bool _headDone = false, _tailDone = false;
  String? _headError, _tailError;
  int? _queueScope;
  double? _lastScrollPixels;
  bool _nearTop = true;

  @override
  void initState() {
    super.initState();
    _runtimeSignature = _signature();
    widget.runtime.addListener(_runtimeChanged);
  }

  @override
  void didUpdateWidget(covariant PlayerQueuePanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.runtime != widget.runtime) {
      oldWidget.runtime.removeListener(_runtimeChanged);
      widget.runtime.addListener(_runtimeChanged);
      _runtimeSignature = _signature();
    }
  }

  Object _signature() {
    final player = widget.runtime.player;
    final tracks = player.queue;
    return Object.hashAll([
      player.cursor,
      player.queueSource,
      player.sourceAlbumId,
      player.queueSourceLabel,
      player.queueOrderLabel,
      tracks.length,
      for (final track in tracks)
        Object.hash(track.id, track.title, track.duration, track.albumCoverUrl),
    ]);
  }

  void _runtimeChanged() {
    final next = _signature();
    if (next == _runtimeSignature) return;
    _runtimeSignature = next;
    if (mounted) setState(() {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scaler = MediaQuery.textScalerOf(context);
    _rowExtent = math.max(
      56,
      scaler.scale(12.5) * 1.35 + scaler.scale(10) * 1.35 + 16,
    );
    if (_scroll != null) return;
    _tracks = widget.runtime.player.queue;
    final anchor = _tracks.indexWhere((track) => track.id == _position.trackId);
    final index = anchor >= 0 ? anchor : widget.runtime.player.cursor;
    final initialOffset =
        (math.max(0, index) + (anchor >= 0 ? _position.fraction : 0)) *
        _rowExtent;
    _nearTop = initialOffset <= _scrollEdge;
    _scroll = ScrollController(
      initialScrollOffset: initialOffset,
      keepScrollOffset: false,
    )..addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _remember();
    });
  }

  void _remember() {
    final scroll = _scroll;
    if (scroll == null || !scroll.hasClients || _tracks.isEmpty) return;
    final row = math.max(0, scroll.offset) / _rowExtent;
    final index = row.floor().clamp(0, _tracks.length - 1);
    _position
      ..trackId = _tracks[index].id
      ..fraction = (row - index).clamp(0, 1);
  }

  static const _scrollEdge = 160.0;

  void _onScroll() {
    _remember();
    final scroll = _scroll;
    if (scroll == null || !scroll.hasClients) return;
    final pixels = scroll.position.pixels;
    final nearTop = pixels <= _scrollEdge;
    if (nearTop != _nearTop) {
      _nearTop = nearTop;
      if (mounted) setState(() {});
    }
    final previous = _lastScrollPixels;
    _lastScrollPixels = pixels;
    if (previous != null && (pixels - previous).abs() < 0.5) return;
    _maybeLoadMore();
  }

  void _syncQueueScope(PlayerService player) {
    final tracks = player.queue;
    final scope = Object.hash(
      player.queueSource,
      player.sourceAlbumId,
      tracks.isEmpty ? '' : tracks.first.id,
      tracks.isEmpty ? '' : tracks.last.id,
      tracks.length,
    );
    if (_queueScope == scope) return;
    _queueScope = scope;
    _headDone = false;
    _tailDone = false;
    _headError = null;
    _tailError = null;
  }

  void _maybeLoadMore() {
    if (!mounted || _tracks.isEmpty) return;
    if (_loadingHead || _loadingTail) return;
    final scroll = _scroll;
    if (scroll == null || !scroll.hasClients) return;
    final player = widget.runtime.player;
    if (player.queueSource != 'album' || player.sourceAlbumId.isEmpty) return;
    const edge = _scrollEdge;
    final position = scroll.position;
    if (position.pixels <= edge &&
        player.queueHasEarlier &&
        !_headDone &&
        !_loadingHead &&
        _headError == null) {
      unawaited(_loadHead());
    } else if (position.pixels >= position.maxScrollExtent - edge &&
        player.queueHasLater &&
        !_tailDone &&
        !_loadingTail &&
        _tailError == null) {
      unawaited(_loadTail());
    }
  }

  Future<void> _loadHead() async {
    if (_loadingHead || _loadingTail) return;
    final player = widget.runtime.player;
    final beforeOffset = _scroll?.offset ?? 0;
    setState(() {
      _loadingHead = true;
      _headError = null;
    });
    try {
      final added = await player.loadMoreQueueHead();
      if (!mounted) return;
      if (added <= 0) {
        setState(() => _headDone = true);
        return;
      }
      setState(() {});
      // 前面插入新行后补偿滚动位置，保持当前阅读内容不跳动。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final scroll = _scroll;
        if (scroll == null || !scroll.hasClients) return;
        final target = (beforeOffset + added * _rowExtent).clamp(
          0.0,
          scroll.position.maxScrollExtent,
        );
        scroll.jumpTo(target);
        _remember();
      });
    } on DownloadStopped {
      // 播放请求已变化，忽略这次分页加载。
    } catch (error, stack) {
      _recordQueueError(
        'Load earlier queue failed',
        error,
        stack,
        recoverable: true,
      );
      if (mounted) {
        setState(() {
          _headError = error is XmlyException ? error.message : '加载失败，点击重试';
        });
      }
    } finally {
      if (mounted) setState(() => _loadingHead = false);
    }
  }

  Future<void> _loadTail() async {
    if (_loadingTail || _loadingHead) return;
    final player = widget.runtime.player;
    setState(() {
      _loadingTail = true;
      _tailError = null;
    });
    try {
      final added = await player.loadMoreQueueTail();
      if (!mounted) return;
      if (added <= 0) {
        setState(() => _tailDone = true);
        return;
      }
      setState(() {});
    } on DownloadStopped {
      // 播放请求已变化，忽略这次分页加载。
    } catch (error, stack) {
      _recordQueueError(
        'Load later queue failed',
        error,
        stack,
        recoverable: true,
      );
      if (mounted) {
        setState(() {
          _tailError = error is XmlyException ? error.message : '加载失败，点击重试';
        });
      }
    } finally {
      if (mounted) setState(() => _loadingTail = false);
    }
  }

  @override
  void dispose() {
    widget.runtime.removeListener(_runtimeChanged);
    _remember();
    _scroll?.dispose();
    super.dispose();
  }

  void _showCurrent() {
    final scroll = _scroll, index = widget.runtime.player.cursor;
    if (scroll == null || !scroll.hasClients || index < 0) return;
    final target =
        index * _rowExtent -
        (scroll.position.viewportDimension - _rowExtent) / 2;
    scroll.animateTo(
      target.clamp(0, scroll.position.maxScrollExtent),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  Future<void> _run(Future<void> Function() command) {
    return AppLog.instance.runWithErrorScope(() async {
      if (_busy) return;
      setState(() {
        _busy = true;
        _error = null;
      });
      try {
        await command();
      } catch (error, stack) {
        _recordQueueError('Queue command failed', error, stack);
        if (mounted) {
          setState(() {
            _error = error is XmlyException ? error.message : '队列操作失败，请重试';
          });
        }
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    });
  }

  Future<void> _clear() async {
    setState(() => _confirmClear = false);
    await _run(widget.runtime.player.clearQueue);
  }

  Future<void> _reverse() async {
    await _run(widget.runtime.player.reverseQueue);
    if (!mounted || _error != null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _showCurrent();
    });
  }

  double _remaining(PlayerService player) {
    if (_tracks.isEmpty) return 0;
    var seconds = 0.0;
    for (var i = math.max(0, player.cursor); i < _tracks.length; i++) {
      seconds += _tracks[i].duration;
    }
    return seconds;
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final player = widget.runtime.player;
          final palette = AppPalette.of(context);
          _tracks = player.queue;
          _syncQueueScope(player);
          final remaining = _remaining(player);
          final paged =
              player.queueSource == 'album' && player.sourceAlbumId.isNotEmpty;
          return Column(
            children: [
              _summary(player, palette, remaining),
              _toolbar(player, palette),
              if (paged) _headStatus(player, palette),
              if (_confirmClear) _clearConfirm(palette),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 6),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      _error!,
                      style: TextStyle(fontSize: 11.5, color: palette.accent),
                    ),
                  ),
                ),
              SizedBox(
                height: 2,
                child: _busy
                    ? LinearProgressIndicator(
                        minHeight: 2,
                        color: palette.accent,
                        backgroundColor: palette.hairline,
                      )
                    : null,
              ),
              Expanded(
                child: _tracks.isEmpty
                    ? _empty(palette)
                    : AppScrollbar(
                        controller: _scroll,
                        child: ReorderableListView.builder(
                          key: const ValueKey('playerQueueScroll'),
                          scrollController: _scroll,
                          padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
                          itemExtent: _rowExtent,
                          itemCount: _tracks.length,
                          buildDefaultDragHandles: false,
                          onReorderItem: (from, to) {
                            _run(() => player.moveQueueItem(from, to));
                          },
                          itemBuilder: (context, index) {
                            final track = _tracks[index];
                            return _row(
                              context,
                              player,
                              palette,
                              index,
                              track,
                              current: index == player.cursor,
                            );
                          },
                        ),
                      ),
              ),
              _footer(player, palette),
            ],
          );
        },
      ),
    );
  }

  Widget _headStatus(PlayerService player, AppPalette palette) {
    final hasEarlier = player.queueHasEarlier && !_headDone;
    final hasLater = player.queueHasLater && !_tailDone;
    String? text;
    VoidCallback? retry;
    var busy = false;
    if (_loadingHead) {
      text = '正在加载更早的节目…';
      busy = true;
    } else if (_headError != null) {
      text = '加载失败，点击重试';
      retry = _loadHead;
    } else if (!hasEarlier && _nearTop) {
      text = hasLater ? '已到列表开头' : '已加载全部列表';
    }
    return SizedBox(
      height: 24,
      child: text == null
          ? null
          : Center(
              child: GestureDetector(
                onTap: retry,
                behavior: HitTestBehavior.opaque,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (busy) ...[
                      SizedBox(
                        width: 10,
                        height: 10,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.5,
                          color: palette.textFaint,
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                    Text(
                      text,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 10,
                        height: 1.2,
                        color: palette.textFaint,
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  /// 设计稿 `.sheet-head`：共 N 集 · 剩余 X 分钟。
  Widget _summary(PlayerService player, AppPalette palette, double remaining) {
    final minutes = (remaining / 60).round();
    final parts = [
      '共 ${_tracks.length} 集',
      if (remaining > 0) '剩余 ${minutes <= 0 ? '不到 1' : minutes} 分钟',
      if (player.queueSource == 'album' && player.queueSourceLabel.isNotEmpty)
        player.queueSourceLabel,
    ];
    final tight = MediaQuery.sizeOf(context).height < 480;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, tight ? 0 : 2, 16, tight ? 2 : 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              parts.join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.3,
                fontWeight: FontWeight.w500,
                color: palette.textSecondary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          if (player.queueSource == 'updates')
            Text(
              player.queueOrderLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10,
                height: 1.3,
                color: palette.textFaint,
              ),
            ),
        ],
      ),
    );
  }

  /// 一行胶囊工具条：循环方式 / 回到当前 / 倒序 / 清空。
  Widget _toolbar(PlayerService player, AppPalette palette) {
    return SizedBox(
      height: 40,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: palette.hairline)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 10, 6),
          child: Row(
            children: [
              Flexible(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _ModePill(runtime: widget.runtime),
                      const SizedBox(width: 6),
                      _QueuePill(
                        label: '回到当前',
                        onTap: player.current == null ? null : _showCurrent,
                      ),
                      const SizedBox(width: 6),
                      _QueuePill(
                        key: const ValueKey('reversePlayerQueue'),
                        label: '倒序',
                        onTap:
                            _busy ||
                                (_tracks.length < 2 &&
                                    player.queueSource != 'album')
                            ? null
                            : _reverse,
                      ),
                      const SizedBox(width: 6),
                      _QueuePill(
                        label: '清空',
                        accent: true,
                        onTap: _busy || _tracks.isEmpty
                            ? null
                            : () => setState(() => _confirmClear = true),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _clearConfirm(AppPalette palette) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 2),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
        decoration: BoxDecoration(
          color: palette.accentSoft,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                '清空当前播放列表？',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.3,
                  color: palette.textPrimary,
                ),
              ),
            ),
            TextButton(
              onPressed: () => setState(() => _confirmClear = false),
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 30),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                foregroundColor: palette.textSecondary,
              ),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: _busy ? null : _clear,
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 30),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                foregroundColor: palette.accent,
                textStyle: const TextStyle(fontWeight: FontWeight.w600),
              ),
              child: const Text('清空'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _empty(AppPalette palette) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppIcon('i-list', size: 26, color: palette.textFaint),
          const SizedBox(height: 10),
          Text(
            '队列是空的',
            style: TextStyle(
              fontSize: 12.5,
              height: 1.4,
              fontWeight: FontWeight.w500,
              color: palette.textSecondary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '从专辑或声音的「下一首播放」加入',
            style: TextStyle(
              fontSize: 10,
              height: 1.4,
              color: palette.textFaint,
            ),
          ),
        ],
      ),
    );
  }

  /// 序号列按当前最大序号（队列长度）位数自适应，避免 4 位数换行。
  double _serialWidth(int ordinal) {
    final widest = math.max(_tracks.length, ordinal);
    final digits = widest <= 0 ? 1 : '$widest'.length;
    final width = digits * MediaQuery.textScalerOf(context).scale(6.2) + 2;
    return width < 22 ? 22 : width;
  }

  Widget _row(
    BuildContext context,
    PlayerService player,
    AppPalette palette,
    int index,
    Track track, {
    required bool current,
  }) {
    final duration = _clock(track.duration);
    return Material(
      key: ValueKey('queue:$index:${track.id}'),
      color: current ? palette.accentSoft : Colors.transparent,
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: _busy ? null : () => _run(() => player.playQueueItem(index)),
        child: SizedBox(
          height: _rowExtent,
          child: Row(
            children: [
              ReorderableDragStartListener(
                index: index,
                enabled: !_busy,
                child: Tooltip(
                  message: '拖动调整顺序',
                  child: SizedBox(
                    width: 26,
                    height: _rowExtent,
                    child: Icon(
                      Icons.drag_indicator_rounded,
                      size: 16,
                      color: palette.textFaint.withValues(alpha: .8),
                    ),
                  ),
                ),
              ),
              SizedBox(
                width: _serialWidth(index + 1),
                child: Text(
                  '${index + 1}',
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.visible,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 10.5,
                    height: 1.2,
                    fontWeight: FontWeight.w500,
                    color: current ? palette.accent : palette.textFaint,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AdaptiveText(
                      track.title.isEmpty ? track.id : track.title,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.35,
                        fontWeight: FontWeight.w500,
                        color: current ? palette.accent : palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Text(
                          current ? '播放中 · $duration' : duration,
                          style: TextStyle(
                            fontSize: 9.5,
                            height: 1.3,
                            color: current
                                ? palette.accent.withValues(alpha: .85)
                                : palette.textFaint,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        if (current) ...[
                          const SizedBox(width: 6),
                          _QueueWave(color: palette.accent),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Text(
                duration,
                style: TextStyle(
                  fontSize: 9.5,
                  height: 1.2,
                  color: palette.textFaint,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              const SizedBox(width: 2),
              SizedBox(
                width: 30,
                height: 30,
                child: PopupMenuButton<_QueueRowAction>(
                  tooltip: '更多操作',
                  padding: EdgeInsets.zero,
                  iconSize: 16,
                  icon: AppIcon('i-more', size: 16, color: palette.textFaint),
                  onSelected: (action) {
                    switch (action) {
                      case _QueueRowAction.next:
                        _run(() => player.playNext(track));
                      case _QueueRowAction.remove:
                        _run(() => player.removeQueueItem(index));
                    }
                  },
                  itemBuilder: (context) => const [
                    PopupMenuItem(
                      value: _QueueRowAction.next,
                      child: Text('下一集播放'),
                    ),
                    PopupMenuItem(
                      value: _QueueRowAction.remove,
                      child: Text('移出队列'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 设计稿队列底部：提示 + 检查专辑更新。
  Widget _footer(PlayerService player, AppPalette palette) {
    final canRefresh =
        player.queueSource == 'album' && player.sourceAlbumId.isNotEmpty;
    final tight = MediaQuery.sizeOf(context).height < 480;
    String? tailText;
    VoidCallback? tailRetry;
    if (canRefresh) {
      final hasLater = player.queueHasLater && !_tailDone;
      if (_loadingTail) {
        tailText = '正在加载更多…';
      } else if (_tailError != null) {
        tailText = '加载失败，点击重试';
        tailRetry = _loadTail;
      } else if (!hasLater) {
        tailText = '已加载全部列表';
      }
    }
    return Container(
      padding: EdgeInsets.fromLTRB(14, tight ? 4 : 8, 14, tight ? 4 : 12),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: palette.hairline)),
      ),
      child: Row(
        children: [
          Expanded(
            child: tailText == null
                ? Text(
                    '拖动手柄可调整顺序',
                    style: TextStyle(
                      fontSize: 9.5,
                      height: 1.4,
                      color: palette.textFaint,
                    ),
                  )
                : GestureDetector(
                    onTap: tailRetry,
                    behavior: HitTestBehavior.opaque,
                    child: Text(
                      tailText,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: 9.5,
                        height: 1.4,
                        color: _tailError != null
                            ? palette.accent
                            : palette.textSecondary,
                      ),
                    ),
                  ),
          ),
          if (canRefresh)
            _QueuePill(
              label: '检查专辑更新',
              onTap: _busy
                  ? null
                  : () => _run(
                      () => player.refreshAlbumTail(player.sourceAlbumId),
                    ),
            ),
        ],
      ),
    );
  }
}

enum _QueueRowAction { next, remove }

class _QueuePill extends StatelessWidget {
  const _QueuePill({
    required this.label,
    required this.onTap,
    this.accent = false,
    super.key,
  });

  final String label;
  final VoidCallback? onTap;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final color = onTap == null
        ? palette.textFaint.withValues(alpha: .6)
        : accent
        ? palette.accent
        : palette.textSecondary;
    return Material(
      color: palette.sunken,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 9),
          alignment: Alignment.center,
          child: Text(
            label,
            maxLines: 1,
            style: TextStyle(
              fontSize: 10,
              height: 1.2,
              fontWeight: FontWeight.w500,
              color: color,
            ),
          ),
        ),
      ),
    );
  }
}

/// 循环方式也收进同一行胶囊里：图标 + 当前方式 + 展开箭头。
class _ModePill extends StatelessWidget {
  const _ModePill({required this.runtime});
  final AppRuntime runtime;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return ListenableBuilder(
      listenable: runtime,
      builder: (context, _) {
        final mode = runtime.player.effectiveSettings.loopMode;
        return Material(
          color: palette.sunken,
          borderRadius: BorderRadius.circular(999),
          child: InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: () => showPlaybackModeSheet(context, runtime),
            child: Container(
              height: 26,
              padding: const EdgeInsets.fromLTRB(8, 0, 7, 0),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    playbackModeIcon(mode),
                    size: 14,
                    color: palette.textSecondary,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    playbackModeLabel(mode),
                    style: TextStyle(
                      fontSize: 10,
                      height: 1.2,
                      fontWeight: FontWeight.w500,
                      color: palette.textSecondary,
                    ),
                  ),
                  const SizedBox(width: 2),
                  AppIcon('i-down', size: 11, color: palette.textFaint),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 当前行的三根朱砂小竖条（与目录页 `.wave` 同一套）。
class _QueueWave extends StatelessWidget {
  const _QueueWave({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 8,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (final height in const [5.0, 8.0, 6.0]) ...[
            Container(
              width: 1.8,
              height: height,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(1),
              ),
            ),
            if (height != 6.0) const SizedBox(width: 1.6),
          ],
        ],
      ),
    );
  }
}
