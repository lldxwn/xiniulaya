import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../common/theme.dart';
import '../common/widgets/adaptive_text.dart';
import '../common/widgets/app_scrollbar.dart';
import '../models/xmly_models.dart';
import '../services/app_log.dart';
import '../services/app_runtime.dart';
import '../services/player_service.dart';
import 'playback_mode_control.dart';

void _recordQueueError(
  String operation,
  Object error,
  StackTrace stack, {
  bool recoverable = false,
}) {
  AppLog.instance.trace("lib/pages/player_queue_panel.dart::_recordQueueError");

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

// Shared by the mini and expanded player; released with the player service.
final _positions = Expando<_QueuePosition>();

class _QueuePosition {
  String? trackId;
  double fraction = 0;
}

class PlayerQueuePanel extends StatefulWidget {
  const PlayerQueuePanel({required this.runtime, super.key});
  final AppRuntime runtime;

  @override
  State<PlayerQueuePanel> createState() {
    AppLog.instance.trace(
      "lib/pages/player_queue_panel.dart::PlayerQueuePanel.createState",
    );
    return _PlayerQueuePanelState();
  }
}

class _PlayerQueuePanelState extends State<PlayerQueuePanel> {
  late final _position = _positions[widget.runtime.player] ??= _QueuePosition();
  ScrollController? _scroll;
  List<Track> _tracks = const [];
  double _rowExtent = 56;
  bool _busy = false;
  bool _confirmClear = false;
  String? _error;

  @override
  void didChangeDependencies() {
    AppLog.instance.trace(
      "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.didChangeDependencies",
    );

    super.didChangeDependencies();
    final scaler = MediaQuery.textScalerOf(context);
    _rowExtent = math.max(
      56,
      scaler.scale(15) * 1.5 + scaler.scale(12) * 1.5 + 8,
    );
    if (_scroll != null) return;
    _tracks = widget.runtime.player.queue;
    final anchor = _tracks.indexWhere((track) {
      AppLog.instance.trace(
        "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.didChangeDependencies.closure#1",
      );
      return track.id == _position.trackId;
    });
    final index = anchor >= 0 ? anchor : widget.runtime.player.cursor;
    _scroll = ScrollController(
      initialScrollOffset:
          (math.max(0, index) + (anchor >= 0 ? _position.fraction : 0)) *
          _rowExtent,
      keepScrollOffset: false,
    )..addListener(_remember);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      AppLog.instance.trace(
        "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.didChangeDependencies.closure#2",
      );

      if (mounted) _remember();
    });
  }

  void _remember() {
    AppLog.instance.trace(
      "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState._remember",
    );

    final scroll = _scroll;
    if (scroll == null || !scroll.hasClients || _tracks.isEmpty) return;
    final row = math.max(0, scroll.offset) / _rowExtent;
    final index = row.floor().clamp(0, _tracks.length - 1);
    _position
      ..trackId = _tracks[index].id
      ..fraction = (row - index).clamp(0, 1);
  }

  @override
  void dispose() {
    AppLog.instance.trace(
      "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.dispose",
    );

    _remember();
    _scroll?.dispose();
    super.dispose();
  }

  void _showCurrent() {
    AppLog.instance.trace(
      "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState._showCurrent",
    );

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
    AppLog.instance.trace(
      "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState._run",
    );
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState._run.closure#1",
      );

      if (_busy) return;
      setState(() {
        AppLog.instance.trace(
          "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState._run.closure#1.closure#1",
        );

        _busy = true;
        _error = null;
      });
      try {
        await command();
      } catch (error, stack) {
        _recordQueueError('Queue command failed', error, stack);
        if (mounted) {
          setState(() {
            AppLog.instance.trace(
              "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState._run.closure#1.closure#2",
            );

            _error = error is XmlyException ? error.message : '队列操作失败，请重试';
          });
        }
      } finally {
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState._run.closure#1.closure#3",
            );
            _busy = false;
          });
      }
    });
  }

  Future<void> _clear() async {
    AppLog.instance.trace(
      "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState._clear",
    );
    setState(() {
      AppLog.instance.trace(
        "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState._clear.closure#1",
      );
      _confirmClear = false;
    });
    await _run(widget.runtime.player.clearQueue);
  }

  Future<void> _reverse() async {
    AppLog.instance.trace(
      "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState._reverse",
    );

    await _run(widget.runtime.player.reverseQueue);
    if (!mounted || _error != null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      AppLog.instance.trace(
        "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState._reverse.closure#1",
      );

      if (mounted) _showCurrent();
    });
  }

  Widget _rowAction({
    required IconData icon,
    required String tooltip,
    required VoidCallback? onTap,
  }) {
    AppLog.instance.trace(
      "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState._rowAction",
    );
    final palette = AppPalette.of(context);
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        enabled: onTap != null,
        label: tooltip,
        child: InkResponse(
          radius: 18,
          onTap: onTap,
          child: SizedBox(
            width: 34,
            height: 34,
            child: Icon(
              icon,
              size: 18,
              color: onTap == null
                  ? palette.textFaint.withValues(alpha: .5)
                  : palette.textFaint,
            ),
          ),
        ),
      ),
    );
  }

  /// One quiet line of chrome: count on the left, three 36dp icon actions on
  /// the right, then the two album tools as text pills. The old version stacked
  /// a header row, a Wrap of TextButtons and a third row of controls.
  Widget _queueToolbar(PlayerService player, AppPalette palette) {
    AppLog.instance.trace(
      "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState._queueToolbar",
    );
    Widget iconAction({
      required IconData icon,
      required String tooltip,
      required VoidCallback? onTap,
      bool destructive = false,
    }) {
      AppLog.instance.trace(
        "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState._queueToolbar.iconAction",
      );
      return Tooltip(
        message: tooltip,
        child: Semantics(
          button: true,
          enabled: onTap != null,
          label: tooltip,
          child: InkResponse(
            radius: 20,
            onTap: onTap,
            child: SizedBox(
              width: 38,
              height: 38,
              child: Icon(
                icon,
                size: 19,
                color: onTap == null
                    ? palette.textFaint.withValues(alpha: .6)
                    : destructive
                    ? palette.accent
                    : palette.textSecondary,
              ),
            ),
          ),
        ),
      );
    }

    Widget toolPill({
      required IconData icon,
      required String label,
      required VoidCallback? onTap,
      Key? key,
    }) {
      AppLog.instance.trace(
        "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState._queueToolbar.toolPill",
      );
      return Material(
        key: key,
        color: palette.sunken,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 7, 11, 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 15,
                  color: onTap == null
                      ? palette.textFaint
                      : palette.textSecondary,
                ),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.2,
                    fontWeight: FontWeight.w500,
                    color: onTap == null
                        ? palette.textFaint
                        : palette.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 10, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${_tracks.length} 集 · ${player.queueSource == 'album' ? '专辑播放' : player.queueSourceLabel}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.3,
                        fontWeight: FontWeight.w500,
                        color: palette.textSecondary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (player.queueSource == 'updates')
                      Text(
                        player.queueOrderLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          height: 1.3,
                          color: palette.textFaint,
                        ),
                      ),
                  ],
                ),
              ),
              PlaybackModeButton(runtime: widget.runtime, size: 20),
              iconAction(
                icon: Icons.my_location_rounded,
                tooltip: '回到当前播放',
                onTap: player.current == null ? null : _showCurrent,
              ),
              iconAction(
                icon: Icons.delete_outline_rounded,
                tooltip: '清空播放列表',
                destructive: true,
                onTap: _busy || _tracks.isEmpty
                    ? null
                    : () {
                        AppLog.instance.trace(
                          "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState._queueToolbar.closure#1",
                        );
                        setState(() {
                          AppLog.instance.trace(
                            "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState._queueToolbar.closure#1.closure#1",
                          );
                          _confirmClear = true;
                        });
                      },
              ),
            ],
          ),
          if (_tracks.length > 1 || player.queueSource == 'album')
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  toolPill(
                    key: const ValueKey('reversePlayerQueue'),
                    icon: Icons.swap_vert_rounded,
                    label: '倒序',
                    onTap:
                        _busy ||
                            (_tracks.length < 2 &&
                                player.queueSource != 'album')
                        ? null
                        : _reverse,
                  ),
                  if (player.queueSource == 'album' &&
                      player.sourceAlbumId.isNotEmpty)
                    toolPill(
                      icon: Icons.refresh_rounded,
                      label: '检查专辑更新',
                      onTap: _busy
                          ? null
                          : () {
                              AppLog.instance.trace(
                                "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState._queueToolbar.closure#2",
                              );
                              _run(() {
                                AppLog.instance.trace(
                                  "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState._queueToolbar.closure#2.closure#1",
                                );
                                return player.refreshAlbumTail(
                                  player.sourceAlbumId,
                                );
                              });
                            },
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.build",
    );
    return SafeArea(
      top: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          AppLog.instance.trace(
            "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.build.closure#1",
          );
          return ListenableBuilder(
            listenable: widget.runtime,
            builder: (context, _) {
              AppLog.instance.trace(
                "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.build.closure#1.closure#1",
              );

              final player = widget.runtime.player;
              final palette = AppPalette.of(context);
              _tracks = player.queue;
              return Column(
                children: [
                  _queueToolbar(player, palette),
                  if (_confirmClear)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 2, 14, 8),
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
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
                                  fontSize: 13,
                                  height: 1.3,
                                  color: palette.textPrimary,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: () {
                                AppLog.instance.trace(
                                  "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.build.closure#1.closure#1.closure#1",
                                );
                                setState(() {
                                  AppLog.instance.trace(
                                    "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.build.closure#1.closure#1.closure#1.closure#1",
                                  );
                                  _confirmClear = false;
                                });
                              },
                              style: TextButton.styleFrom(
                                minimumSize: const Size(0, 32),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                foregroundColor: palette.textSecondary,
                              ),
                              child: const Text('取消'),
                            ),
                            TextButton(
                              onPressed: _busy ? null : _clear,
                              style: TextButton.styleFrom(
                                minimumSize: const Size(0, 32),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                ),
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                foregroundColor: palette.accent,
                                textStyle: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              child: const Text('清空'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 0, 18, 6),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          _error!,
                          style: TextStyle(
                            fontSize: 12,
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    ),
                  SizedBox(
                    height: 4,
                    child: _busy ? const LinearProgressIndicator() : null,
                  ),
                  Expanded(
                    child: _tracks.isEmpty
                        ? Center(
                            child: Text(
                              '队列为空',
                              style: AppType.emptyBody(AppPalette.of(context)),
                            ),
                          )
                        : AppScrollbar(
                            controller: _scroll,
                            child: ReorderableListView.builder(
                              key: const ValueKey('playerQueueScroll'),
                              scrollController: _scroll,
                              padding: EdgeInsets.zero,
                              itemExtent: _rowExtent,
                              itemCount: _tracks.length,
                              buildDefaultDragHandles: false,
                              onReorderItem: (from, to) {
                                AppLog.instance.trace(
                                  "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.build.closure#1.closure#1.closure#2",
                                );

                                _run(() {
                                  AppLog.instance.trace(
                                    "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.build.closure#1.closure#1.closure#2.closure#1",
                                  );
                                  return player.moveQueueItem(from, to);
                                });
                              },
                              itemBuilder: (context, index) {
                                AppLog.instance.trace(
                                  "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.build.closure#1.closure#1.closure#3",
                                );

                                final track = _tracks[index];
                                final current = index == player.cursor;
                                return Padding(
                                  key: ValueKey('queue:$index:${track.id}'),
                                  padding: const EdgeInsets.fromLTRB(
                                    8,
                                    1,
                                    8,
                                    1,
                                  ),
                                  child: Material(
                                    color: current
                                        ? palette.accentSoft
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(10),
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(10),
                                      onTap: _busy
                                          ? null
                                          : () {
                                              AppLog.instance.trace(
                                                "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.build.closure#1.closure#1.closure#3.closure#1",
                                              );
                                              _run(() {
                                                AppLog.instance.trace(
                                                  "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.build.closure#1.closure#1.closure#3.closure#1.closure#1",
                                                );
                                                return player.playQueueItem(
                                                  index,
                                                );
                                              });
                                            },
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
                                                  width: 28,
                                                  height: _rowExtent,
                                                  child: Icon(
                                                    Icons.drag_handle_rounded,
                                                    size: 17,
                                                    color: palette.textFaint,
                                                  ),
                                                ),
                                              ),
                                            ),
                                            SizedBox(
                                              width: 24,
                                              child: current
                                                  ? Icon(
                                                      Icons.graphic_eq_rounded,
                                                      size: 15,
                                                      color: palette.accent,
                                                    )
                                                  : Text(
                                                      '${index + 1}',
                                                      textAlign:
                                                          TextAlign.center,
                                                      style: TextStyle(
                                                        fontSize: 11,
                                                        height: 1.2,
                                                        color:
                                                            palette.textFaint,
                                                        fontFeatures: const [
                                                          FontFeature.tabularFigures(),
                                                        ],
                                                      ),
                                                    ),
                                            ),
                                            const SizedBox(width: 4),
                                            Expanded(
                                              child: Column(
                                                mainAxisSize: MainAxisSize.min,
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  AdaptiveText(
                                                    track.title.isEmpty
                                                        ? track.id
                                                        : track.title,
                                                    style: TextStyle(
                                                      fontSize: 14.5,
                                                      height: 1.3,
                                                      fontWeight:
                                                          FontWeight.w500,
                                                      color: current
                                                          ? palette.accent
                                                          : palette.textPrimary,
                                                    ),
                                                  ),
                                                  if (track.album.isNotEmpty)
                                                    Padding(
                                                      padding:
                                                          const EdgeInsets.only(
                                                            top: 2,
                                                          ),
                                                      child: AdaptiveText(
                                                        track.album,
                                                        style: TextStyle(
                                                          fontSize: 11.5,
                                                          height: 1.25,
                                                          color:
                                                              palette.textFaint,
                                                        ),
                                                      ),
                                                    ),
                                                ],
                                              ),
                                            ),
                                            _rowAction(
                                              icon: Icons.playlist_play_rounded,
                                              tooltip: '下一集播放',
                                              onTap: _busy || current
                                                  ? null
                                                  : () {
                                                      AppLog.instance.trace(
                                                        "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.build.closure#1.closure#1.closure#3.closure#2",
                                                      );
                                                      _run(() {
                                                        AppLog.instance.trace(
                                                          "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.build.closure#1.closure#1.closure#3.closure#2.closure#1",
                                                        );
                                                        return player.playNext(
                                                          track,
                                                        );
                                                      });
                                                    },
                                            ),
                                            _rowAction(
                                              icon: Icons.close_rounded,
                                              tooltip: '移出队列',
                                              onTap: _busy
                                                  ? null
                                                  : () {
                                                      AppLog.instance.trace(
                                                        "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.build.closure#1.closure#1.closure#3.closure#3",
                                                      );
                                                      _run(() {
                                                        AppLog.instance.trace(
                                                          "lib/pages/player_queue_panel.dart::_PlayerQueuePanelState.build.closure#1.closure#1.closure#3.closure#3.closure#1",
                                                        );
                                                        return player
                                                            .removeQueueItem(
                                                              index,
                                                            );
                                                      });
                                                    },
                                            ),
                                            const SizedBox(width: 4),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}
