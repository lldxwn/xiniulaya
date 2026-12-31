// Material navigation adapted from PiliPlus lib/pages/main/view.dart
// (NavigationBar and NavigationRail branches), commit
// d9e9626f1a3f89cd9ca85e18f61aaba02634e12a (GNU GPL v3).
// Source: https://github.com/bggRGjQaUbCoE/PiliPlus
import 'dart:async';

import 'package:flutter/material.dart';

import '../common/theme.dart';
import '../common/widgets/app_header.dart' show usesWindowHeader;
import '../common/widgets/app_glass_dock.dart';
import '../common/widgets/app_top_bar.dart';
import 'player_panel.dart';
import '../services/app_runtime.dart';
import '../services/app_log.dart';
import '../services/account_service.dart';
import '../services/download_service.dart' show DownloadStopped;
import '../storage/app_storage.dart';
import '../services/update_service.dart';
import 'settings_page.dart';
import 'home_page.dart';
import 'listening_page.dart';
import '../models/xmly_models.dart';
import 'download_page.dart';

class ShellPage extends StatefulWidget {
  const ShellPage({
    required this.appearance,
    required this.runtime,
    this.onMiniPlayer,
    this.onTray,
    super.key,
  });

  final AppAppearance appearance;
  final AppRuntime runtime;
  final VoidCallback? onMiniPlayer;
  final VoidCallback? onTray;

  @override
  State<ShellPage> createState() {
    AppLog.instance.trace("lib/pages/shell_page.dart::ShellPage.createState");
    return _ShellPageState();
  }
}

class _ShellPageState extends State<ShellPage> {
  int _selectedIndex = 0;

  /// Dock index (0 = 发现, 2 = 书架) of the primary tab the current page was
  /// opened from, so 下载/设置 keep their origin highlighted instead of 发现.
  int _dockOrigin = 0;
  bool _preparingDownload = false;
  bool _openingPlayer = false;
  bool _scrolling = false;
  Timer? _scrollIdle;
  late final UpdateService _updates;

