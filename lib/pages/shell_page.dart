// Material navigation adapted from PiliPlus lib/pages/main/view.dart
// (NavigationBar and NavigationRail branches), commit
// d9e9626f1a3f89cd9ca85e18f61aaba02634e12a (GNU GPL v3).
// Source: https://github.com/bggRGjQaUbCoE/PiliPlus
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../common/theme.dart';
import '../common/widgets/app_header.dart' show usesWindowHeader;
import '../common/widgets/app_top_bar.dart';
import '../common/widgets/logged_network_image.dart';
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
    AppLog.instance.trace('lib/pages/shell_page.dart::_ShellPageState._openPlayer');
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
    (label: '书架', icon: Icons.library_music_outlined, selected: Icons.library_music),
    (label: '下载', icon: Icons.download_outlined, selected: Icons.download),
    (label: '设置', icon: Icons.settings_outlined, selected: Icons.settings),
  ];
  final _playerReturnTarget = GlobalKey(debugLabel: 'shellPlayerReturnTarget');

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

  void _openDownloadsTab() {
    AppLog.instance.trace(
      "lib/pages/shell_page.dart::_ShellPageState._openDownloadsTab",
    );
    _select(2);
  }

  void _openSettingsTab() {
    AppLog.instance.trace(
      "lib/pages/shell_page.dart::_ShellPageState._openSettingsTab",
    );
    _select(3);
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
        final useRail = availableWidth >= 840;
        final expandedRail = availableWidth >= 1440;
        final compact = availableWidth < (usesWindowHeader ? 600 : 320);
        final showPageHeader = useRail || usesWindowHeader ||
            _selectedIndex >= 2;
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
                    if (!useRail && _selectedIndex != 3)
                      IconButton(
                        tooltip: '设置',
                        onPressed: _openSettingsTab,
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
                          );                          return [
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
                        indicatorColor: colors.primaryContainer,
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
                          padding: EdgeInsets.only(
                            bottom: useRail ? 0 : 8,
                          ),
                          child: _ShellPageStack(
                            index: _selectedIndex,
                            children: [
                                            _CompactNavigationPage(
                              child: HomePage(
                                runtime: widget.runtime,
                                onDownload: _download,
                                onPlayAlbum: widget.runtime.player.playAlbum,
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
                            SettingsPage(
                              appearance: widget.appearance,
                              runtime: widget.runtime,
                              updates: _updates,
                            ),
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
                    return _DiscoveryDock(
                      selectedIndex: _dockOrigin == 1 ? 2 : 0,
                      track: widget.runtime.player.current,
                      playing: widget.runtime.player.playing,
                      onDiscover: _openDiscoverTab,
                      onBookshelf: _openBookshelfTab,
                      returnTarget: _playerReturnTarget,
                      onPlayer: _openPlayer,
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
      child: compact
          ? Padding(
              padding: EdgeInsets.only(
                top: MediaQuery.paddingOf(context).top,
              ),
              child: child,
            )
          : child,
    );
  }
}

class _DiscoveryDock extends StatelessWidget {
  const _DiscoveryDock({
    required this.selectedIndex,
    required this.track,
    required this.playing,
    required this.returnTarget,
    required this.onDiscover,
    required this.onBookshelf,
    required this.onPlayer,
  });

  final int selectedIndex;
  final Track? track;
  final bool playing;
  final GlobalKey returnTarget;
  final VoidCallback onDiscover, onBookshelf, onPlayer;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace("lib/pages/shell_page.dart::_DiscoveryDock.build");

    final theme = Theme.of(context);
    final palette = AppPalette.of(context);
    final reduceEffects =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.sizeOf(context).width < 360;
    final dock = Container(
      height: 72,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: reduceEffects
            ? palette.raised
            : palette.raised.withValues(alpha: .88),
        borderRadius: BorderRadius.circular(AppMetric.radiusDock),
        boxShadow: [
          BoxShadow(
            color: theme.colorScheme.shadow.withValues(alpha: .06),
            blurRadius: 18,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: _DockTab(
              label: '发现',
              icon: Icons.explore_outlined,
              selected: selectedIndex == 0,
              onTap: onDiscover,
            ),
          ),
          Expanded(
            child: Semantics(
              button: true,
              label: track == null ? '打开播放器，尚未选择声音' : '打开播放器，${track!.title}',
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  key: returnTarget,
                  borderRadius: BorderRadius.circular(20),
                  onTap: onPlayer,
                  child: Center(
                    child: SizedBox.square(
                      dimension: 48,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(
                              AppMetric.radiusCover,
                            ),
                            child: track?.coverUrl == null
                                ? ColoredBox(
                                    color: palette.sunken,
                                    child: Icon(
                                      Icons.graphic_eq_rounded,
                                      color: palette.textFaint,
                                    ),
                                  )
                                : Image(
                                    image: LoggedNetworkImage(
                                      track!.coverUrl.toString(),
                                    ),
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, _, _) {
                                      AppLog.instance.trace(
                                        "lib/pages/shell_page.dart::_DiscoveryDock.build.closure#1",
                                      );
                                      return ColoredBox(
                                        color: palette.sunken,
                                        child: Icon(
                                          Icons.graphic_eq_rounded,
                                          color: palette.textFaint,
                                        ),
                                      );
                                    },
                                  ),
                          ),
                          Align(
                            alignment: Alignment.bottomRight,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: palette.accent,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: palette.raised,
                                  width: 2,
                                ),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(3),
                                child: Icon(
                                  playing ? Icons.equalizer : Icons.play_arrow,
                                  size: 13,
                                  color: palette.onAccent,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: _DockTab(
              label: '书架',
              icon: Icons.library_music_outlined,
              selected: selectedIndex == 2,
              onTap: onBookshelf,
            ),
          ),
        ],
      ),
    );
    final content = reduceEffects
        ? dock
        : ClipRRect(
            borderRadius: BorderRadius.circular(AppMetric.radiusDock),
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
              child: dock,
            ),
          );
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
        child: content,
      ),
    );
  }
}

class _DockTab extends StatelessWidget {
  const _DockTab({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace("lib/pages/shell_page.dart::_DockTab.build");

    final palette = AppPalette.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: SizedBox(
          height: 64,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 22,
                color: selected ? palette.accent : palette.textSecondary,
              ),
              const SizedBox(height: 3),
              Text(label, style: AppType.dockLabel(palette, selected: selected)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Cross-fades destinations without replacing their state or scroll positions.
class _ShellPageStack extends StatefulWidget {
  const _ShellPageStack({required this.index, required this.children});

  final int index;
  final List<Widget> children;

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
    return Stack(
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
                        child: Overlay.wrap(child: widget.children[index]),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