  @override
  void initState() {
    AppLog.instance.trace(
      "lib/pages/shell_page.dart::_ShellPageState.initState",
    );

    super.initState();
    _updates = UpdateService(widget.runtime.storage);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      AppLog.instance.trace(
        "lib/pages/shell_page.dart::_ShellPageState.initState.closure#1",
      );

      if (mounted) unawaited(_updates.check(context));
    });
  }

  @override
  void dispose() {
    AppLog.instance.trace("lib/pages/shell_page.dart::_ShellPageState.dispose");

    _scrollIdle?.cancel();
    _updates.dispose();
    super.dispose();
  }

  Future<void> _download(List<Track> tracks) {
    AppLog.instance.trace(
      "lib/pages/shell_page.dart::_ShellPageState._download",
    );
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/pages/shell_page.dart::_ShellPageState._download.closure#1",
      );

      if (_preparingDownload) return;
      _preparingDownload = true;
      try {
        await requestDownloads(context, widget.runtime, tracks);
      } catch (error, stack) {
        final expected =
            error is DownloadStopped ||
            error is FormatException ||
            (error is AccountException &&
                const {
                  'credential_missing',
                  'missing',
                  'paused',
                  'closed',
                  'not_loaded',
                  'credential_mismatch',
                  'archive_invalid',
                  'quota_invalid',
                  'unsettled',
                }.contains(error.code)) ||
            (error is StorageException &&
                const {'too_large', 'secret_in_state'}.contains(error.code)) ||
            (error is XmlyException &&
                const {
                  'invalid_credentials',
                  'invalid_id',
                  'invalid_quality',
                  'login_required',
                  'login_expired',
                  'auth_required',
                  'missing_account',
                  'confirmation_required',
                  'confirmation_changed',
                  'insufficient_quota',
                  'usage_uncertain',
                  'original_account_required',
                  'receipt_required',
                  'task_busy',
                  'batch_invalid',
                  'catalogue_limit',
                  'invalid_settings',
                  'invalid_duration',
                  'invalid_space',
                  'invalid_conflict',
                  'media_format',
                  'media_bitrate',
                  'media_settings',
                  'media_tags',
                  'closed',
                  'request_cancelled',
                  'client_closed',
                  'cache_paused',
                  'cache_closed',
                }.contains(error.code));
        if (!expected && !AppLog.instance.errorWasRecorded(error)) {
          AppLog.instance.write(
            AppLogLevel.error,
            'download',
            'Starting selected downloads failed',
            error: error,
            stackTrace: stack,
            promptUser: true,
          );
        }
        if (mounted)
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                error is XmlyException ? error.message : '下载未开始，请检查账号及下载目录',
              ),
            ),
          );
      } finally {
        _preparingDownload = false;
      }
    });
  }

  Future<void> _openPlayer() {
    AppLog.instance.trace(
      'lib/pages/shell_page.dart::_ShellPageState._openPlayer',
    );
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        'lib/pages/shell_page.dart::_ShellPageState._openPlayer.closure#1',
      );
      if (!mounted ||
          _openingPlayer ||
          widget.runtime.closing ||
          widget.runtime.restoringBackup ||
          widget.runtime.restoreNeedsReload ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      _openingPlayer = true;
      final route = PlayerPanelRoute(
        runtime: widget.runtime,
        returnTarget: _playerReturnTarget,
      );
      try {
        await Navigator.of(context).push(route);
        await route.completed;
      } finally {
        _openingPlayer = false;
      }
    });
  }

  static const _destinations = [
    (label: '发现', icon: Icons.explore_outlined, selected: Icons.explore),
    (
      label: '书架',
      icon: Icons.library_music_outlined,
      selected: Icons.library_music,
    ),
    (label: '下载', icon: Icons.download_outlined, selected: Icons.download),
  ];
  final _playerReturnTarget = GlobalKey(debugLabel: 'shellPlayerReturnTarget');

  /// Scroll state feeds the dock glass: white rises by 10 % while a list is
  /// moving and settles back 400 ms after the finger stops.
  void _reportScrolling(bool value) {
    AppLog.instance.trace(
      "lib/pages/shell_page.dart::_ShellPageState._reportScrolling",
    );
    if (_scrolling == value) return;
    setState(() {
      AppLog.instance.trace(
        "lib/pages/shell_page.dart::_ShellPageState._reportScrolling.closure#1",
      );
      _scrolling = value;
    });
  }

  void _select(int index) {
    AppLog.instance.trace("lib/pages/shell_page.dart::_ShellPageState._select");
    if (_selectedIndex == index) return;
    setState(() {
      AppLog.instance.trace(
        "lib/pages/shell_page.dart::_ShellPageState._select.closure#1",
      );
      _selectedIndex = index;
      // Sub-pages (下载/设置) inherit the primary tab they were opened from.
      if (index <= 1) _dockOrigin = index;
    });
  }

  void _openDiscoverTab() {
    AppLog.instance.trace(
      "lib/pages/shell_page.dart::_ShellPageState._openDiscoverTab",
    );
    _select(0);
  }

  void _openBookshelfTab() {
    AppLog.instance.trace(
      "lib/pages/shell_page.dart::_ShellPageState._openBookshelfTab",
    );
    _select(1);
  }

  bool get _usesRail {
    final availableWidth =
        MediaQuery.sizeOf(context).width -
        MediaQuery.paddingOf(context).horizontal;
    return availableWidth >= 840;
  }

  void _openDownloadsTab() {
    AppLog.instance.trace(
      "lib/pages/shell_page.dart::_ShellPageState._openDownloadsTab",
    );
    if (_usesRail) {
      _select(2);
      return;
    }
    unawaited(_pushDownloads(context));
  }

  Future<void> _pushDownloads(BuildContext from) async {
    AppLog.instance.trace(
      "lib/pages/shell_page.dart::_ShellPageState._pushDownloads",
    );
    if (ModalRoute.of(from)?.isCurrent != true) return;
    await Navigator.of(from).push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/downloads'),
        builder: (pageContext) => ScaffoldMessenger(
          child: Scaffold(
            appBar: AppTopBar(
              title: '下载',
              actions: [
                IconButton(
                  tooltip: '设置',
                  onPressed: () {
                    unawaited(_pushSettings(pageContext));
                  },
                  icon: const Icon(Icons.settings_outlined, size: 20),
                ),
              ],
            ),
            body: SafeArea(child: DownloadPage(runtime: widget.runtime)),
          ),
        ),
      ),
    );
  }

  Future<void> _openSettingsTab() {
    AppLog.instance.trace(
      "lib/pages/shell_page.dart::_ShellPageState._openSettingsTab",
    );
    return _pushSettings(context);
  }

  Future<void> _pushSettings(BuildContext from) async {
    if (ModalRoute.of(from)?.isCurrent != true) return;
    await Navigator.of(from).push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/settings'),
        builder: (_) => ScaffoldMessenger(
          child: Scaffold(
            appBar: const AppTopBar(title: '设置'),
            body: SafeArea(
              child: SettingsPage(
                appearance: widget.appearance,
                runtime: widget.runtime,
                updates: _updates,
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace("lib/pages/shell_page.dart::_ShellPageState.build");

    return LayoutBuilder(
      builder: (context, constraints) {
        AppLog.instance.trace(
          "lib/pages/shell_page.dart::_ShellPageState.build.closure#1",
        );

        final availableWidth =
            constraints.maxWidth - MediaQuery.paddingOf(context).horizontal;
        final isAndroid = Theme.of(context).platform == TargetPlatform.android;
        final useRail = _usesRail;
        final expandedRail = availableWidth >= 1440;
        final compact = availableWidth < (usesWindowHeader ? 600 : 320);
        final showPageHeader =
            useRail || usesWindowHeader || _selectedIndex >= 2;
        final title = _destinations[_selectedIndex].label;
        final theme = Theme.of(context);
        final colors = theme.colorScheme;
        final railLabelStyle = expandedRail
            ? theme.textTheme.titleMedium
            : theme.textTheme.labelMedium;
        return Scaffold(
          extendBody: !useRail && isAndroid,
          appBar: showPageHeader
              ? AppTopBar(
                  showBrand: !compact,
                  title: title,
                  actions: [
                    if (!useRail && _selectedIndex == 1)
                      IconButton(
                        tooltip: '下载',
                        onPressed: _openDownloadsTab,
                        icon: const Icon(Icons.download_outlined, size: 20),
                      ),
                    IconButton(
                      tooltip: '设置',
                      onPressed: () {
                        unawaited(_openSettingsTab());
                      },
                      icon: const Icon(Icons.settings_outlined, size: 20),
                    ),
                    if (widget.onMiniPlayer != null)
                      PopupMenuButton<String>(
                        tooltip: '窗口操作',
                        offset: const Offset(0, 12),
                        onSelected: (value) {
                          AppLog.instance.trace(
                            "lib/pages/shell_page.dart::_ShellPageState.build.closure#1.closure#1",
                          );

                          if (value == 'mini') {
                            widget.onMiniPlayer!();
                          } else if (value == 'tray') {
                            widget.onTray?.call();
                          } else {
                            widget.runtime.requestExit?.call();
                          }
                        },
                        itemBuilder: (_) {
                          AppLog.instance.trace(
                            "lib/pages/shell_page.dart::_ShellPageState.build.closure#1.closure#2",
                          );
                          return [
                            const PopupMenuItem(
                              value: 'mini',
                              child: Text('收起到小窗'),
                            ),
                            if (widget.onTray != null)
                              const PopupMenuItem(
                                value: 'tray',
                                child: Text('收起到托盘'),
                              ),
                            const PopupMenuItem(
                              value: 'exit',
                              child: Text('彻底退出'),
                            ),
                          ];
                        },
                      ),
                  ],
                )
              : null,
          body: SafeArea(
            bottom: useRail,
            child: Row(
              children: [
                if (useRail)
                  ColoredBox(
                    key: const ValueKey('shellNavigation'),
                    color: AppPalette.of(context).sunken,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(8, 20, 8, 16),
                      child: NavigationRail(
                        extended: expandedRail,
                        minWidth: 72,
                        minExtendedWidth: 168,
                        groupAlignment: -1,
                        scrollable: true,
                        labelType: expandedRail
                            ? NavigationRailLabelType.none
                            : NavigationRailLabelType.all,
                        backgroundColor: Colors.transparent,
                        selectedLabelTextStyle: railLabelStyle?.copyWith(
                          color: colors.primary,
                          fontWeight: FontWeight.w600,
                        ),
                        unselectedLabelTextStyle: railLabelStyle?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                        indicatorColor: AppPalette.of(context).sunken,
                        selectedIconTheme: IconThemeData(
                          color: colors.onPrimaryContainer,
                          size: 22,
                        ),
                        unselectedIconTheme: IconThemeData(
                          color: colors.onSurfaceVariant,
                          size: 22,
                        ),
                        onDestinationSelected: _select,
                        selectedIndex: _selectedIndex,
                        destinations: _destinations.map((destination) {
                          AppLog.instance.trace(
                            "lib/pages/shell_page.dart::_ShellPageState.build.closure#1.closure#3",
                          );

                          return NavigationRailDestination(
                            label: Text(
                              destination.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: expandedRail
                                  ? TextAlign.start
                                  : TextAlign.center,
                            ),
                            icon: Icon(destination.icon),
                            selectedIcon: Icon(destination.selected),
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                Expanded(
                  key: const ValueKey('shellContent'),
                  child: Column(
                    children: [
                      ListenableBuilder(
                        listenable: widget.runtime,
                        builder: (context, _) {
                          AppLog.instance.trace(
                            "lib/pages/shell_page.dart::_ShellPageState.build.closure#1.closure#4",
                          );
                          return widget.runtime.lifecycleError == null
                              ? const SizedBox.shrink()
                              : MaterialBanner(
                                  content: Text(widget.runtime.lifecycleError!),
                                  actions: [
                                    TextButton(
                                      onPressed: () {
                                        AppLog.instance.trace(
                                          "lib/pages/shell_page.dart::_ShellPageState.build.closure#1.closure#4.closure#1",
                                        );

                                        widget.runtime.lifecycleError = null;
                                        widget.runtime.changed();
                                      },
                                      child: const Text('知道了'),
                                    ),
                                  ],
                                );
                        },
                      ),
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(bottom: useRail ? 0 : 8),
                          child: _ShellPageStack(
                            index: _selectedIndex,
                            onScrolling: _reportScrolling,
                            children: [
                              _CompactNavigationPage(
                                child: HomePage(
                                  runtime: widget.runtime,
                                  onDownload: _download,
                                  onPlayAlbum: widget.runtime.player.playAlbum,
                                  onOpenPlayer: _openPlayer,
                                ),
                              ),
                              _CompactNavigationPage(
                                child: ListeningPage(
                                  runtime: widget.runtime,
                                  onDownload: _download,
                                  onPlayAlbum: widget.runtime.player.playAlbum,
                                  onOpenDownloads: _openDownloadsTab,
                                  onOpenSettings: _openSettingsTab,
                                  onOpenDiscover: _openDiscoverTab,
                                ),
                              ),
                              DownloadPage(runtime: widget.runtime),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          bottomNavigationBar: useRail
              ? null
              : ListenableBuilder(
                  listenable: widget.runtime,
                  builder: (context, _) {
                    AppLog.instance.trace(
                      "lib/pages/shell_page.dart::_ShellPageState.build.closure#1.closure#5",
                    );
                    final player = widget.runtime.player;
                    return StreamBuilder<void>(
                      stream: player.progressChanges,
                      builder: (context, _) {
                        final duration = player.duration;
                        return AppGlassDock(
                          leading: AppDockDestination(
                            label: '发现',
                            icon: 'i-explore',
                            selected: _dockOrigin == 0,
                            onTap: _openDiscoverTab,
                          ),
                          trailing: AppDockDestination(
                            label: '书架',
                            icon: 'i-shelf',
                            selected: _dockOrigin == 1,
                            onTap: _openBookshelfTab,
                          ),
                          onPlayer: _openPlayer,
                          playerKey: _playerReturnTarget,
                          trackTitle: player.current?.title,
                          coverUrl: player.current?.displayCoverUrl?.toString(),
                          playing: player.playing,
                          progress: duration > 0
                              ? (player.position / duration).clamp(0.0, 1.0)
                              : null,
                          scrolling: _scrolling,
                        );
                      },
                    );
                  },
                ),
        );
      },
    );
  }
}

class _CompactNavigationPage extends StatelessWidget {
  const _CompactNavigationPage({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/shell_page.dart::_CompactNavigationPage.build",
    );

    final size = MediaQuery.sizeOf(context);
    final compact = size.width < 600 && size.height < 900;
    return MediaQuery.removePadding(
      context: context,
      removeTop: compact,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final content = compact
              ? Padding(
                  padding: EdgeInsets.only(
                    top: MediaQuery.paddingOf(context).top,
                  ),
                  child: child,
                )
              : child;
          // 平板、折叠屏展开等大屏上限制内容宽度并居中，避免列表和卡片
          // 被横向拉得过宽；手机宽度下保持原来的全宽布局。
          if (constraints.maxWidth <= 1080) return content;
          return Center(
            child: SizedBox(
              width: 1080,
              height: constraints.maxHeight,
              child: content,
            ),
          );
        },
      ),
    );
  }
}

/// Cross-fades destinations without replacing their state or scroll positions.
class _ShellPageStack extends StatefulWidget {
  const _ShellPageStack({
    required this.index,
    required this.children,
    this.onScrolling,
  });

  final int index;
  final List<Widget> children;
  final ValueChanged<bool>? onScrolling;

  @override
  State<_ShellPageStack> createState() {
    AppLog.instance.trace(
      "lib/pages/shell_page.dart::_ShellPageStack.createState",
    );
    return _ShellPageStackState();
  }
}

class _ShellPageStackState extends State<_ShellPageStack> {
  final _leaving = <int>{};
  bool _disableAnimations = false;
  Timer? _scrollIdle;

  @override
  void dispose() {
    AppLog.instance.trace(
      "lib/pages/shell_page.dart::_ShellPageStackState.dispose",
    );
    _scrollIdle?.cancel();
    super.dispose();
  }

  bool _onScroll(ScrollNotification notification) {
    AppLog.instance.trace(
      "lib/pages/shell_page.dart::_ShellPageStackState._onScroll",
    );
    // Vertical lists nested in the horizontal pager still count: depth is not
    // a reliable filter once a PageView is an ancestor.
    if (notification.metrics.axis != Axis.vertical) return false;
    if (notification is ScrollEndNotification) {
      _scrollIdle?.cancel();
      _scrollIdle = Timer(const Duration(milliseconds: 400), () {
        AppLog.instance.trace(
          "lib/pages/shell_page.dart::_ShellPageStackState._onScroll.closure#1",
        );
        if (mounted) widget.onScrolling?.call(false);
      });
      return false;
    }
    _scrollIdle?.cancel();
    widget.onScrolling?.call(true);
    return false;
  }

  @override
  void didChangeDependencies() {
    AppLog.instance.trace(
      "lib/pages/shell_page.dart::_ShellPageStackState.didChangeDependencies",
    );

    super.didChangeDependencies();
    final disabled = MediaQuery.disableAnimationsOf(context);
    if (disabled != _disableAnimations) {
      _disableAnimations = disabled;
      _leaving.clear();
    }
  }

  @override
  void didUpdateWidget(covariant _ShellPageStack oldWidget) {
    AppLog.instance.trace(
      "lib/pages/shell_page.dart::_ShellPageStackState.didUpdateWidget",
    );

    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index) {
      if (!_disableAnimations) _leaving.add(oldWidget.index);
      _leaving.remove(widget.index);
    }
  }

  void _finishTransition(int index) {
    AppLog.instance.trace(
      "lib/pages/shell_page.dart::_ShellPageStackState._finishTransition",
    );

    if (!mounted || index == widget.index || !_leaving.contains(index)) return;
    setState(() {
      AppLog.instance.trace(
        "lib/pages/shell_page.dart::_ShellPageStackState._finishTransition.closure#1",
      );
      _leaving.remove(index);
    });
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/shell_page.dart::_ShellPageStackState.build",
    );
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: Stack(
        fit: StackFit.expand,
        children: [
          for (var index = 0; index < widget.children.length; index++)
            Offstage(
              offstage: index != widget.index && !_leaving.contains(index),
              child: TickerMode(
                enabled: index == widget.index || _leaving.contains(index),
                child: ExcludeFocus(
                  excluding: index != widget.index,
                  child: ExcludeSemantics(
                    excluding: index != widget.index,
                    child: IgnorePointer(
                      ignoring: index != widget.index,
                      child: AnimatedOpacity(
                        opacity: index == widget.index ? 1 : 0,
                        duration: _disableAnimations
                            ? Duration.zero
                            : const Duration(milliseconds: 180),
                        curve: Curves.easeOutCubic,
                        onEnd: () {
                          AppLog.instance.trace(
                            "lib/pages/shell_page.dart::_ShellPageStackState.build.closure#1",
                          );
                          _finishTransition(index);
                        },
                        child: RepaintBoundary(
                          // Keep portal children under the same visibility and
                          // semantics gates as their page while it fades out.
                          // 每个壳页面使用自己的滚动控制器，不共享路由级
                          // PrimaryScrollController，避免多个列表互相干扰。
                          child: PrimaryScrollController.none(
                            child: Overlay.wrap(child: widget.children[index]),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
