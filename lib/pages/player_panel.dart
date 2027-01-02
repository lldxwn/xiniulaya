import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../api/xmly_client.dart';
import '../api/xmly_experience.dart';
import '../common/theme.dart';
import '../common/widgets/adaptive_text.dart';
import '../common/widgets/app_icon.dart';
import '../common/widgets/app_toast.dart';
import '../common/widgets/app_top_bar.dart';
import '../common/widgets/confirmation_dialog.dart';
import '../common/widgets/cover_playback_backdrop.dart';
import '../common/widgets/logged_network_image.dart';
import '../common/widgets/local_panel.dart';
import '../common/widgets/playback_action_button.dart';
import '../models/manuscript.dart';
import '../models/xmly_models.dart';
import '../services/app_log.dart';
import '../services/app_runtime.dart';
import '../services/playback_policy.dart';
import 'anchor_page.dart';
import 'account_page.dart';
import 'catalogue_page.dart';
import 'manuscript_reader.dart';
import 'timed_manuscript_reader.dart';
import 'playback_mode_control.dart';
import 'playback_settings_page.dart';
import 'playback_skip_control.dart';
import 'playback_speed_control.dart';
import 'player_queue_panel.dart';
import 'playback_download_control.dart';
import 'player_shortcuts.dart';
import 'track_comments_panel.dart';

/// Shared element tag between the dock thumbnail and the artwork.
const _coverHeroTag = 'playerCoverArt';

void _recordPlayerPanelError(
  String operation,
  Object error,
  StackTrace stack, {
  bool recoverable = false,
}) {
  AppLog.instance.trace("lib/pages/player_panel.dart::_recordPlayerPanelError");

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
        'invalid_page',
      }.contains(error.code);
  // 播放页内的用户操作（点赞/收藏/书签/播放命令等）失败时，统一改为内联
  // 提示（页面信息块下方已通过 _error 展示），不再弹全局「运行出错」弹窗，
  // 避免把「去 GitHub 反馈」的开发向弹窗暴露给普通终端用户。
  log.write(
    recoverable || expected ? AppLogLevel.warning : AppLogLevel.error,
    'player_panel',
    operation,
    error: error,
    stackTrace: stack,
    promptUser: false,
  );
}

String playbackTime(double seconds) {
  AppLog.instance.trace("lib/pages/player_panel.dart::playbackTime");

  final total = seconds.isFinite && seconds > 0 ? seconds.floor() : 0;
  final hours = total ~/ 3600;
  final minutes = (total ~/ 60) % 60;
  final rest = (total % 60).toString().padLeft(2, '0');
  return hours > 0
      ? '$hours:${minutes.toString().padLeft(2, '0')}:$rest'
      : '$minutes:$rest';
}

/// The compact player lives outside Navigator, so its measured box is the
/// shared-element destination rather than a Hero in the previous route.
class PlayerPanelRoute extends MaterialPageRoute<void> {
  PlayerPanelRoute({required AppRuntime runtime, required this.returnTarget})
    : super(
        settings: const RouteSettings(name: PlayerPanel.routeName),
        allowSnapshotting: false,
        builder: (_) {
          AppLog.instance.trace(
            'lib/pages/player_panel.dart::PlayerPanelRoute.new.closure#1',
          );
          return PlayerPanel(runtime: runtime, expanded: true);
        },
      ) {
    AppLog.instance.trace('lib/pages/player_panel.dart::PlayerPanelRoute.new');
  }

  final GlobalKey returnTarget;
  double? _commitValue, _commitStart;

  double get expansion {
    AppLog.instance.trace(
      'lib/pages/player_panel.dart::PlayerPanelRoute.expansion.get',
    );
    final value = animation?.value ?? 0;
    final start = _commitStart;
    return start == null || start == 0
        ? value
        : _commitValue! * (value / start).clamp(0.0, 1.0);
  }

  @override
  Duration get transitionDuration {
    AppLog.instance.trace(
      'lib/pages/player_panel.dart::PlayerPanelRoute.transitionDuration.get',
    );
    return const Duration(milliseconds: 300);
  }

  @override
  Duration get reverseTransitionDuration {
    AppLog.instance.trace(
      'lib/pages/player_panel.dart::PlayerPanelRoute.reverseTransitionDuration.get',
    );
    return const Duration(milliseconds: 260);
  }

  @override
  bool canTransitionFrom(TransitionRoute<dynamic> previousRoute) {
    AppLog.instance.trace(
      'lib/pages/player_panel.dart::PlayerPanelRoute.canTransitionFrom',
    );
    return false;
  }

  @override
  void handleStartBackGesture({double progress = 0.0}) {
    AppLog.instance.trace(
      'lib/pages/player_panel.dart::PlayerPanelRoute.handleStartBackGesture',
    );
    _commitValue = _commitStart = null;
    super.handleStartBackGesture(progress: progress);
  }

  @override
  void handleCommitBackGesture() {
    AppLog.instance.trace(
      'lib/pages/player_panel.dart::PlayerPanelRoute.handleCommitBackGesture',
    );
    _commitValue = expansion;
    super.handleCommitBackGesture();
    // Flutter restarts the route controller when committing. Normalize from
    // its actual new value, preserving the last interactive rectangle/opacity.
    _commitStart = animation?.value;
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    AppLog.instance.trace(
      'lib/pages/player_panel.dart::PlayerPanelRoute.buildTransitions',
    );
    return _PlayerReturnTransition(route: this, child: child);
  }
}

class _PlayerReturnTransition extends StatefulWidget {
  const _PlayerReturnTransition({required this.route, required this.child});

  final PlayerPanelRoute route;
  final Widget child;

  @override
  State<_PlayerReturnTransition> createState() {
    AppLog.instance.trace(
      'lib/pages/player_panel.dart::_PlayerReturnTransition.createState',
    );
    return _PlayerReturnTransitionState();
  }
}

class _PlayerReturnTransitionState extends State<_PlayerReturnTransition>
    with WidgetsBindingObserver {
  @override
  void initState() {
    AppLog.instance.trace(
      'lib/pages/player_panel.dart::_PlayerReturnTransitionState.initState',
    );
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    AppLog.instance.trace(
      'lib/pages/player_panel.dart::_PlayerReturnTransitionState.dispose',
    );
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent event) {
    AppLog.instance.trace(
      'lib/pages/player_panel.dart::_PlayerReturnTransitionState.handleStartBackGesture',
    );
    if (event.isButtonEvent ||
        !widget.route.isCurrent ||
        !widget.route.popGestureEnabled) {
      return false;
    }
    widget.route.handleStartBackGesture(progress: 1 - event.progress);
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent event) {
    AppLog.instance.trace(
      'lib/pages/player_panel.dart::_PlayerReturnTransitionState.handleUpdateBackGestureProgress',
    );
    widget.route.handleUpdateBackGestureProgress(progress: 1 - event.progress);
  }

  @override
  void handleCancelBackGesture() {
    AppLog.instance.trace(
      'lib/pages/player_panel.dart::_PlayerReturnTransitionState.handleCancelBackGesture',
    );
    widget.route.handleCancelBackGesture();
  }

  @override
  void handleCommitBackGesture() {
    AppLog.instance.trace(
      'lib/pages/player_panel.dart::_PlayerReturnTransitionState.handleCommitBackGesture',
    );
    widget.route.handleCommitBackGesture();
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      'lib/pages/player_panel.dart::_PlayerReturnTransitionState.build',
    );
    return AnimatedBuilder(
      animation: widget.route.animation!,
      child: widget.child,
      builder: (context, child) {
        AppLog.instance.trace(
          'lib/pages/player_panel.dart::_PlayerReturnTransitionState.build.closure#1',
        );
        return LayoutBuilder(
          builder: (context, constraints) {
            AppLog.instance.trace(
              'lib/pages/player_panel.dart::_PlayerReturnTransitionState.build.closure#1.closure#1',
            );
            final expansion = widget.route.expansion;
            final target = widget.route.returnTarget.currentContext
                ?.findRenderObject();
            final source = context.findRenderObject();
            final size = constraints.biggest;
            Rect? destination;
            if (target is RenderBox &&
                target.attached &&
                target.hasSize &&
                source is RenderBox &&
                source.attached &&
                target.size.isFinite &&
                !target.size.isEmpty) {
              final origin = source.globalToLocal(
                target.localToGlobal(Offset.zero),
              );
              final measured = origin & target.size;
              // Render objects can detach between the lookup and conversion
              // (for example while a child route is being removed). Treat
              // every non-finite/offscreen measurement as unavailable rather
              // than feeding NaN into Rect.lerp/Positioned.
              if (origin.dx.isFinite &&
                  origin.dy.isFinite &&
                  measured.left.isFinite &&
                  measured.top.isFinite &&
                  measured.right.isFinite &&
                  measured.bottom.isFinite &&
                  (Offset.zero & size).contains(measured.topLeft) &&
                  measured.right <= size.width &&
                  measured.bottom <= size.height) {
                destination = measured;
              }
            }
            // Never shrink towards an absent/offscreen compact player.
            if (destination == null || size.isEmpty) {
              return Opacity(opacity: expansion, child: child);
            }
            final rect = Rect.lerp(destination, Offset.zero & size, expansion)!;
            // Animate the container, not the page's aspect ratio. Keep its
            // layout/state intact while clipping and fading toward the dock.
            return Stack(
              fit: StackFit.expand,
              children: [
                Positioned.fromRect(
                  rect: rect,
                  child: Opacity(
                    opacity: (expansion / 0.2).clamp(0.0, 1.0),
                    child: ClipRRect(
                      key: const ValueKey('playerReturnSurface'),
                      borderRadius: BorderRadius.circular(16 * (1 - expansion)),
                      child: ColoredBox(
                        color: Theme.of(context).colorScheme.surface,
                        child: OverflowBox(
                          alignment: Alignment.topCenter,
                          minWidth: size.width,
                          maxWidth: size.width,
                          minHeight: size.height,
                          maxHeight: size.height,
                          child: Transform.scale(
                            scale: rect.width / size.width,
                            alignment: Alignment.topCenter,
                            child: Opacity(opacity: expansion, child: child),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class PlayerPanel extends StatefulWidget {
  const PlayerPanel({
    required this.runtime,
    this.expanded = false,
    this.miniWindow = false,
    this.onExpand,
    this.navigatorKey,
    super.key,
  });
  static const routeName = '/player';
  final AppRuntime runtime;
  final bool expanded;
  final bool miniWindow;
  final VoidCallback? onExpand;
  final GlobalKey<NavigatorState>? navigatorKey;

  @override
  State<PlayerPanel> createState() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::PlayerPanel.createState",
    );
    return _PlayerPanelState();
  }
}

/// 播放页是否使用左右横屏布局：只看宽高比，不设绝对宽度门槛，
/// 让 4 英寸等小尺寸横屏设备（逻辑宽度常低于 600dp）也能正确显示横屏。
@visibleForTesting
bool playerUsesLandscapeLayout(double width, double height) =>
    height > 0 && width > height * 1.15;

class _PlayerPanelState extends State<PlayerPanel> {
  PageController _pages = PageController(keepPage: false);
  final _retiredPages = <PageController>{};
  int _paneCount = 1;
  (int, bool)? _pendingPaneLayout;
  bool _configuredManuscript = true;
  bool _changingPaneLayout = false;
  int _selectedPage = 0;
  bool _wasLandscape = false;
  bool _landscapeChromeVisible = false;
  Timer? _chromeHideTimer;
  // 桌面端鼠标悬停显示顶栏的独立收起计时器与抑制标记。
  Timer? _hoverHideTimer;
  bool _hoverSuppressShow = false;
  double _manuscriptFontSize = kDefaultManuscriptFontSize;
  bool _fontPanelOpen = false;
  Timer? _fontSaveTimer;
  final _keyboardFocus = FocusNode(
    debugLabel: 'Player shortcuts',
    skipTraversal: true,
  );
  bool _busy = false, _cancelling = false;
  double? _dragPosition;
  int? _dragEpoch;
  String? _error;

  XmlyClient? _favoriteClient;
  String? _favoriteKey, _favoriteTrackId, _favoriteError;
  bool? _favorite;
  bool _favoriteBusy = false, _favoriteMutating = false;
  int _favoriteRequest = 0, _libraryRevision = -1;
  XmlyClient? _likeClient;
  String? _likeKey, _likeTrackId, _likeError, _likeCountError;
  int? _likeCount, _favoriteCount;
  bool _liked = false, _likeBusy = false, _likeCountLoading = false;
  int _likeRequest = 0, _likeCountRequest = 0;
  XmlyClient? _manuscriptClient;
  String? _manuscriptKey, _manuscriptTrackId, _manuscriptError;
  Manuscript? _manuscript;
  StreamSubscription<void>? _progressChanges;
  bool _manuscriptLoading = false;
  bool _manuscriptLoaded = false;
  int _manuscriptRequest = 0;
  Completer<void>? _manuscriptCancelled;
  Album? _creatorAlbum;
  String? _creatorTrackId, _creatorAlbumId, _creatorResolvedAlbumId;
  int _creatorRequest = 0;
  Completer<void>? _creatorCancelled;
  AppRuntime get _runtime {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._runtime.get",
    );
    return widget.runtime;
  }

  NavigatorState get _navigator {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._navigator.get",
    );
    return widget.navigatorKey?.currentState ?? Navigator.of(context);
  }

  void _readManuscriptFontSize() {
    final settings = _runtime.storage.state['settings'];
    final appearance = settings is Map ? settings['appearance'] : null;
    final stored = appearance is Map ? appearance['manuscriptFontSize'] : null;
    if (stored is num) {
      final index = manuscriptFontLevelIndex(
        stored.toDouble().clamp(kMinManuscriptFontSize, kMaxManuscriptFontSize),
      );
      _manuscriptFontSize = kManuscriptFontLevels[index].size;
    }
  }

  void _setManuscriptFontSize(double value) {
    final next = value.clamp(kMinManuscriptFontSize, kMaxManuscriptFontSize);
    if (next == _manuscriptFontSize) return;
    setState(() => _manuscriptFontSize = next);
    _fontSaveTimer?.cancel();
    _fontSaveTimer = Timer(const Duration(milliseconds: 350), _saveFontSize);
  }

  Future<void> _saveFontSize({bool notify = true}) async {
    _fontSaveTimer?.cancel();
    _fontSaveTimer = null;
    try {
      await _runtime.storage.transaction((state) {
        final settings = state['settings'] as Map;
        final appearance = Map<String, dynamic>.from(
          settings['appearance'] as Map? ?? const {},
        );
        appearance['manuscriptFontSize'] = _manuscriptFontSize;
        settings['appearance'] = appearance;
      });
      if (notify) _runtime.changed();
    } catch (error, stack) {
      AppLog.instance.write(
        AppLogLevel.error,
        'settings',
        'Saving manuscript font size failed',
        error: error,
        stackTrace: stack,
      );
    }
  }

  void _progressChanged(void _) {
    AppLog.instance.trace(
      'lib/pages/player_panel.dart::_PlayerPanelState._progressChanged',
    );
    if (mounted) {
      setState(() {
        AppLog.instance.trace(
          'lib/pages/player_panel.dart::_PlayerPanelState._progressChanged.closure#1',
        );
      });
    }
  }

  @override
  void initState() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState.initState",
    );

    super.initState();
    _readManuscriptFontSize();
    _progressChanges = _runtime.player.progressChanges.listen(_progressChanged);
    _runtime.addListener(_favoriteContextChanged);
    _runtime.addListener(_likeContextChanged);
    _runtime.addListener(_manuscriptContextChanged);
    _runtime.addListener(_creatorContextChanged);
    _runtime.addListener(_wakeLockSettingChanged);
    _applyWakeLock();
    if (widget.expanded) {
      unawaited(_refreshFavorite());
      _refreshLikes();
      unawaited(_refreshManuscript());
      unawaited(_refreshCreator());
    }
  }

  bool? _immersiveApplied;

  /// 是否持有屏幕常亮；只在全屏播放/文稿界面且开关开启时为 true。
  bool _wakeLockHeld = false;

  void _wakeLockSettingChanged() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._wakeLockSettingChanged",
    );
    _applyWakeLock();
  }

  /// 仅在全屏播放页（含文稿页）且开关开启时保持常亮；迷你条、
  /// 桌面底栏与其他页面一律不持有，退出界面自动释放。
  void _applyWakeLock() {
    final hold = widget.expanded && !widget.miniWindow && _runtime.keepScreenAwake;
    if (hold && !_wakeLockHeld) {
      _wakeLockHeld = true;
      unawaited(WakelockPlus.enable());
    } else if (!hold && _wakeLockHeld) {
      _wakeLockHeld = false;
      unawaited(WakelockPlus.disable());
    }
  }

  Future<void> _toggleWakeLock() async {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._toggleWakeLock",
    );
    final current = _runtime.keepScreenAwake;
    if (!current) {
      final confirmed = await showConfirmationDialog(
        context,
        const Text('保持屏幕常亮'),
        content: const Text(
          '开启后，停留在播放界面或文稿界面时屏幕将保持常亮，不会自动息屏；'
          '返回主页、设置等其他界面后会自动恢复系统息屏。',
        ),
        confirmLabel: '开启',
      );
      if (!confirmed || !mounted) return;
    }
    await _runtime.setKeepScreenAwake(!current);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncSystemUi();
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    if (landscape != _wasLandscape) {
      _wasLandscape = landscape;
      _chromeHideTimer?.cancel();
      _chromeHideTimer = null;
      _landscapeChromeVisible = false;
      // 旋转后确保分页控制器仍停在当前标签对应的页面，避免页码与标签脱节。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            _paneCount != 1 ||
            _changingPaneLayout ||
            !_pages.hasClients) {
          return;
        }
        final index = _pageOrder.indexOf(_selectedPage);
        if (index < 0) return;
        final current = _pages.page?.round();
        if (current != index) _pages.jumpToPage(index);
      });
    }
  }

  /// 横屏时顶部切换栏默认隐藏，点击画面显示，几秒后自动收起。
  /// 桌面端额外支持鼠标悬停顶部热区显示（见 _handleChromeHover）。
  void _toggleLandscapeChrome() {
    if (!widget.expanded) return;
    if (_landscapeChromeVisible) {
      // 点击隐藏后，鼠标仍停留在热区内不应立刻被悬停逻辑重新拉起。
      _hoverSuppressShow = true;
      _hideLandscapeChrome();
      return;
    }
    _showLandscapeChrome();
  }

  void _showLandscapeChrome({bool autoHide = true}) {
    if (!mounted) return;
    if (!_landscapeChromeVisible) {
      setState(() => _landscapeChromeVisible = true);
    }
    _chromeHideTimer?.cancel();
    if (autoHide) {
      _chromeHideTimer = Timer(const Duration(seconds: 3), () {
        if (!mounted) return;
        setState(() => _landscapeChromeVisible = false);
      });
    }
  }

  void _hideLandscapeChrome() {
    _chromeHideTimer?.cancel();
    _chromeHideTimer = null;
    if (_landscapeChromeVisible && mounted) {
      setState(() => _landscapeChromeVisible = false);
    }
  }

  /// 桌面端：鼠标在顶部热区内移动时显示顶栏并保持常显，
  /// 离开热区或移出窗口后短暂延迟收起。触屏不会产生悬停事件，
  /// 移动端行为不受影响。
  void _handleChromeHover(PointerHoverEvent event) {
    if (!widget.expanded) return;
    if (MediaQuery.orientationOf(context) != Orientation.landscape) return;
    if (!_desktopKeyboard) return;
    final topBarHeight = 46.0;
    final inZone = event.localPosition.dy <= topBarHeight + 24;
    if (inZone) {
      _hoverHideTimer?.cancel();
      if (_hoverSuppressShow) return;
      // 悬停路径显示后不启动 3 秒自动收起，鼠标停在热区内即保持常显。
      _showLandscapeChrome(autoHide: false);
    } else {
      _hoverSuppressShow = false;
      _scheduleHoverHide();
    }
  }

  void _handleChromeHoverExit() {
    _hoverSuppressShow = false;
    _scheduleHoverHide();
  }

  void _scheduleHoverHide() {
    if (!_landscapeChromeVisible) return;
    _hoverHideTimer?.cancel();
    // 桌面端以悬停为准：离开热区约 200ms 后立即收起，防边缘抖动。
    _hoverHideTimer = Timer(const Duration(milliseconds: 200), () {
      if (!mounted) return;
      setState(() => _landscapeChromeVisible = false);
    });
  }

  void _syncSystemUi() {
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    final immersive = widget.expanded && landscape;
    if (_immersiveApplied == immersive) return;
    _immersiveApplied = immersive;
    unawaited(_applySystemUi(immersive));
  }

  /// 横屏播放时进入沉浸模式，隐藏状态栏与系统导航条，让播放页更简洁；
  /// 退出横屏或离开播放页后恢复系统栏显示。
  Future<void> _applySystemUi(bool immersive) async {
    try {
      await SystemChrome.setEnabledSystemUIMode(
        immersive ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      );
    } catch (_) {
      // 桌面端或不支持系统栏控制的平台忽略即可。
    }
  }

  @override
  void didUpdateWidget(covariant PlayerPanel oldWidget) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState.didUpdateWidget",
    );

    super.didUpdateWidget(oldWidget);
    if (oldWidget.runtime != _runtime) {
      unawaited(_progressChanges?.cancel());
      _progressChanges = _runtime.player.progressChanges.listen(
        _progressChanged,
      );
      oldWidget.runtime.removeListener(_favoriteContextChanged);
      oldWidget.runtime.removeListener(_likeContextChanged);
      oldWidget.runtime.removeListener(_manuscriptContextChanged);
      oldWidget.runtime.removeListener(_creatorContextChanged);
      _runtime.addListener(_manuscriptContextChanged);
      _runtime.addListener(_favoriteContextChanged);
      _runtime.addListener(_likeContextChanged);
      _runtime.addListener(_creatorContextChanged);
      _dragPosition = null;
      _dragEpoch = null;
      _readManuscriptFontSize();
    }
    if (widget.expanded &&
        (oldWidget.runtime != _runtime || !oldWidget.expanded)) {
      unawaited(_refreshFavorite());
      _refreshLikes();
    }
    if (oldWidget.runtime != _runtime && !widget.expanded) _refreshLikes();
    if (oldWidget.runtime != _runtime ||
        oldWidget.expanded != widget.expanded) {
      unawaited(_refreshManuscript());
      unawaited(_refreshCreator());
    }
    if (widget.expanded != oldWidget.expanded) _syncSystemUi();
  }

  @override
  void dispose() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState.dispose",
    );
    // 离开播放页时把提示条一起带走，避免它挂在首页上不消失。
    AppToast.hide();
    if (_fontSaveTimer?.isActive ?? false) {
      _fontSaveTimer!.cancel();
      _fontSaveTimer = null;
      unawaited(_saveFontSize(notify: false));
    }
    _fontSaveTimer?.cancel();
    _chromeHideTimer?.cancel();
    _chromeHideTimer = null;
    _hoverHideTimer?.cancel();
    _hoverHideTimer = null;

    unawaited(_progressChanges?.cancel());
    _runtime.removeListener(_favoriteContextChanged);
    _runtime.removeListener(_likeContextChanged);
    _runtime.removeListener(_manuscriptContextChanged);
    _runtime.removeListener(_creatorContextChanged);
    _runtime.removeListener(_wakeLockSettingChanged);
    if (_wakeLockHeld) {
      _wakeLockHeld = false;
      unawaited(WakelockPlus.disable());
    }
    _creatorRequest++;
    _creatorCancelled?.complete();
    _creatorCancelled = null;
    _manuscriptRequest++;
    _manuscriptCancelled?.complete();
    _manuscriptCancelled = null;
    _favoriteRequest++;
    _likeRequest++;
    _likeCountRequest++;
    if (_immersiveApplied == true) {
      _immersiveApplied = false;
      unawaited(_applySystemUi(false));
    }
    _pages.dispose();
    for (final controller in _retiredPages) {
      controller.dispose();
    }
    _retiredPages.clear();
    _keyboardFocus.dispose();
    super.dispose();
  }

  bool get _desktopKeyboard {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._desktopKeyboard.get",
    );
    return switch (Theme.of(context).platform) {
      TargetPlatform.windows ||
      TargetPlatform.macOS ||
      TargetPlatform.linux => true,
      _ => false,
    };
  }

  String _keyHint(String label, String key) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._keyHint",
    );
    return _desktopKeyboard ? '$label（$key）' : label;
  }

  KeyEventResult _onPlayerKey(FocusNode node, KeyEvent event) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._onPlayerKey",
    );

    // Exclude routes above this player, including non-focusing dialogs.
    if (ModalRoute.of(context)?.isCurrent == false) {
      return KeyEventResult.ignored;
    }
    // ESC leaves the full player even when a control inside it holds focus.
    // Child widgets still receive the event first, and menus/dialogs are
    // separate routes so they close themselves before reaching this handler.
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      if (event is KeyDownEvent && widget.expanded) _leavePlayer();
      return event is KeyDownEvent || event is KeyUpEvent
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    // Descendant controls keep their own activation, editing and navigation.
    if (!node.hasPrimaryFocus) return KeyEventResult.ignored;
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed ||
        keyboard.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    if (widget.expanded && _paneCount == 1 && _selectedPage != 0) {
      return KeyEventResult.ignored;
    }
    final player = _runtime.player;
    if (player.current == null) return KeyEventResult.ignored;
    final command = switch (event.logicalKey) {
      LogicalKeyboardKey.space => _playPause,
      LogicalKeyboardKey.arrowLeft => player.seekBackward,
      LogicalKeyboardKey.arrowRight => player.seekForward,
      _ => null,
    };
    if (command == null) return KeyEventResult.ignored;
    // One command per press; repeats must not toggle or enqueue more seeks.
    if (event is KeyDownEvent) {
      unawaited(
        event.logicalKey == LogicalKeyboardKey.space
            ? _playPause()
            : _act(command),
      );
    }
    return KeyEventResult.handled;
  }

  Widget _withKeyboard(Widget child) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._withKeyboard",
    );
    return !_desktopKeyboard
        ? child
        : Focus(
            focusNode: _keyboardFocus,
            autofocus: true,
            onKeyEvent: _onPlayerKey,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _keyboardFocus.requestFocus,
              child: child,
            ),
          );
  }

  /// Leaves the full-screen player page (desktop back arrow, menu and ESC).
  void _leavePlayer() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._leavePlayer",
    );
    if (!widget.expanded) return;
    unawaited(_navigator.maybePop());
  }

  void _creatorContextChanged() {
    AppLog.instance.trace(
      'lib/pages/player_panel.dart::_PlayerPanelState._creatorContextChanged',
    );
    if (!mounted || !widget.expanded) return;
    final track = _runtime.player.current;
    if (track?.id != _creatorTrackId || track?.albumId != _creatorAlbumId) {
      unawaited(_refreshCreator());
      return;
    }
    final cached = track == null || track.albumId.isEmpty
        ? null
        : _runtime.albumCache[track.albumId]?.album;
    if (cached?.anchorUid != null && !identical(cached, _creatorAlbum)) {
      setState(() {
        AppLog.instance.trace(
          'lib/pages/player_panel.dart::_PlayerPanelState._creatorContextChanged.closure#1',
        );
        _creatorAlbum = cached;
      });
    }
  }

  Future<void> _refreshCreator() async {
    AppLog.instance.trace(
      'lib/pages/player_panel.dart::_PlayerPanelState._refreshCreator',
    );
    final runtime = _runtime;
    final track = runtime.player.current;
    final trackId = track?.id, albumId = track?.albumId;
    final request = ++_creatorRequest;
    _creatorCancelled?.complete();
    _creatorCancelled = null;
    _creatorTrackId = trackId;
    _creatorAlbumId = albumId;
    final cached = albumId == null || albumId.isEmpty
        ? null
        : runtime.albumCache[albumId]?.album;
    final previous = _creatorAlbum?.id == albumId ? _creatorAlbum : null;
    setState(() {
      AppLog.instance.trace(
        'lib/pages/player_panel.dart::_PlayerPanelState._refreshCreator.closure#1',
      );
      _creatorAlbum = cached?.anchorUid != null ? cached : previous ?? cached;
    });
    if (!widget.expanded ||
        trackId == null ||
        albumId == null ||
        albumId.isEmpty ||
        _creatorAlbum?.anchorUid != null ||
        (previous != null && _creatorResolvedAlbumId == albumId)) {
      return;
    }
    final cancelled = _creatorCancelled = Completer<void>();
    bool current() {
      AppLog.instance.trace(
        'lib/pages/player_panel.dart::_PlayerPanelState._refreshCreator.current',
      );
      return mounted &&
          widget.expanded &&
          identical(runtime, _runtime) &&
          request == _creatorRequest &&
          runtime.player.current?.id == trackId &&
          runtime.player.current?.albumId == albumId;
    }

    try {
      final page = await runtime.anonymous.withReadPolicy(
        () {
          AppLog.instance.trace(
            'lib/pages/player_panel.dart::_PlayerPanelState._refreshCreator.closure#2',
          );
          return runtime.anonymous.album(albumId, pageSize: 1);
        },
        rateLimitRetries: 0,
        cancelled: cancelled.future,
      );
      if (current() && page.album.id == albumId) {
        setState(() {
          AppLog.instance.trace(
            'lib/pages/player_panel.dart::_PlayerPanelState._refreshCreator.closure#3',
          );
          _creatorAlbum = page.album;
          _creatorResolvedAlbumId = albumId;
        });
      }
    } catch (error, stack) {
      if (current()) {
        _recordPlayerPanelError(
          'Player creator load failed',
          error,
          stack,
          recoverable: true,
        );
      }
    } finally {
      if (current()) _creatorCancelled = null;
    }
  }

  void _manuscriptContextChanged() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._manuscriptContextChanged",
    );

    if (!mounted || !widget.expanded) return;
    final client = _runtime.player.currentClient;
    if (!identical(client, _manuscriptClient) ||
        client.cacheIdentity != _manuscriptKey ||
        _runtime.player.current?.id != _manuscriptTrackId) {
      unawaited(_refreshManuscript());
    }
  }

  Future<void> _refreshManuscript({bool force = false}) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._refreshManuscript",
    );
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/pages/player_panel.dart::_PlayerPanelState._refreshManuscript.closure#1",
      );

      final client = _runtime.player.currentClient,
          key = _runtime.player.currentClient.cacheIdentity;
      final trackId = _runtime.player.current?.id;
      if (!force &&
          widget.expanded &&
          identical(client, _manuscriptClient) &&
          key == _manuscriptKey &&
          trackId == _manuscriptTrackId &&
          (_manuscriptLoaded || _manuscriptLoading)) {
        return;
      }
      final request = ++_manuscriptRequest;
      _manuscriptCancelled?.complete();
      _manuscriptCancelled = null;
      _manuscriptClient = client;
      _manuscriptKey = key;
      _manuscriptTrackId = trackId;
      setState(() {
        AppLog.instance.trace(
          "lib/pages/player_panel.dart::_PlayerPanelState._refreshManuscript.closure#1.closure#1",
        );

        _manuscript = null;
        _manuscriptError = null;
        _manuscriptLoaded = false;
        _manuscriptLoading = widget.expanded && trackId != null;
        // A cleared queue drops the manuscript page, so the pager must not stay
        // on an index that no longer exists.
        if (!_hasManuscript && _selectedPage != 0) _selectedPage = 0;
      });
      if (!_manuscriptLoading) return;
      final cancelled = _manuscriptCancelled = Completer<void>();
      bool current() {
        AppLog.instance.trace(
          "lib/pages/player_panel.dart::_PlayerPanelState._refreshManuscript.closure#1.current",
        );
        return mounted &&
            widget.expanded &&
            request == _manuscriptRequest &&
            identical(client, _runtime.player.currentClient) &&
            key == _runtime.player.currentClient.cacheIdentity &&
            trackId == _runtime.player.current?.id;
      }

      try {
        final manuscript = await client.withReadPolicy(
          () {
            AppLog.instance.trace(
              "lib/pages/player_panel.dart::_PlayerPanelState._refreshManuscript.closure#1.closure#2",
            );
            return client.fetchManuscript(
              trackId!,
              albumId: _runtime.player.current?.albumId ?? '',
            );
          },
          rateLimitRetries: 0,
          cancelled: cancelled.future,
        );
        if (current()) {
          setState(() {
            AppLog.instance.trace(
              "lib/pages/player_panel.dart::_PlayerPanelState._refreshManuscript.closure#1.closure#3",
            );

            _manuscript = manuscript;
            _manuscriptLoaded = true;
            // Without a manuscript page 1 disappears; fall back to playback.
            if (manuscript == null && _selectedPage == 1) _selectedPage = 0;
          });
        }
      } catch (error, stack) {
        _recordPlayerPanelError('Manuscript load failed', error, stack);
        if (current()) {
          setState(() {
            AppLog.instance.trace(
              "lib/pages/player_panel.dart::_PlayerPanelState._refreshManuscript.closure#1.closure#4",
            );
            _manuscriptError = error is XmlyException
                ? error.message
                : '文稿读取失败，请重试';
          });
        }
      } finally {
        if (current()) {
          _manuscriptCancelled = null;
          setState(() {
            AppLog.instance.trace(
              "lib/pages/player_panel.dart::_PlayerPanelState._refreshManuscript.closure#1.closure#5",
            );
            _manuscriptLoading = false;
          });
        }
      }
    });
  }

  void _selectPage(int page) {
    AppLog.instance.trace(
      'lib/pages/player_panel.dart::_PlayerPanelState._selectPage',
    );
    if (!_pageOrder.contains(page)) return;
    setState(() {
      AppLog.instance.trace(
        'lib/pages/player_panel.dart::_PlayerPanelState._selectPage.closure#1',
      );
      _selectedPage = page;
    });
    if (_landscapeChromeVisible) _showLandscapeChrome();
    if (_paneCount == 1 && _pages.hasClients && !_changingPaneLayout) {
      final index = _pageOrder.indexOf(page);
      if (MediaQuery.disableAnimationsOf(context)) {
        _pages.jumpToPage(index);
      } else {
        unawaited(
          _pages.animateToPage(
            index,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOutCubic,
          ),
        );
      }
    }
  }

  bool get _hasManuscript {
    AppLog.instance.trace(
      'lib/pages/player_panel.dart::_PlayerPanelState._hasManuscript.get',
    );
    // Three states: unknown (still loading, assume present), present, absent.
    // Without a track there is nothing to read, so the page is not offered.
    if (_runtime.player.current == null) return false;
    return !_manuscriptLoaded || _manuscript != null;
  }

  /// Two panes at most: 0 is now playing, 1 is the manuscript when present.
  ///
  /// Comments and the queue became bottom sheets in this batch, so their page
  /// indexes no longer exist and `_selectPage` can never reach them.
  List<int> get _pageOrder {
    AppLog.instance.trace(
      'lib/pages/player_panel.dart::_PlayerPanelState._pageOrder.get',
    );
    return _hasManuscript ? const [0, 1] : const [0];
  }

  /// Keeps [_selectedPage] inside [_pageOrder].
  ///
  /// The manuscript page disappears when the queue is cleared or the current
  /// track goes away, which shrinks [_pageOrder] to `[0]`. A stale index would
  /// leave every page with `visible == false`; [_PlayerPage] then keeps its
  /// retained child and the pane freezes on the last painted frame. The reset
  /// is deferred because this guard is reached from `build`.
  void _ensureSelectedPage() {
    AppLog.instance.trace(
      'lib/pages/player_panel.dart::_PlayerPanelState._ensureSelectedPage',
    );
    if (_pageOrder.contains(_selectedPage)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      AppLog.instance.trace(
        'lib/pages/player_panel.dart::_PlayerPanelState._ensureSelectedPage.closure#1',
      );
      final order = _pageOrder;
      if (!mounted || order.contains(_selectedPage)) return;
      setState(() {
        AppLog.instance.trace(
          'lib/pages/player_panel.dart::_PlayerPanelState._ensureSelectedPage.closure#1.closure#1',
        );
        _selectedPage = order.first;
      });
      // Keep the pager on a real page: pane 1 may be gone while the controller
      // still sits on the removed index.
      if (_paneCount == 1 && _pages.hasClients && !_changingPaneLayout) {
        final page = _pages.page;
        if (page != null && page.round() > order.length - 1) {
          _pages.jumpToPage(0);
        }
      }
    });
  }

  void _configurePanes(int count) {
    AppLog.instance.trace(
      'lib/pages/player_panel.dart::_PlayerPanelState._configurePanes',
    );
    final panes = _hasManuscript ? count : 1;
    final layout = (panes, _hasManuscript);
    if (panes == _paneCount && _hasManuscript == _configuredManuscript) {
      _pendingPaneLayout = null;
      return;
    }
    if (layout == _pendingPaneLayout) return;
    _pendingPaneLayout = layout;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      AppLog.instance.trace(
        'lib/pages/player_panel.dart::_PlayerPanelState._configurePanes.closure#1',
      );
      if (!mounted || _pendingPaneLayout != layout) return;
      _pendingPaneLayout = null;
      final oldPages = _pages;
      _changingPaneLayout = true;
      setState(() {
        AppLog.instance.trace(
          'lib/pages/player_panel.dart::_PlayerPanelState._configurePanes.closure#1.closure#1',
        );
        _paneCount = panes;
        _configuredManuscript = _hasManuscript;
        _pages = PageController(
          keepPage: false,
          viewportFraction: 1 / panes,
          initialPage: panes == 1
              ? math.max(0, _pageOrder.indexOf(_selectedPage))
              : 0,
        );
      });
      final installedPages = _pages;
      _retiredPages.add(oldPages);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        AppLog.instance.trace(
          'lib/pages/player_panel.dart::_PlayerPanelState._configurePanes.closure#1.closure#2',
        );
        if (mounted && identical(_pages, installedPages)) {
          if (installedPages.hasClients) {
            installedPages.jumpToPage(
              panes == 1 ? math.max(0, _pageOrder.indexOf(_selectedPage)) : 0,
            );
          }
          _changingPaneLayout = false;
        }
        if (_retiredPages.remove(oldPages)) oldPages.dispose();
      });
    });
  }

  void _pageSwiped(int index) {
    AppLog.instance.trace(
      'lib/pages/player_panel.dart::_PlayerPanelState._pageSwiped',
    );
    if (_paneCount != 1 || _changingPaneLayout) return;
    final order = _pageOrder;
    if (index < 0 || index >= order.length) return;
    setState(() {
      AppLog.instance.trace(
        'lib/pages/player_panel.dart::_PlayerPanelState._pageSwiped.closure#1',
      );
      _selectedPage = order[index];
    });
    if (widget.expanded &&
        MediaQuery.orientationOf(context) == Orientation.landscape) {
      _showLandscapeChrome();
    }
  }

  Widget _manuscriptPage(Track? track) {
    AppLog.instance.trace(
      'lib/pages/player_panel.dart::_PlayerPanelState._manuscriptPage',
    );
    if (track == null) return const Center(child: Text('尚未选择声音'));
    final palette = AppPalette.of(context);
    final artist = _trackArtist(track);
    final album = track.album.trim();
    final subtitle = [
      artist,
      album,
    ].where((part) => part.isNotEmpty).join(' · ');
    final Widget body;
    if (_manuscriptLoading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_manuscriptError != null) {
      body = Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _manuscriptError!,
                textAlign: TextAlign.center,
                style: TextStyle(color: palette.textSecondary, height: 1.5),
              ),
              const SizedBox(height: 8),
              PlaybackActionButton(
                onPressed: () {
                  AppLog.instance.trace(
                    'lib/pages/player_panel.dart::_PlayerPanelState._manuscriptPage.closure#1',
                  );
                  unawaited(_refreshManuscript(force: true));
                },
                icon: const Icon(Icons.refresh),
                label: '重试文稿',
              ),
            ],
          ),
        ),
      );
    } else if (_manuscript == null) {
      body = Center(
        child: Text('此声音暂无文稿', style: TextStyle(color: palette.textFaint)),
      );
    } else {
      final manuscript = _manuscript!;
      final player = _runtime.player;
      final epoch = player.playbackEpoch;
      final readerKey = ValueKey((
        _manuscriptClient,
        _manuscriptKey,
        _manuscriptTrackId,
      ));
      body = manuscript.segments.isEmpty
          ? Center(
              child: ManuscriptReader(
                key: readerKey,
                manuscript: manuscript.content,
                showTitle: false,
              ),
            )
          : TimedManuscriptReader(
              key: readerKey,
              manuscript: manuscript,
              position: (player.position * 1000).round(),
              fontSize: _manuscriptFontSize,
              onTogglePlay: () {
                AppLog.instance.trace(
                  'lib/pages/player_panel.dart::_PlayerPanelState._manuscriptPage.closure#3',
                );
                if (player.current?.id != track.id) return;
                unawaited(_playPause());
              },
              onSeek: _busy
                  ? null
                  : (milliseconds) {
                      AppLog.instance.trace(
                        'lib/pages/player_panel.dart::_PlayerPanelState._manuscriptPage.closure#2',
                      );
                      if (player.current?.id != track.id) return;
                      unawaited(
                        _act(() {
                          AppLog.instance.trace(
                            'lib/pages/player_panel.dart::_PlayerPanelState._manuscriptPage.closure#2.closure#1',
                          );
                          return player.seek(
                            milliseconds / 1000,
                            expectedEpoch: epoch,
                          );
                        }),
                      );
                    },
            );
    }
    final cardDecoration = BoxDecoration(
      color: palette.surface.withValues(alpha: .86),
      borderRadius: BorderRadius.circular(24),
      border: Border.all(
        color: palette.hairline.withValues(alpha: .9),
        width: .7,
      ),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withValues(alpha: .05),
          blurRadius: 24,
          offset: const Offset(0, 8),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final landscape = constraints.maxWidth > constraints.maxHeight * 1.15;
        if (landscape) {
          // 横屏：整张阅读卡片在屏幕内水平、垂直居中，四边留白一致；
          // 集名与主播信息叠在卡片顶部渐隐层内，正文朗读行仍对齐屏幕中心。
          return Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: ConstrainedBox(
                // 卡片宽度随窗口自适应放大（上限 1200dp），桌面端不再
                // 固定 780 导致两侧大片空白。
                constraints: BoxConstraints(
                  maxWidth: (constraints.maxWidth * 0.86).clamp(780.0, 1200.0),
                ),
                child: SizedBox.expand(
                  child: DecoratedBox(
                    decoration: cardDecoration,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // 集名与主播信息独立占据顶部区域，正文从其下方开始，
                          // 不再叠加在正文之上，避免滚动时文字与副标题重叠。
                          Padding(
                            padding: const EdgeInsets.fromLTRB(24, 14, 24, 12),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 16.5,
                                    fontWeight: FontWeight.w600,
                                    height: 1.25,
                                    letterSpacing: -.15,
                                    color: palette.textPrimary,
                                  ),
                                ),
                                if (subtitle.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Text(
                                      subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        height: 1.3,
                                        color: palette.textFaint,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          Container(
                            height: .7,
                            color: palette.hairline.withValues(alpha: .8),
                          ),
                          Expanded(
                            child: Stack(
                              children: [
                                Positioned.fill(child: body),
                                Positioned(
                                  right: 12,
                                  bottom: 12,
                                  child: _manuscriptFontControl(),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(28, 2, 28, 14),
                  child: Column(
                    children: [
                      Text(
                        _title,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w600,
                          height: 1.32,
                          letterSpacing: -.2,
                          color: palette.textPrimary,
                        ),
                      ),
                      if (subtitle.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 11.5,
                              height: 1.3,
                              color: palette.textFaint,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                    child: DecoratedBox(
                      decoration: cardDecoration,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(24),
                        child: Stack(
                          children: [
                            Positioned.fill(child: body),
                            Positioned(
                              right: 12,
                              bottom: 12,
                              child: _manuscriptFontControl(),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// 文稿页右下角的字号调节：点击「Aa」展开面板，用 A- / 滑块 / A+ 实时
  /// 调整正文字号，并记住上次的选择；面板不遮挡当前朗读行。
  Widget _manuscriptFontControl() {
    final palette = AppPalette.of(context);
    final level = manuscriptFontLevelIndex(_manuscriptFontSize);
    final levels = kManuscriptFontLevels;
    void step(int delta) {
      final next = (level + delta).clamp(0, levels.length - 1);
      if (next != level) _setManuscriptFontSize(levels[next].size);
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (_fontPanelOpen) ...[
          DecoratedBox(
            decoration: BoxDecoration(
              color: palette.raised.withValues(alpha: .96),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: palette.hairline.withValues(alpha: .9),
                width: .7,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: .06),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _fontStepButton('A-', level > 0 ? () => step(-1) : null),
                  SizedBox(
                    width: 46,
                    height: 36,
                    child: Center(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          levels[level].name,
                          key: const ValueKey('manuscriptFontLevel'),
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            height: 1.1,
                            color: palette.accent,
                          ),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 92,
                    height: 36,
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 2.5,
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 6,
                        ),
                        overlayShape: const RoundSliderOverlayShape(
                          overlayRadius: 14,
                        ),
                        activeTrackColor: palette.accent,
                        inactiveTrackColor: palette.hairline,
                        thumbColor: palette.accent,
                        overlayColor: palette.accent.withValues(alpha: .12),
                      ),
                      child: Slider(
                        key: const ValueKey('manuscriptFontSlider'),
                        value: level.toDouble(),
                        min: 0,
                        max: (levels.length - 1).toDouble(),
                        divisions: levels.length - 1,
                        onChanged: (value) {
                          final next = value.round();
                          if (next != level) {
                            _setManuscriptFontSize(levels[next].size);
                          }
                        },
                      ),
                    ),
                  ),
                  _fontStepButton(
                    'A+',
                    level < levels.length - 1 ? () => step(1) : null,
                  ),
                  _fontResetButton(() {
                    _setManuscriptFontSize(kDefaultManuscriptFontSize);
                  }),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],
        Semantics(
          button: true,
          label: '保持屏幕常亮',
          child: Material(
            color: palette.raised.withValues(alpha: .96),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: BorderSide(
                color: palette.hairline.withValues(alpha: .9),
                width: .7,
              ),
            ),
            elevation: 1.5,
            shadowColor: Colors.black.withValues(alpha: .12),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: const ValueKey('manuscriptWakeToggle'),
              onTap: _toggleWakeLock,
              child: SizedBox(
                width: 40,
                height: 40,
                child: Center(
                  child: Icon(
                    _runtime.keepScreenAwake
                        ? Icons.light_mode
                        : Icons.light_mode_outlined,
                    size: 19,
                    color: _runtime.keepScreenAwake
                        ? palette.accent
                        : palette.textPrimary,
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Semantics(
          button: true,
          label: '调整文稿字号',
          child: Material(
            color: palette.raised.withValues(alpha: .96),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: BorderSide(
                color: palette.hairline.withValues(alpha: .9),
                width: .7,
              ),
            ),
            elevation: 1.5,
            shadowColor: Colors.black.withValues(alpha: .12),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: const ValueKey('manuscriptFontToggle'),
              onTap: () {
                AppLog.instance.trace(
                  "lib/pages/player_panel.dart::_PlayerPanelState._manuscriptFontControl.closure#1",
                );
                setState(() => _fontPanelOpen = !_fontPanelOpen);
              },
              child: SizedBox(
                width: 40,
                height: 40,
                child: Center(
                  child: Text(
                    'Aa',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      height: 1.1,
                      letterSpacing: -.3,
                      color: _fontPanelOpen
                          ? palette.accent
                          : palette.textPrimary,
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

  Widget _fontStepButton(String label, VoidCallback? onTap) {
    final palette = AppPalette.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        height: 36,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5),
          child: Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                height: 1.1,
                color: onTap == null
                    ? palette.textFaint.withValues(alpha: .45)
                    : palette.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _fontResetButton(VoidCallback onTap) {
    final palette = AppPalette.of(context);
    return Tooltip(
      message: '恢复默认字号',
      child: InkWell(
        key: const ValueKey('manuscriptFontReset'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: SizedBox(
          width: 30,
          height: 36,
          child: Center(
            child: Icon(
              Icons.refresh_rounded,
              size: 17,
              color: palette.textSecondary,
            ),
          ),
        ),
      ),
    );
  }

  void _favoriteContextChanged() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._favoriteContextChanged",
    );

    if (!widget.expanded || !mounted) return;
    final client = _runtime.player.currentClient;
    final changed =
        !identical(client, _favoriteClient) ||
        client.cacheIdentity != _favoriteKey ||
        _runtime.player.current?.id != _favoriteTrackId;
    final revised = _libraryRevision != _runtime.libraryRevision;
    _libraryRevision = _runtime.libraryRevision;
    if (changed || (revised && !_favoriteMutating)) {
      unawaited(_refreshFavorite());
      final track = _runtime.player.current;
      if (!changed && track != null) {
        unawaited(_refreshLikeCount(track, force: true));
      }
    }
  }

  bool _favoriteCurrent(
    XmlyClient client,
    String key,
    String trackId,
    int request,
  ) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._favoriteCurrent",
    );
    return mounted &&
        request == _favoriteRequest &&
        identical(client, _runtime.player.currentClient) &&
        key == _runtime.player.currentClient.cacheIdentity &&
        trackId == _runtime.player.current?.id;
  }

  void _likeContextChanged() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._likeContextChanged",
    );
    if (!mounted) return;
    final client = _runtime.player.currentClient;
    if (!identical(client, _likeClient) ||
        client.cacheIdentity != _likeKey ||
        _runtime.player.current?.id != _likeTrackId) {
      _refreshLikes();
    }
  }

  bool _likeContextCurrent(XmlyClient client, String key, String trackId) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._likeContextCurrent",
    );
    return mounted &&
        identical(client, _runtime.player.currentClient) &&
        key == _runtime.player.currentClient.cacheIdentity &&
        trackId == _runtime.player.current?.id;
  }

  bool _likeCurrent(
    XmlyClient client,
    String key,
    String trackId,
    int request,
  ) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._likeCurrent",
    );
    return request == _likeRequest && _likeContextCurrent(client, key, trackId);
  }

  bool _likeCountCurrent(
    XmlyClient client,
    String key,
    String trackId,
    int request,
  ) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._likeCountCurrent",
    );
    return request == _likeCountRequest &&
        _likeContextCurrent(client, key, trackId);
  }

  void _refreshLikes() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._refreshLikes",
    );
    final client = _runtime.player.currentClient,
        key = _runtime.player.currentClient.cacheIdentity;
    final track = _runtime.player.current;
    final sameContext =
        identical(client, _likeClient) &&
        key == _likeKey &&
        track?.id == _likeTrackId;
    if (sameContext && _likeBusy) return;
    _likeRequest++;
    _likeCountRequest++;
    _likeClient = client;
    _likeKey = key;
    _likeTrackId = track?.id;
    setState(() {
      AppLog.instance.trace(
        "lib/pages/player_panel.dart::_PlayerPanelState._refreshLikes.closure#1",
      );
      _likeCount = sameContext ? _likeCount ?? track?.likes : track?.likes;
      if (!sameContext) _favoriteCount = null;
      if (!sameContext) _liked = false;
      _likeBusy = false;
      _likeCountLoading = false;
      _likeError = null;
      _likeCountError = null;
    });
    if (widget.expanded && track != null) unawaited(_refreshLikeCount(track));
  }

  Future<void> _refreshLikeCount(Track track, {bool force = false}) async {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._refreshLikeCount",
    );
    final client = _runtime.player.currentClient,
        key = _runtime.player.currentClient.cacheIdentity;
    if (!_likeContextCurrent(client, key, track.id)) return;
    final request = ++_likeCountRequest;
    setState(() {
      AppLog.instance.trace(
        "lib/pages/player_panel.dart::_PlayerPanelState._refreshLikeCount.closure#1",
      );
      _likeCountLoading = true;
      _likeCountError = null;
    });
    Future<({int? likes, int? favorites})> fetch() async {
      AppLog.instance.trace(
        "lib/pages/player_panel.dart::_PlayerPanelState._refreshLikeCount.fetch",
      );
      if (client.accountAvailable) {
        return XmlyExperience(client).trackCounts(track.id);
      }
      // Anonymous metadata only exposes the thumbs-up count reliably.
      final forced = force || _likeCount == null;
      var value = await client.track(track.id, force: forced);
      if (!forced &&
          value.likes == null &&
          _likeCountCurrent(client, key, track.id, request)) {
        value = await client.track(track.id, force: true);
      }
      return (likes: value.likes, favorites: null);
    }

    try {
      final value = client.accountAvailable
          ? await _runtime.accounts.runWithAccount(client.identity, (admitted) {
              AppLog.instance.trace(
                "lib/pages/player_panel.dart::_PlayerPanelState._refreshLikeCount.closure#2",
              );
              if (!_likeCountCurrent(client, key, track.id, request) ||
                  !identical(admitted, client)) {
                throw const XmlyException('account_changed', '账号已变更，请重试');
              }
              return fetch();
            })
          : await fetch();
      if (_likeCountCurrent(client, key, track.id, request)) {
        setState(() {
          AppLog.instance.trace(
            "lib/pages/player_panel.dart::_PlayerPanelState._refreshLikeCount.closure#3",
          );
          _likeCount = value.likes ?? _likeCount;
          _favoriteCount = value.favorites ?? _favoriteCount;
        });
      }
    } catch (error, stack) {
      _recordPlayerPanelError(
        'Like count failed',
        error,
        stack,
        recoverable: true,
      );
      if (_likeCountCurrent(client, key, track.id, request)) {
        setState(() {
          AppLog.instance.trace(
            "lib/pages/player_panel.dart::_PlayerPanelState._refreshLikeCount.closure#4",
          );
          _likeCountError = error is XmlyException
              ? error.message
              : '数量读取失败，请重试';
        });
      }
    } finally {
      if (_likeCountCurrent(client, key, track.id, request)) {
        setState(() {
          AppLog.instance.trace(
            "lib/pages/player_panel.dart::_PlayerPanelState._refreshLikeCount.closure#5",
          );
          _likeCountLoading = false;
        });
      }
    }
  }

  Future<void> _likeAction(Track track) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._likeAction",
    );
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/pages/player_panel.dart::_PlayerPanelState._likeAction.closure#1",
      );
      final client = _runtime.player.currentClient,
          key = _runtime.player.currentClient.cacheIdentity;
      if (_likeBusy || !_likeContextCurrent(client, key, track.id)) {
        return;
      }
      if (!client.accountAvailable) {
        setState(() {
          AppLog.instance.trace(
            "lib/pages/player_panel.dart::_PlayerPanelState._likeAction.closure#1.closure#1",
          );
          _likeError = '请先登录后点赞声音';
        });
        _promptLogin('登录后才能点赞声音');
        return;
      }
      final request = ++_likeRequest, desired = !_liked;
      _likeCountRequest++;
      var attempted = false;
      setState(() {
        AppLog.instance.trace(
          "lib/pages/player_panel.dart::_PlayerPanelState._likeAction.closure#1.closure#2",
        );
        _likeBusy = true;
        _likeCountLoading = false;
        _likeError = null;
      });
      try {
        await _runtime.accounts.runWithAccount(client.identity, (
          admitted,
        ) async {
          AppLog.instance.trace(
            "lib/pages/player_panel.dart::_PlayerPanelState._likeAction.closure#1.closure#3",
          );
          if (!_likeCurrent(client, key, track.id, request) ||
              !identical(admitted, client)) {
            throw const XmlyException('account_changed', '账号已变更，请重试');
          }
          attempted = true;
          await XmlyExperience(client).setLiked(track, liked: desired);
        });
        if (_likeCurrent(client, key, track.id, request)) {
          setState(() {
            AppLog.instance.trace(
              'lib/pages/player_panel.dart::_PlayerPanelState._likeAction.closure#1.closure#4',
            );
            _liked = desired;
          });
          _toast(desired ? '已点赞' : '已取消点赞');
        }
      } catch (error, stack) {
        _recordPlayerPanelError('Like change failed', error, stack);
        final message = error is XmlyException ? error.message : '点赞操作未完成，请重试';
        _toast(message);
        if (_likeCurrent(client, key, track.id, request)) {
          setState(() {
            AppLog.instance.trace(
              "lib/pages/player_panel.dart::_PlayerPanelState._likeAction.closure#1.closure#5",
            );
            _likeError = message;
          });
        }
      } finally {
        if (_likeCurrent(client, key, track.id, request)) {
          if (attempted) await _refreshLikeCount(track, force: true);
          if (_likeCurrent(client, key, track.id, request)) {
            setState(() {
              AppLog.instance.trace(
                "lib/pages/player_panel.dart::_PlayerPanelState._likeAction.closure#1.closure#6",
              );
              _likeBusy = false;
            });
          }
        }
      }
    });
  }

  Future<void> _refreshFavorite() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._refreshFavorite",
    );
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/pages/player_panel.dart::_PlayerPanelState._refreshFavorite.closure#1",
      );

      final client = _runtime.player.currentClient,
          key = _runtime.player.currentClient.cacheIdentity;
      final track = _runtime.player.current;
      final request = ++_favoriteRequest;
      _favoriteClient = client;
      _favoriteKey = key;
      _favoriteTrackId = track?.id;
      _libraryRevision = _runtime.libraryRevision;
      setState(() {
        AppLog.instance.trace(
          "lib/pages/player_panel.dart::_PlayerPanelState._refreshFavorite.closure#1.closure#1",
        );

        _favorite = null;
        _favoriteError = null;
        _favoriteBusy = track != null && client.accountAvailable;
        _favoriteMutating = false;
      });
      if (track == null || !client.accountAvailable) return;
      try {
        final favorite = await XmlyExperience(client).isFavorite(track.id);
        if (_favoriteCurrent(client, key, track.id, request)) {
          setState(() {
            AppLog.instance.trace(
              "lib/pages/player_panel.dart::_PlayerPanelState._refreshFavorite.closure#1.closure#2",
            );
            _favorite = favorite;
          });
        }
      } catch (error, stack) {
        _recordPlayerPanelError('Favorite status failed', error, stack);
        if (_favoriteCurrent(client, key, track.id, request)) {
          setState(() {
            AppLog.instance.trace(
              "lib/pages/player_panel.dart::_PlayerPanelState._refreshFavorite.closure#1.closure#3",
            );
            _favoriteError = error is XmlyException
                ? error.message
                : '收藏状态读取失败，请重试';
          });
        }
      } finally {
        if (_favoriteCurrent(client, key, track.id, request)) {
          setState(() {
            AppLog.instance.trace(
              "lib/pages/player_panel.dart::_PlayerPanelState._refreshFavorite.closure#1.closure#4",
            );
            _favoriteBusy = false;
          });
        }
      }
    });
  }

  Future<void> _favoriteAction(Track track) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._favoriteAction",
    );
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/pages/player_panel.dart::_PlayerPanelState._favoriteAction.closure#1",
      );

      if (_favoriteBusy || track.id != _runtime.player.current?.id) return;
      final client = _runtime.player.currentClient,
          key = _runtime.player.currentClient.cacheIdentity;
      if (!client.accountAvailable) {
        setState(() {
          AppLog.instance.trace(
            "lib/pages/player_panel.dart::_PlayerPanelState._favoriteAction.closure#1.closure#1",
          );
          _favoriteError = '请先登录后收藏声音';
        });
        _promptLogin('登录后才能收藏声音');
        return;
      }
      final favorite = _favorite;
      if (favorite == null) return _refreshFavorite();
      final request = ++_favoriteRequest, desired = !favorite;
      var attempted = false;
      setState(() {
        AppLog.instance.trace(
          "lib/pages/player_panel.dart::_PlayerPanelState._favoriteAction.closure#1.closure#2",
        );

        _favoriteBusy = true;
        _favoriteMutating = true;
        _favoriteError = null;
      });
      try {
        if (favorite &&
            !await showConfirmationDialog(context, const Text('取消收藏此声音？'))) {
          return;
        }
        if (!_favoriteCurrent(client, key, track.id, request)) return;
        await _runtime.accounts.runWithAccount(client.identity, (
          admitted,
        ) async {
          AppLog.instance.trace(
            "lib/pages/player_panel.dart::_PlayerPanelState._favoriteAction.closure#1.closure#3",
          );

          if (!_favoriteCurrent(client, key, track.id, request) ||
              !identical(admitted, client)) {
            throw const XmlyException('account_changed', '账号已变更，请重试');
          }
          attempted = true;
          await XmlyExperience(client).setFavorite(track, favorite: desired);
        });
        _runtime.libraryChanged();
        if (_favoriteCurrent(client, key, track.id, request)) {
          setState(() {
            AppLog.instance.trace(
              "lib/pages/player_panel.dart::_PlayerPanelState._favoriteAction.closure#1.closure#4",
            );
            _favorite = desired;
          });
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(desired ? '已收藏声音' : '已取消收藏')));
        }
      } catch (error, stack) {
        _recordPlayerPanelError('Favorite change failed', error, stack);
        if (attempted) _runtime.libraryChanged();
        if (!_favoriteCurrent(client, key, track.id, request)) return;
        setState(() {
          AppLog.instance.trace(
            "lib/pages/player_panel.dart::_PlayerPanelState._favoriteAction.closure#1.closure#5",
          );

          _favorite = null;
          _favoriteError = error is XmlyException
              ? error.message
              : '收藏操作未完成，请重试';
        });
        if (attempted) {
          try {
            final value = await XmlyExperience(client).isFavorite(track.id);
            if (_favoriteCurrent(client, key, track.id, request)) {
              setState(() {
                AppLog.instance.trace(
                  "lib/pages/player_panel.dart::_PlayerPanelState._favoriteAction.closure#1.closure#6",
                );
                _favorite = value;
              });
            }
          } catch (error, stack) {
            _recordPlayerPanelError(
              'Favorite reconciliation failed',
              error,
              stack,
              recoverable: true,
            );
            // Do not infer an outcome or replay an uncertain mutation.
          }
        }
      } finally {
        if (_favoriteCurrent(client, key, track.id, request)) {
          if (attempted) await _refreshLikeCount(track, force: true);
        }
        if (_favoriteCurrent(client, key, track.id, request)) {
          setState(() {
            AppLog.instance.trace(
              "lib/pages/player_panel.dart::_PlayerPanelState._favoriteAction.closure#1.closure#7",
            );

            _favoriteBusy = false;
            _favoriteMutating = false;
          });
        }
      }
    });
  }

  String get _favoriteLabel {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._favoriteLabel.get",
    );
    return _favoriteBusy
        ? '正在读取收藏状态'
        : !_runtime.player.currentClient.accountAvailable
        ? '收藏（需登录）'
        : _favorite == null
        ? '重试收藏状态'
        : _favorite!
        ? '取消收藏'
        : '收藏';
  }

  Future<void> _act(Future<void> Function() command) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._act",
    );
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/pages/player_panel.dart::_PlayerPanelState._act.closure#1",
      );

      if (_busy || _cancelling) return;
      setState(() {
        AppLog.instance.trace(
          "lib/pages/player_panel.dart::_PlayerPanelState._act.closure#1.closure#1",
        );

        _busy = true;
        _error = null;
      });
      try {
        await command();
      } on XmlyException catch (error, stack) {
        _recordPlayerPanelError('Player command failed', error, stack);
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/player_panel.dart::_PlayerPanelState._act.closure#1.closure#2",
            );
            _error = error.message;
          });
      } catch (error, stack) {
        _recordPlayerPanelError('Player command failed', error, stack);
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/player_panel.dart::_PlayerPanelState._act.closure#1.closure#3",
            );
            _error = '操作未完成，请重试';
          });
      } finally {
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/player_panel.dart::_PlayerPanelState._act.closure#1.closure#4",
            );
            _busy = false;
          });
      }
    });
  }

  Future<void> _playPause() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._playPause",
    );
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/pages/player_panel.dart::_PlayerPanelState._playPause.closure#1",
      );

      final player = _runtime.player;
      if (player.current == null || _cancelling) return;
      if (!player.loading && !(_busy && player.playing)) {
        return _act(player.playing ? player.pause : player.resume);
      }
      // Only cancellation may pass a command awaiting catalogue or audio.
      // Keep its busy gate intact until that original command has settled.
      setState(() {
        AppLog.instance.trace(
          "lib/pages/player_panel.dart::_PlayerPanelState._playPause.closure#1.closure#1",
        );

        _cancelling = true;
        _error = null;
      });
      try {
        await player.pause();
      } on XmlyException catch (error, stack) {
        _recordPlayerPanelError('Player pause failed', error, stack);
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/player_panel.dart::_PlayerPanelState._playPause.closure#1.closure#2",
            );
            _error = error.message;
          });
      } catch (error, stack) {
        _recordPlayerPanelError('Player pause failed', error, stack);
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/player_panel.dart::_PlayerPanelState._playPause.closure#1.closure#3",
            );
            _error = '操作未完成，请重试';
          });
      } finally {
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/player_panel.dart::_PlayerPanelState._playPause.closure#1.closure#4",
            );
            _cancelling = false;
          });
      }
    });
  }

  void _expand() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._expand",
    );
    _navigator.push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: PlayerPanel.routeName),
        builder: (_) {
          AppLog.instance.trace(
            "lib/pages/player_panel.dart::_PlayerPanelState._expand.closure#1",
          );
          return PlayerPanel(runtime: _runtime, expanded: true);
        },
      ),
    );
  }

  void _settings() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._settings",
    );

    final track = _runtime.player.current;
    showQuickPlaybackSettings(
      _navigator.context,
      _runtime,
      albumId: track?.albumId.isNotEmpty == true ? track!.albumId : null,
      albumTitle: track?.album,
    );
  }

  void _skipSegments() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._skipSegments",
    );
    showSkipSegmentsSettings(_navigator.context, _runtime);
  }

  void _openAlbum(String albumId) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._openAlbum",
    );

    if (albumId.isEmpty) return;
    showLocalPanel<void>(
      context: _navigator.context,
      title: '专辑详情',
      width: 660,
      height: 760,
      showHeader: false,
      builder: (_) {
        AppLog.instance.trace(
          "lib/pages/player_panel.dart::_PlayerPanelState._openAlbum.closure#1",
        );
        return AlbumPageView(
          runtime: _runtime,
          albumId: albumId,
          accountIdentity: _runtime.player.libraryIdentity,
          inPanel: true,
        );
      },
    );
  }

  /// Queue sheet, shared by the dock, the info row and the player menu.
  ///
  /// The panel owns a ScrollController, so the sheet must not hand it the host
  /// page's primary controller.
  ///
  /// 进行中的列表面板会话：再次点击“列表”按钮时等同于点右上角叉号收起。
  Future<void>? _queuePanel;

  void _queue() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._queue",
    );
    if (_queuePanel != null) {
      AppLog.instance.trace(
        "lib/pages/player_panel.dart::_PlayerPanelState._queue.toggle",
      );
      // 面板是模态的，期间根导航器栈顶必然是它本身，直接 pop 收起。
      _navigator.pop();
      return;
    }
    final panel = showLocalPanel<void>(
      context: _navigator.context,
      title: '播放列表',
      width: 560,
      height: 760,
      builder: (_) {
        AppLog.instance.trace(
          'lib/pages/player_panel.dart::_PlayerPanelState._queue.closure#1',
        );
        return PrimaryScrollController.none(
          child: PlayerQueuePanel(
            key: ValueKey(_runtime.player),
            runtime: _runtime,
          ),
        );
      },
    );
    _queuePanel = panel;
    unawaited(
      panel.whenComplete(() {
        _queuePanel = null;
      }),
    );
  }

  /// Comments sheet; replaces the former 评论 tab.
  void _comments() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._comments",
    );
    final track = _runtime.player.current;
    if (track == null) return;
    showLocalPanel<void>(
      context: _navigator.context,
      title: '评论',
      width: 560,
      height: 760,
      builder: (_) {
        AppLog.instance.trace(
          "lib/pages/player_panel.dart::_PlayerPanelState._comments.closure#1",
        );
        return PrimaryScrollController.none(
          child: TrackCommentsPanel(
            key: ValueKey((_runtime, track.id)),
            runtime: _runtime,
            track: track,
          ),
        );
      },
    );
  }

  Widget _button(
    String label,
    IconData icon,
    Future<void> Function()? command, {
    double size = 56,
    double iconSize = 24,
    String? tooltip,
  }) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._button",
    );
    return PlaybackActionButton(
      label: label,
      showLabel: false,
      tooltip: tooltip,
      size: size,
      onPressed: _busy || _cancelling || command == null
          ? null
          : () {
              AppLog.instance.trace(
                "lib/pages/player_panel.dart::_PlayerPanelState._button.closure#1",
              );
              _act(command);
            },
      icon: Icon(icon, size: iconSize),
    );
  }

  String get _title {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._title.get",
    );
    final track = _runtime.player.current;
    return track == null
        ? '尚未选择声音'
        : track.title.isEmpty
        ? track.id
        : track.title;
  }

  String _trackArtist(Track? track) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._trackArtist",
    );
    final album = _creatorAlbum?.id == track?.albumId ? _creatorAlbum : null;
    final anchor = album?.artist.trim() ?? '';
    if (anchor.isNotEmpty) return anchor;
    return track?.artist.trim() ?? '';
  }

  double get _durationValue {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._durationValue.get",
    );
    final value = _runtime.player.duration;
    return value.isFinite && value > 0 ? value : 0;
  }

  double get _positionValue {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._positionValue.get",
    );
    final player = _runtime.player;
    final candidate =
        (_dragEpoch == player.playbackEpoch ? _dragPosition : null) ??
        player.position;
    return candidate.clamp(0.0, _durationValue).toDouble();
  }

  Widget _cover(
    String? url,
    double size, {
    double radius = AppMetric.radiusCover,
  }) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._cover",
    );
    final palette = AppPalette.of(context);
    final fallback = ColoredBox(
      color: palette.sunken,
      child: Center(
        child: Icon(
          Icons.headphones_rounded,
          size: size * .32,
          color: palette.textFaint,
        ),
      ),
    );
    final dpr = MediaQuery.maybeOf(context)?.devicePixelRatio ?? 2.0;
    final px = (size * dpr).round().clamp(32, 1024);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: SizedBox.square(
          dimension: size,
          child: url == null || url.isEmpty
              ? fallback
              : Stack(
                  fit: StackFit.expand,
                  children: [
                    Image(
                      image: ResizeImage(
                        LoggedNetworkImage(url),
                        width: px,
                        height: px,
                        allowUpscaling: false,
                      ),
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      errorBuilder: (_, _, _) {
                        AppLog.instance.trace(
                          "lib/pages/player_panel.dart::_PlayerPanelState._cover.closure#1",
                        );
                        return fallback;
                      },
                    ),
                    if (dark)
                      IgnorePointer(
                        child: ColoredBox(
                          color: Colors.black.withValues(
                            alpha: size >= 120 ? .12 : .09,
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      ),
    );
  }

  /// Cover art that can be shared with the dock thumbnail.
  ///
  /// The dock lives outside the Navigator, so the flight only materialises when
  /// both ends sit in the same navigator subtree. The 240 ms entrance below
  /// keeps the reveal consistent on phones where the dock is not a route.
  Widget _heroCover(
    String? url,
    double size, {
    double radius = 16,
    bool interactive = false,
  }) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._heroCover",
    );
    final art = _CoverReveal(child: _cover(url, size, radius: radius));
    final Widget revealed =
        ModalRoute.of(context) == null ||
            MediaQuery.disableAnimationsOf(context)
        ? art
        : Hero(tag: _coverHeroTag, transitionOnUserGestures: true, child: art);
    if (!interactive) return revealed;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onDoubleTap: () {
        AppLog.instance.trace(
          "lib/pages/player_panel.dart::_PlayerPanelState._heroCover.closure#1",
        );
        unawaited(_playPause());
      },
      child: revealed,
    );
  }

  PreferredSizeWidget _topBar({bool landscape = false}) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._topBar",
    );
    final dark = Theme.of(context).brightness == Brightness.dark;
    final palette = AppPalette.of(context);
    final barHeight = landscape ? 46.0 : AppMetric.topBarHeight;
    // 顶栏不再放返回箭头和「正在播放」，改为居中的「播放 / 文稿」切换，
    // 右侧保留「更多」；整条顶栏透明，与封面背景融合。
    return AppTopBar(
      title: '',
      backgroundColor: Colors.transparent,
      systemOverlayStyle: dark
          ? SystemUiOverlayStyle.light
          : SystemUiOverlayStyle.dark,
      toolbarHeight: barHeight,
      automaticallyImplyLeading: false,
      centerTitle: false,
      titleWidget: SizedBox(
        width: double.infinity,
        height: barHeight,
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (_desktopKeyboard)
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                child: Center(
                  child: IconButton(
                    tooltip: '返回',
                    onPressed: _leavePlayer,
                    icon: Icon(
                      Icons.arrow_back_ios_new_rounded,
                      size: 19,
                      color: palette.textPrimary,
                    ),
                  ),
                ),
              ),
            Center(child: _playerTabs()),
            Positioned(
              right: 0,
              top: 0,
              bottom: 0,
              child: Center(child: _moreButton()),
            ),
          ],
        ),
      ),
      actions: const [],
    );
  }

  /// 顶栏居中的「播放 / 文稿」切换。点击文字切换页面，页面本身也支持左右
  /// 滑动切换；没有文稿时「文稿」保持置灰，点击给出提示。
  Widget _playerTabs() {
    final palette = AppPalette.of(context);
    final manuscriptReady = _hasManuscript;
    final playingActive = _selectedPage == 0;

    Widget tab({
      required String label,
      required bool selected,
      required VoidCallback onTap,
      bool enabled = true,
    }) {
      final color = !enabled
          ? palette.textFaint.withValues(alpha: .38)
          : selected
          ? palette.textPrimary
          : palette.textFaint;
      return Semantics(
        button: true,
        selected: selected,
        enabled: enabled,
        child: InkResponse(
          onTap: onTap,
          radius: 28,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    height: 1.2,
                    letterSpacing: .3,
                    color: color,
                  ),
                  child: Text(label),
                ),
                const SizedBox(height: 5),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  width: selected ? 18 : 0,
                  height: 3,
                  decoration: BoxDecoration(
                    color: palette.accent,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        tab(label: '播放', selected: playingActive, onTap: () => _selectPage(0)),
        const SizedBox(width: 8),
        tab(
          label: '文稿',
          selected: !playingActive,
          enabled: manuscriptReady,
          onTap: () {
            if (!manuscriptReady) {
              _toast('当前声音暂无文稿');
              return;
            }
            _selectPage(1);
          },
        ),
      ],
    );
  }

  /// 顶部右侧收藏心。v7 `.pinfo .l1` 的图形是 34，但命中区必须给到 44：
  /// 之前只包了一个没有水波的 34dp 图标，边界又贴着标题，用户的感觉就是
  /// “要点两次才收藏上”。现在整块 44×44 都是命中区，而且每次点击都有反馈。
  Widget _favoriteTopAction(Track? track) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._favoriteTopAction",
    );
    final palette = AppPalette.of(context);
    final loaded = _favorite;
    final Widget icon = AppIcon(
      'i-heart',
      size: 20,
      color: loaded == true ? palette.accent : palette.textFaint,
    );
    final unavailable = _favoriteError != null;
    return Semantics(
      button: true,
      label: _favoriteLabel,
      child: SizedBox(
        width: 44,
        height: 44,
        child: Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkResponse(
            key: const ValueKey('playerFavorite'),
            radius: 22,
            containedInkWell: true,
            onTap: track == null
                ? null
                : () {
                    AppLog.instance.trace(
                      "lib/pages/player_panel.dart::_PlayerPanelState._favoriteTopAction.closure#1",
                    );
                    if (_favoriteBusy) {
                      _toast('收藏处理中，请稍候');
                      return;
                    }
                    if (unavailable) {
                      _showFavoriteIssue();
                      return;
                    }
                    if (!_runtime.player.currentClient.accountAvailable) {
                      _promptLogin('登录后才能收藏声音');
                      return;
                    }
                    if (loaded == null) {
                      _toast('正在读取收藏状态，请稍候');
                      unawaited(_refreshFavorite());
                      return;
                    }
                    unawaited(_favoriteAction(track));
                  },
            child: Center(
              child: unavailable
                  ? Badge(
                      smallSize: 6,
                      backgroundColor: palette.hairlineStrong,
                      child: icon,
                    )
                  : icon,
            ),
          ),
        ),
      ),
    );
  }

  void _toast(String message, {String? actionLabel, VoidCallback? onAction}) {
    AppToast.show(
      context,
      message,
      actionLabel: actionLabel,
      onAction: onAction,
    );
  }

  void _promptLogin(String reason) {
    _toast(reason, actionLabel: '去登录', onAction: _openAccount);
  }

  void _openAccount() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._openAccount",
    );
    final runtime = _runtime;
    _navigator.push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: 'account'),
        builder: (_) => Scaffold(
          appBar: const AppTopBar(title: '账号'),
          body: SafeArea(
            child: AccountPage(
              storage: runtime.storage,
              accounts: runtime.accounts,
              onChanged: runtime.changed,
              updates: runtime,
              queryQuota: runtime.ledger.queryQuota,
            ),
          ),
        ),
      ),
    );
  }

  void _showFavoriteIssue() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._showFavoriteIssue",
    );
    showLocalPanel<void>(
      context: _navigator.context,
      title: '收藏状态',
      width: 420,
      height: 260,
      builder: (context) {
        AppLog.instance.trace(
          "lib/pages/player_panel.dart::_PlayerPanelState._showFavoriteIssue.closure#1",
        );
        final palette = AppPalette.of(context);
        return Padding(
          padding: const EdgeInsets.all(AppMetric.pageHorizontal),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text('收藏状态暂不可用', style: AppType.sectionTitle(palette)),
              const SizedBox(height: AppMetric.titleToContent),
              Text(
                _favoriteError ?? '收藏状态读取失败，请重试',
                textAlign: TextAlign.center,
                style: AppType.listSubtitle(palette),
              ),
              const SizedBox(height: AppMetric.sectionGap),
              FilledButton(
                onPressed: _favoriteBusy
                    ? null
                    : () {
                        AppLog.instance.trace(
                          "lib/pages/player_panel.dart::_PlayerPanelState._showFavoriteIssue.closure#1.closure#1",
                        );
                        unawaited(_refreshFavorite());
                        Navigator.of(context).maybePop();
                      },
                child: const Text('重试'),
              ),
            ],
          ),
        );
      },
    );
  }

  PopupMenuItem<String> _menuItem(
    String value,
    IconData icon,
    String label, {
    bool enabled = true,
  }) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._menuItem",
    );
    final palette = AppPalette.of(context);
    return PopupMenuItem<String>(
      value: value,
      enabled: enabled,
      height: AppMetric.touchTarget,
      child: Row(
        children: [
          Icon(
            icon,
            size: 18,
            color: enabled ? palette.textSecondary : palette.textFaint,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppType.listTitle(palette).copyWith(
                color: enabled ? palette.textPrimary : palette.textFaint,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _moreButton() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._moreButton",
    );
    final palette = AppPalette.of(context);
    final player = _runtime.player;
    final track = player.current;
    final artist = _trackArtist(track);
    final hasTrack = track != null;
    return SizedBox(
      width: AppMetric.touchTarget,
      child: PopupMenuButton<String>(
        tooltip: '更多',
        icon: AppIcon('i-more', size: 20, color: palette.textPrimary),
        onSelected: (value) {
          AppLog.instance.trace(
            "lib/pages/player_panel.dart::_PlayerPanelState._moreButton.closure#1",
          );
          if (value.startsWith('quick:')) {
            final name = value.substring('quick:'.length);
            for (final action in PlayerQuickAction.values) {
              if (action.name == name) {
                _runQuickAction(action, track);
                break;
              }
            }
            return;
          }
          if (value == 'editShortcuts') {
            showPlayerShortcutSettings(_navigator.context, _runtime);
          }
          if (value == 'leavePlayer') _leavePlayer();
        },
        itemBuilder: (context) {
          AppLog.instance.trace(
            "lib/pages/player_panel.dart::_PlayerPanelState._moreButton.closure#2",
          );
          // 已经放进播放页快捷栏的功能不再在「更多」里重复出现；
          // 「编辑快捷按钮」里仍然列出全部功能供勾选。
          final pinned = playerQuickActions(_runtime).toSet();
          return [
            for (final action in PlayerQuickAction.values)
              if (!pinned.contains(action))
                _menuItem(
                  'quick:${action.name}',
                  action.icon,
                  action.label,
                  enabled: switch (action) {
                    PlayerQuickAction.bookmark ||
                    PlayerQuickAction.like ||
                    PlayerQuickAction.download ||
                    PlayerQuickAction.comments => hasTrack,
                    PlayerQuickAction.album =>
                      track != null && track.albumId.isNotEmpty,
                    PlayerQuickAction.anchor =>
                      track != null && artist.isNotEmpty,
                    _ => true,
                  },
                ),
            _menuItem('editShortcuts', Icons.tune_rounded, '编辑快捷按钮'),
            if (_desktopKeyboard)
              _menuItem(
                'leavePlayer',
                Icons.keyboard_arrow_down_rounded,
                '收起播放页',
              ),
          ];
        },
      ),
    );
  }

  Future<void> _bookmark(Track? track) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._bookmark",
    );
    final player = _runtime.player;
    if (track == null || _busy || _cancelling) return Future<void>.value();
    return _act(() async {
      AppLog.instance.trace(
        "lib/pages/player_panel.dart::_PlayerPanelState._bookmark.closure#1",
      );
      final savedPosition = player.position;
      await player.bookmark();
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已添加书签 · ${playbackTime(savedPosition)}')),
      );
    });
  }

  void _openAnchor(Track track, String artist) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._openAnchor",
    );
    final runtime = _runtime;
    final accountIdentity = runtime.player.libraryIdentity;
    final album = _creatorAlbum?.id == track.albumId ? _creatorAlbum : null;
    _navigator.push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: AnchorPage.routeName),
        builder: (_) {
          AppLog.instance.trace(
            "lib/pages/player_panel.dart::_PlayerPanelState._openAnchor.closure#1",
          );
          return AnchorPage(
            runtime: runtime,
            uid: album?.anchorUid,
            trackId: track.id,
            initialName: artist,
            accountIdentity: accountIdentity,
          );
        },
      ),
    );
  }

  Widget _infoBlock({bool compact = false}) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._infoBlock",
    );
    final palette = AppPalette.of(context);
    final player = _runtime.player;
    final track = player.current;
    final artist = _trackArtist(track);
    final album = track?.album.trim() ?? '';
    final message = _error ?? player.error ?? player.warning;
    final headline = track == null ? '尚未选择声音' : _title;
    final duration = track == null || track.duration <= 0
        ? ''
        : playbackTime(track.duration);
    final subtitle = [
      if (artist.isNotEmpty) artist,
      if (album.isNotEmpty) album,
      if (duration.isNotEmpty) duration,
    ].join(' · ');
    // v7 `.pinfo{padding:0 20px}`。
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // v7 `.pinfo .l1`：标题 18/600 左对齐 + 右侧 34×34 心形。
          // 收藏按钮的 44dp 命中区与标题区域部分重叠，只按图标实际占位预留
          // 36dp，避免标题右侧白白少掉近一个字的宽度而提前换行。
          Stack(
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 36),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      headline,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: compact ? 17 : 19,
                        fontWeight: FontWeight.w600,
                        height: compact ? 1.3 : 1.35,
                        letterSpacing: -.2,
                        color: palette.textPrimary,
                      ),
                    ),
                    if (subtitle.isNotEmpty)
                      Padding(
                        // v7 `.pinfo .s{margin-top:5px;font-size:10.5}`。
                        padding: EdgeInsets.only(top: compact ? 3 : 5),
                        child: Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: compact ? 10.5 : 11.5,
                            height: 1.4,
                            color: palette.textFaint,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Positioned(top: -6, right: 0, child: _favoriteTopAction(track)),
            ],
          ),
          if (message != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                message,
                key: const ValueKey('playerMessage'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.35,
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _seekSlider({bool dock = false}) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._seekSlider",
    );
    final palette = AppPalette.of(context);
    final player = _runtime.player;
    final track = player.current;
    final epoch = player.playbackEpoch;
    final max = _durationValue;
    final position = _positionValue;
    final enabled = track != null && max > 0 && !_busy;
    // A track change can remount this slider while a popup excludes the dock's
    // semantics. Keep its value-indicator portal in that subtree.
    final slider = Overlay.wrap(
      alwaysSizeToContent: true,
      clipBehavior: Clip.none,
      child: SliderTheme(
        data: SliderTheme.of(context).copyWith(
          trackHeight: dock ? 2 : 4,
          // v7 第08屏：进度用墨黑，只有“当前播放/波形”用朱砂。
          activeTrackColor: palette.textPrimary,
          inactiveTrackColor: palette.hairlineStrong,
          thumbColor: palette.surface,
          disabledActiveTrackColor: palette.textFaint,
          disabledInactiveTrackColor: palette.hairlineStrong,
          thumbShape: _RingThumbShape(
            fill: palette.surface,
            stroke: palette.textPrimary,
          ),
          overlayShape: RoundSliderOverlayShape(overlayRadius: dock ? 14 : 16),
          overlayColor: palette.textPrimary.withValues(alpha: .10),
          trackShape: const RoundedRectSliderTrackShape(),
          showValueIndicator: ShowValueIndicator.onlyForDiscrete,
        ),
        child: KeyedSubtree(
          key: ValueKey((player, epoch, dock)),
          child: Slider(
            key: dock ? const ValueKey('dockSeekSlider') : null,
            padding: EdgeInsets.zero,
            value: position,
            max: max > 0 ? max : 1,
            label: playbackTime(position),
            semanticFormatterCallback: playbackTime,
            onChangeStart: enabled
                ? (_) {
                    AppLog.instance.trace(
                      "lib/pages/player_panel.dart::_PlayerPanelState._seekSlider.closure#1",
                    );
                    _dragEpoch = epoch;
                  }
                : null,
            onChanged: enabled
                ? (value) {
                    AppLog.instance.trace(
                      "lib/pages/player_panel.dart::_PlayerPanelState._seekSlider.closure#2",
                    );
                    if (_dragEpoch == epoch && player.playbackEpoch == epoch) {
                      setState(() {
                        AppLog.instance.trace(
                          "lib/pages/player_panel.dart::_PlayerPanelState._seekSlider.closure#2.closure#1",
                        );
                        _dragPosition = value;
                      });
                    }
                  }
                : null,
            onChangeEnd: enabled
                ? (value) async {
                    AppLog.instance.trace(
                      "lib/pages/player_panel.dart::_PlayerPanelState._seekSlider.closure#3",
                    );
                    final selectedEpoch = _dragEpoch;
                    setState(() {
                      AppLog.instance.trace(
                        "lib/pages/player_panel.dart::_PlayerPanelState._seekSlider.closure#3.closure#1",
                      );
                      _dragPosition = null;
                      _dragEpoch = null;
                    });
                    if (selectedEpoch != epoch ||
                        player.playbackEpoch != epoch) {
                      return;
                    }
                    await _act(() {
                      AppLog.instance.trace(
                        "lib/pages/player_panel.dart::_PlayerPanelState._seekSlider.closure#3.closure#2",
                      );
                      return player.seek(value, expectedEpoch: epoch);
                    });
                  }
                : null,
          ),
        ),
      ),
    );
    // A bounded-height Row makes the dock slider consume the row height.
    return dock
        ? SizedBox(height: kMinInteractiveDimension, child: slider)
        : slider;
  }

  Widget _progressRow({bool compact = false}) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._progressRow",
    );
    final palette = AppPalette.of(context);
    // v7 `.seek{padding:0 22px}` + `.seek .tm{margin-top:8px;font-size:9.5}`：
    // 进度条在上，时间在下方两端，而不是夹在条的两侧。
    return Padding(
      padding: EdgeInsets.fromLTRB(22, compact ? 12 : 10, 22, 0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(height: 24, child: Center(child: _seekSlider())),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: [
                Text(
                  playbackTime(_positionValue),
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(
                    fontSize: 9.5,
                    height: 1.2,
                    color: palette.textFaint,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const Spacer(),
                Text(
                  // 右侧是剩余时间（倒计时），不是总时长。
                  '-${playbackTime((_durationValue - _positionValue).clamp(0.0, _durationValue))}',
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(
                    fontSize: 9.5,
                    height: 1.2,
                    color: palette.textFaint,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _transportButton({
    required String label,
    required Widget icon,
    required VoidCallback? onPressed,
    double size = 48,
  }) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._transportButton",
    );
    return Tooltip(
      message: label,
      child: SizedBox.square(
        dimension: size,
        child: IconButton(
          onPressed: onPressed,
          padding: EdgeInsets.zero,
          constraints: BoxConstraints.tightFor(width: size, height: size),
          icon: icon,
        ),
      ),
    );
  }

  Widget _transportPrimary(Track? track) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._transportPrimary",
    );
    final palette = AppPalette.of(context);
    final player = _runtime.player;
    final canPause = player.playing || player.loading;
    final label = player.loading
        ? '取消加载'
        : canPause
        ? '暂停'
        : '播放';
    final busy = player.loading || player.buffering || _busy || _cancelling;
    final VoidCallback? onPressed =
        track == null || _cancelling || (_busy && !canPause)
        ? null
        : () {
            AppLog.instance.trace(
              "lib/pages/player_panel.dart::_PlayerPanelState._transportPrimary.closure#1",
            );
            unawaited(_playPause());
          };
    final foreground = onPressed == null ? palette.textFaint : palette.onAccent;
    return Tooltip(
      message: _keyHint(label, '空格'),
      child: Semantics(
        button: true,
        enabled: onPressed != null,
        label: label,
        child: SizedBox.square(
          dimension: 58,
          child: Material(
            key: const ValueKey('playerPlayPause'),
            // v7 `.k5 .play`：58dp 墨黑圆盘，白图标，非朱砂。
            color: onPressed == null ? palette.sunken : palette.textPrimary,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onPressed,
              child: Center(
                child: busy
                    ? SizedBox.square(
                        dimension: 24,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: foreground,
                        ),
                      )
                    : AppIcon(
                        canPause ? 'i-pause' : 'i-play',
                        size: 24,
                        color: foreground,
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _transportRow(Track? track, {bool compact = false}) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._transportRow",
    );
    final player = _runtime.player;
    final blocked = _busy || _cancelling;
    final palette = AppPalette.of(context);
    final back = player.effectiveSettings.seekBackwardSeconds;
    final forward = player.effectiveSettings.seekForwardSeconds;
    return SizedBox(
      height: compact ? 62 : 72,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            _transportButton(
              label: '上一集',
              icon: AppIcon(
                'i-prev',
                size: 24,
                color: (track == null || blocked)
                    ? palette.textFaint
                    : palette.textPrimary,
              ),
              onPressed: track == null || blocked
                  ? null
                  : () {
                      AppLog.instance.trace(
                        "lib/pages/player_panel.dart::_PlayerPanelState._transportRow.closure#1",
                      );
                      unawaited(_act(player.previous));
                    },
              size: 48,
            ),
            _skipButton(
              label: '快退 $back 秒',
              iconName: 'i-replay',
              seconds: back,
              onPressed: track == null || blocked
                  ? null
                  : () {
                      AppLog.instance.trace(
                        "lib/pages/player_panel.dart::_PlayerPanelState._transportRow.closure#2",
                      );
                      unawaited(_act(player.seekBackward));
                    },
            ),
            _transportPrimary(track),
            _skipButton(
              label: '快进 $forward 秒',
              iconName: 'i-forward',
              seconds: forward,
              onPressed: track == null || blocked
                  ? null
                  : () {
                      AppLog.instance.trace(
                        "lib/pages/player_panel.dart::_PlayerPanelState._transportRow.closure#3",
                      );
                      unawaited(_act(player.seekForward));
                    },
            ),
            _transportButton(
              label: '下一集',
              icon: AppIcon(
                'i-next',
                size: 24,
                color: (track == null || blocked)
                    ? palette.textFaint
                    : palette.textPrimary,
              ),
              onPressed: track == null || blocked
                  ? null
                  : () {
                      AppLog.instance.trace(
                        "lib/pages/player_panel.dart::_PlayerPanelState._transportRow.closure#4",
                      );
                      unawaited(_act(player.next));
                    },
              size: 56,
            ),
          ],
        ),
      ),
    );
  }

  /// 56dp skip key with the second count set inside the circular arrow.
  Widget _skipButton({
    required String label,
    required String iconName,
    required int seconds,
    required VoidCallback? onPressed,
  }) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._skipButton",
    );
    final palette = AppPalette.of(context);
    final color = onPressed == null ? palette.textFaint : palette.textPrimary;
    // v7 `.k5 .k .n`：数字 7px/700，压在圆弧正中。
    // 系统字号被放大时（Android 字体大小 1.3×/1.5×）这个 7px 会跟着放大，
    // 直接把圆弧撑破——格内数字锁定在 1 倍，保证永远落在圈里。
    final digits = MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1,
      minScaleFactor: 1,
      child: Text(
        '$seconds',
        style: TextStyle(
          fontSize: 7,
          height: 1,
          fontWeight: FontWeight.w700,
          letterSpacing: -.1,
          color: color,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
    return Semantics(
      button: true,
      enabled: onPressed != null,
      label: label,
      child: Tooltip(
        message: label,
        child: SizedBox.square(
          dimension: 56,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onPressed,
            child: Stack(
              alignment: Alignment.center,
              children: [
                _SeekGlyph(
                  forward: iconName == 'i-forward',
                  color: color,
                  size: 28,
                ),
                Padding(padding: const EdgeInsets.only(top: 1), child: digits),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _sleepLabel() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._sleepLabel",
    );
    final player = _runtime.player;
    final sleep = player.policy.sleepRequest;
    if (sleep == null) return '定时';
    final remaining = player.sleepRemaining;
    if (remaining != null) {
      return playbackTime(remaining.inSeconds.toDouble());
    }
    return sleep.mode == SleepMode.endOfTrack ? '按集' : '定时';
  }

  Widget _toolPanel(Track? track, {bool compact = false}) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._toolPanel",
    );
    // 已选的快捷按钮始终全部展示（包括暂时没有文稿的声音，点击时再提示），
    // 避免用户刚添加的按钮回到播放页却“消失”。
    final shortcuts = playerQuickActions(_runtime);
    if (shortcuts.isEmpty) return const SizedBox.shrink();

    // 1-4 项排一行；5-8 项排两行，两行数量尽量均衡（3+2、3+3、4+3、4+4），
    // 每行居中，单个按钮宽度固定，不随数量拉伸。
    final firstRowCount = shortcuts.length <= 4
        ? shortcuts.length
        : (shortcuts.length + 1) ~/ 2;
    final rows = <List<PlayerQuickAction>>[
      shortcuts.sublist(0, firstRowCount),
      if (firstRowCount < shortcuts.length) shortcuts.sublist(firstRowCount),
    ];
    final twoRows = rows.length > 1;
    final cellHeight = compact
        ? (twoRows ? 48.0 : 52.0)
        : (twoRows ? 56.0 : 64.0);
    return Padding(
      padding: EdgeInsets.fromLTRB(12, compact ? 2 : 4, 12, 0),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final cellWidth = math.min(88.0, (constraints.maxWidth - 8) / 4);
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var r = 0; r < rows.length; r++) ...[
                if (r > 0) SizedBox(height: compact ? 0 : 2),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (final action in rows[r])
                      SizedBox(
                        width: cellWidth,
                        height: cellHeight,
                        child: KeyedSubtree(
                          key: ValueKey('quickAction:${action.name}'),
                          child: _quickActionButton(action, track, cellHeight),
                        ),
                      ),
                  ],
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _quickActionButton(
    PlayerQuickAction action,
    Track? track,
    double height,
  ) {
    final palette = AppPalette.of(context);
    final player = _runtime.player;
    final sleep = player.policy.sleepRequest;
    final blocked = _busy || _cancelling;
    final sleepLabel = _sleepLabel();

    switch (action) {
      case PlayerQuickAction.speed:
        return PlaybackSpeedControl(
          key: ValueKey(('speed', track?.id)),
          runtime: _runtime,
          albumId: track?.albumId.isNotEmpty == true ? track!.albumId : null,
          size: height,
          width: double.infinity,
          height: height,
          toolMode: true,
        );
      case PlayerQuickAction.sleep:
        return PlaybackActionButton(
          width: double.infinity,
          height: height,
          tooltip: sleep == null ? '定时关闭' : '定时关闭 · $sleepLabel',
          icon: AppIcon(
            'i-clock',
            size: 20,
            color: sleep != null ? palette.accent : palette.textSecondary,
          ),
          label: sleepLabel,
          active: sleep != null,
          onPressed: () {
            AppLog.instance.trace(
              "lib/pages/player_panel.dart::_PlayerPanelState._quickActionButton.sleep",
            );
            showSleepTimerDialog(context, _runtime);
          },
        );
      case PlayerQuickAction.download:
        return PlaybackDownloadControl(
          runtime: _runtime,
          track: track,
          size: height,
          width: double.infinity,
          height: height,
        );
      case PlayerQuickAction.mode:
        return PlaybackModeButton(
          runtime: _runtime,
          size: height,
          width: double.infinity,
          height: height,
          showLabel: true,
        );
      case PlayerQuickAction.bookmark:
        return PlaybackActionButton(
          width: double.infinity,
          height: height,
          tooltip: '添加书签',
          icon: AppIcon('i-bookmark', size: 20, color: palette.textSecondary),
          label: '书签',
          onPressed: () {
            if (track == null) {
              _toast('还没有选择声音');
              return;
            }
            if (blocked) {
              _toast('正在处理上一步操作，请稍候');
              return;
            }
            AppLog.instance.trace(
              "lib/pages/player_panel.dart::_PlayerPanelState._quickActionButton.bookmark",
            );
            unawaited(_bookmark(track));
          },
        );
      case PlayerQuickAction.like:
        return PlaybackActionButton(
          width: double.infinity,
          height: height,
          tooltip:
              _likeError ??
              _likeCountError ??
              (_likeCountLoading
                  ? '正在读取点赞数'
                  : _liked
                  ? '取消点赞'
                  : '点赞'),
          icon: AppIcon(
            'i-star',
            size: 20,
            color: _liked ? palette.accent : palette.textSecondary,
          ),
          label: _liked ? '已赞' : '点赞',
          active: _liked,
          onPressed: () {
            if (track == null) {
              _toast('还没有选择声音');
              return;
            }
            if (_likeBusy) {
              _toast('点赞处理中，请稍候');
              return;
            }
            AppLog.instance.trace(
              "lib/pages/player_panel.dart::_PlayerPanelState._quickActionButton.like",
            );
            unawaited(_likeAction(track));
          },
        );
      case PlayerQuickAction.queue:
        return PlaybackActionButton(
          width: double.infinity,
          height: height,
          tooltip: '播放列表',
          icon: AppIcon('i-list', size: 20, color: palette.textSecondary),
          label: '列表',
          onPressed: () {
            AppLog.instance.trace(
              "lib/pages/player_panel.dart::_PlayerPanelState._quickActionButton.queue",
            );
            _queue();
          },
        );
      case PlayerQuickAction.comments:
        return PlaybackActionButton(
          width: double.infinity,
          height: height,
          tooltip: '评论',
          icon: AppIcon('i-comment', size: 20, color: palette.textSecondary),
          label: action.shortLabel,
          onPressed: () {
            if (track == null) {
              _toast('还没有选择声音');
              return;
            }
            AppLog.instance.trace(
              "lib/pages/player_panel.dart::_PlayerPanelState._quickActionButton.comments",
            );
            _comments();
          },
        );
      case PlayerQuickAction.segments:
        return PlaybackActionButton(
          width: double.infinity,
          height: height,
          tooltip: '片头片尾',
          icon: AppIcon('i-forward', size: 20, color: palette.textSecondary),
          label: action.shortLabel,
          onPressed: () {
            AppLog.instance.trace(
              "lib/pages/player_panel.dart::_PlayerPanelState._quickActionButton.segments",
            );
            _skipSegments();
          },
        );
      case PlayerQuickAction.settings:
        return PlaybackActionButton(
          width: double.infinity,
          height: height,
          tooltip: '播放设置',
          icon: AppIcon('i-settings', size: 20, color: palette.textSecondary),
          label: action.shortLabel,
          onPressed: () {
            AppLog.instance.trace(
              "lib/pages/player_panel.dart::_PlayerPanelState._quickActionButton.settings",
            );
            _settings();
          },
        );
      case PlayerQuickAction.album:
        return PlaybackActionButton(
          width: double.infinity,
          height: height,
          tooltip: '查看专辑',
          icon: AppIcon('i-archive', size: 20, color: palette.textSecondary),
          label: action.shortLabel,
          onPressed: () {
            if (track == null) {
              _toast('还没有选择声音');
              return;
            }
            if (track.albumId.isEmpty) {
              _toast('当前声音没有所属专辑');
              return;
            }
            AppLog.instance.trace(
              "lib/pages/player_panel.dart::_PlayerPanelState._quickActionButton.album",
            );
            _openAlbum(track.albumId);
          },
        );
      case PlayerQuickAction.anchor:
        return PlaybackActionButton(
          width: double.infinity,
          height: height,
          tooltip: '查看主播',
          icon: AppIcon('i-user', size: 20, color: palette.textSecondary),
          label: action.shortLabel,
          onPressed: () {
            if (track == null) {
              _toast('还没有选择声音');
              return;
            }
            final artist = _trackArtist(track);
            if (artist.isEmpty) {
              _toast('当前声音没有主播信息');
              return;
            }
            AppLog.instance.trace(
              "lib/pages/player_panel.dart::_PlayerPanelState._quickActionButton.anchor",
            );
            _openAnchor(track, artist);
          },
        );
    }
  }

  void _runQuickAction(PlayerQuickAction action, Track? track) {
    switch (action) {
      case PlayerQuickAction.speed:
        showPlaybackSpeedPanel(
          _navigator.context,
          _runtime,
          albumId: track?.albumId.isNotEmpty == true ? track!.albumId : null,
        );
      case PlayerQuickAction.sleep:
        showSleepTimerDialog(_navigator.context, _runtime);
      case PlayerQuickAction.download:
        if (track != null) {
          showPlaybackDownloadOptions(_navigator.context, _runtime, track);
        }
      case PlayerQuickAction.mode:
        showPlaybackModeSheet(_navigator.context, _runtime);
      case PlayerQuickAction.bookmark:
        if (track != null) unawaited(_bookmark(track));
      case PlayerQuickAction.like:
        if (track != null) unawaited(_likeAction(track));
      case PlayerQuickAction.queue:
        _queue();
      case PlayerQuickAction.comments:
        if (track == null) {
          _toast('还没有选择声音');
        } else {
          _comments();
        }
      case PlayerQuickAction.segments:
        _skipSegments();
      case PlayerQuickAction.settings:
        _settings();
      case PlayerQuickAction.album:
        if (track == null) {
          _toast('还没有选择声音');
        } else if (track.albumId.isEmpty) {
          _toast('当前声音没有所属专辑');
        } else {
          _openAlbum(track.albumId);
        }
      case PlayerQuickAction.anchor:
        if (track == null) {
          _toast('还没有选择声音');
        } else if (_trackArtist(track).isEmpty) {
          _toast('当前声音没有主播信息');
        } else {
          _openAnchor(track, _trackArtist(track));
        }
    }
  }

  /// v7 第08屏：nav 52 + 封面（flex、左右 42）+ 信息块 + 进度 + 五键 + 八格。
  ///
  /// 横屏（手机横屏、平板横屏单栏）改为左封面、右信息与操作的左右布局；
  /// 平板竖屏限制封面最大尺寸与内容宽度并整体居中。
  Widget _nowPlayingPage() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._nowPlayingPage",
    );
    final track = _runtime.player.current;
    final coverUrl = track?.displayCoverUrl?.toString();
    final shortcutCount = playerQuickActions(_runtime).length;
    final hasTools = shortcutCount > 0;
    final shortcutRows = shortcutCount <= 4 ? 1 : 2;
    return LayoutBuilder(
      builder: (context, constraints) {
        AppLog.instance.trace(
          "lib/pages/player_panel.dart::_PlayerPanelState._nowPlayingPage.closure#1",
        );
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        // 小尺寸横屏设备（如 4 英寸触屏音箱，逻辑宽度常低于 600dp）也要
        // 走左右横屏布局，只要横向明显宽于纵向即可，不再设绝对宽度门槛。
        if (playerUsesLandscapeLayout(width, height)) {
          return _landscapeNowPlaying(
            track: track,
            coverUrl: coverUrl,
            width: width,
            height: height,
            hasTools: hasTools,
          );
        }
        final compact = height < 480;
        // 底部固定内容：信息块、进度、五键、快捷栏（单行 68、双行 118）与底部留白。
        final toolsHeight = !hasTools
            ? 0.0
            : shortcutRows == 1
            ? 68.0
            : 4.0 + 56.0 * 2 + 2.0;
        final chrome = 68.0 + 52.0 + 72.0 + toolsHeight + 12.0 + 24.0;
        // 封面按可用宽高一起约束：横向只留 24dp，纵向不再把剩余空间全部
        // 堆成上下大块空白；大屏上限制最大尺寸，避免封面铺满整屏。
        final side = math.max(
          120.0,
          math.min(
            math.min(width - 40, 420.0),
            compact ? width - 84 : math.max(120.0, height - chrome - 16),
          ),
        );
        final page = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Center(
                child: _heroCover(coverUrl, side, interactive: true),
              ),
            ),
            const SizedBox(height: 20),
            _infoBlock(),
            _progressRow(),
            _transportRow(track),
            if (hasTools) _toolPanel(track),
          ],
        );
        // 手机竖屏时整体靠上：封面顶部只留与封面下方相近的间距，
        // 避免封面下方紧贴标题、上方却空出一大块；平板等大屏竖屏保持居中。
        if (width < 600) {
          return SafeArea(
            top: false,
            child: SingleChildScrollView(
              key: const PageStorageKey('playerPlayback'),
              physics: const ClampingScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(0, 4, 0, 24),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 520),
                  child: SizedBox(width: double.infinity, child: page),
                ),
              ),
            ),
          );
        }
        return SafeArea(
          top: false,
          child: Center(
            child: SingleChildScrollView(
              key: const PageStorageKey('playerPlayback'),
              physics: const ClampingScrollPhysics(),
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: SizedBox(width: double.infinity, child: page),
              ),
            ),
          ),
        );
      },
    );
  }

  /// 横屏播放页：左侧封面，右侧专辑信息、进度、播放键与快捷操作。
  Widget _landscapeNowPlaying({
    required Track? track,
    required String? coverUrl,
    required double width,
    required double height,
    required bool hasTools,
  }) {
    // 小尺寸横屏（< 600dp）收紧间距与封面尺寸，避免右侧信息区被挤压。
    final narrow = width < 600;
    final gap = width >= 1000
        ? 48.0
        : width >= 600
        ? 32.0
        : 18.0;
    final horizontalMargin = narrow ? 24.0 : 48.0;
    // 整块内容固定宽度并水平居中，左右留白相等；宽度不足时至少保留余量。
    final blockWidth = math.max(
      240.0,
      math.min(width - horizontalMargin, 1120.0),
    );
    final minRight = narrow ? 150.0 : 200.0;
    final coverCap = narrow ? math.min(blockWidth * .42, 240.0) : 420.0;
    final verticalGap = math.max(12.0, height >= 400 ? 32.0 : 16.0);
    var side = math.min(
      math.min(height - verticalGap, blockWidth * .36),
      coverCap,
    );
    side = math.max(
      narrow ? 72.0 : 96.0,
      math.min(side, blockWidth - gap - minRight),
    );
    final rightWidth = math.max(minRight, blockWidth - side - gap);
    // 用 minHeight 让整块内容在可用高度内严格垂直居中，内容过高时仍可滚动兜底。
    return SingleChildScrollView(
      key: const PageStorageKey('playerPlayback'),
      physics: const ClampingScrollPhysics(),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: math.max(0, height)),
        child: Center(
          child: SizedBox(
            width: blockWidth,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                _heroCover(coverUrl, side, radius: 18, interactive: true),
                SizedBox(width: gap),
                SizedBox(
                  width: rightWidth,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _infoBlock(compact: true),
                      _progressRow(compact: true),
                      _transportRow(track, compact: true),
                      if (hasTools) _toolPanel(track, compact: true),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _paneArea() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._paneArea",
    );
    final palette = AppPalette.of(context);
    final track = _runtime.player.current;
    return LayoutBuilder(
      builder: (context, constraints) {
        AppLog.instance.trace(
          "lib/pages/player_panel.dart::_PlayerPanelState._paneArea.closure#1",
        );
        // 播放与文稿统一为单页，通过顶部标签或左右滑动切换；横屏也只保留
        // 一页，保证标签与滑动在任何尺寸下都可用。
        _configurePanes(1);
        _ensureSelectedPage();
        final order = _pageOrder;
        // Both pages are built eagerly: the manuscript pane drives its own
        // loading, error and empty states, so nothing can stay on a spinner.
        final contents = <Widget>[_nowPlayingPage(), _manuscriptPage(track)];
        return PrimaryScrollController.none(
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(context).copyWith(
              dragDevices: {
                ...ScrollConfiguration.of(context).dragDevices,
                PointerDeviceKind.mouse,
              },
            ),
            child: PageView.builder(
              controller: _pages,
              padEnds: false,
              physics: _paneCount == 1
                  ? null
                  : const NeverScrollableScrollPhysics(),
              onPageChanged: _pageSwiped,
              itemCount: order.length,
              findChildIndexCallback: (key) {
                AppLog.instance.trace(
                  "lib/pages/player_panel.dart::_PlayerPanelState._paneArea.closure#1.closure#1",
                );
                final index = order.indexOf((key as ValueKey<int>).value);
                return index < 0 ? null : index;
              },
              itemBuilder: (context, index) {
                AppLog.instance.trace(
                  "lib/pages/player_panel.dart::_PlayerPanelState._paneArea.closure#1.closure#2",
                );
                final page = order[index];
                return _PlayerPage(
                  key: ValueKey(page),
                  visible: _paneCount == 2 || page == _selectedPage,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: _paneCount == 1
                          ? null
                          : Border(right: BorderSide(color: palette.hairline)),
                    ),
                    child: contents[page],
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }

  Widget _dock() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._dock",
    );
    final palette = AppPalette.of(context);
    final player = _runtime.player;
    final track = player.current;
    final title = _title;
    final coverUrl = track?.displayCoverUrl?.toString();
    final message = _error ?? player.error ?? player.warning;
    final position = _positionValue;
    final max = _durationValue;
    final compact = MediaQuery.sizeOf(context).width < 400;
    if (!widget.miniWindow) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
        child: Material(
          color: palette.raised,
          borderRadius: BorderRadius.circular(AppMetric.radiusDock),
          clipBehavior: Clip.antiAlias,
          child: LayoutBuilder(
            builder: (context, constraints) {
              AppLog.instance.trace(
                "lib/pages/player_panel.dart::_PlayerPanelState._dock.closure#1",
              );
              final fontSize = 14.0;
              final textScale = math.max(
                1.0,
                MediaQuery.textScalerOf(context).scale(fontSize) / fontSize,
              );
              final availableWidth = constraints.maxWidth / textScale;
              final showProgress = availableWidth >= 600;
              return Padding(
                key: ValueKey(
                  showProgress ? 'playbackDockWide' : 'playbackDockNarrow',
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                child: Row(
                  children: [
                    if (showProgress)
                      _button(
                        '上一集',
                        Icons.skip_previous_rounded,
                        track == null ? null : player.previous,
                        size: 48,
                      ),
                    if (showProgress)
                      _dockPlayControl(
                        track: track,
                        coverUrl: coverUrl,
                        coverBackground: false,
                      )
                    else
                      Semantics(
                        value:
                            '${playbackTime(position)} / ${playbackTime(max)}',
                        child: Stack(
                          children: [
                            _dockPlayControl(
                              track: track,
                              coverUrl: coverUrl,
                              coverBackground: true,
                            ),
                            Positioned.fill(
                              child: IgnorePointer(
                                child: ExcludeSemantics(
                                  child: CircularProgressIndicator(
                                    value: max > 0 ? position / max : 0,
                                    strokeWidth: 2,
                                    strokeCap: StrokeCap.round,
                                    color: palette.accent,
                                    backgroundColor: palette.sunken,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (showProgress)
                      _button(
                        '下一集',
                        Icons.skip_next_rounded,
                        track == null ? null : player.next,
                        size: 48,
                      ),
                    const SizedBox(width: 8),
                    if (showProgress) ...[
                      _PlayerExpandTarget(
                        onTap: widget.onExpand ?? _expand,
                        child: _heroCover(coverUrl, 40),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      flex: showProgress ? 2 : 1,
                      child: _PlayerExpandTarget(
                        onTap: widget.onExpand ?? _expand,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppType.listTitle(palette),
                            ),
                            if (showProgress)
                              Text(
                                message ?? track?.artist ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppType.listSubtitle(palette).copyWith(
                                  color: message == null
                                      ? palette.textSecondary
                                      : Theme.of(context).colorScheme.error,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    if (showProgress) ...[
                      const SizedBox(width: AppMetric.pageHorizontal),
                      Expanded(
                        flex: 3,
                        child: Row(
                          children: [
                            Expanded(child: _seekSlider(dock: true)),
                            const SizedBox(width: 8),
                            Text(
                              '${playbackTime(position)} / ${playbackTime(max)}',
                              key: const ValueKey('dockPlaybackTime'),
                              style: AppType.caption(palette),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (availableWidth >= 760)
                      PlaybackSpeedControl(
                        runtime: _runtime,
                        size: 48,
                        albumId: track?.albumId.isNotEmpty == true
                            ? track!.albumId
                            : null,
                      ),
                    if (availableWidth >= 1080)
                      PlaybackModeButton(runtime: _runtime),
                    if (availableWidth >= 1200)
                      PlaybackSkipButton(
                        runtime: _runtime,
                        onPressed: _skipSegments,
                      ),
                    if (showProgress)
                      PlaybackActionButton(
                        size: 48,
                        tooltip: '播放列表',
                        label: '列表',
                        onPressed: _queue,
                        icon: const Icon(Icons.list_rounded),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
      child: Material(
        color: palette.raised,
        borderRadius: BorderRadius.circular(AppMetric.radiusDock),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: _PlayerExpandTarget(
                    onTap: widget.onExpand ?? _expand,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
                      child: Row(
                        children: [
                          if (!compact) ...[
                            _heroCover(coverUrl, 40),
                            const SizedBox(width: 12),
                          ],
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                AdaptiveText(
                                  title,
                                  style: AppType.listTitle(palette),
                                ),
                                AdaptiveText(
                                  message ??
                                      (track?.album.isNotEmpty == true
                                          ? track!.album
                                          : '打开播放器'),
                                  style: AppType.listSubtitle(palette).copyWith(
                                    color: message == null
                                        ? palette.textSecondary
                                        : Theme.of(context).colorScheme.error,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                _dockPlayControl(
                  track: track,
                  coverUrl: coverUrl,
                  coverBackground: compact,
                ),
                _button(
                  '下一集',
                  Icons.skip_next_rounded,
                  track == null ? null : player.next,
                  size: 48,
                ),
                const SizedBox(width: 4),
              ],
            ),
            LinearProgressIndicator(
              minHeight: 2,
              value: player.loading || player.buffering || _busy || _cancelling
                  ? null
                  : max > 0
                  ? position / max
                  : 0,
              color: palette.accent,
              backgroundColor: palette.sunken,
            ),
          ],
        ),
      ),
    );
  }

  Widget _dockPlayControl({
    required Track? track,
    required String? coverUrl,
    required bool coverBackground,
  }) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._dockPlayControl",
    );
    final palette = AppPalette.of(context);
    final player = _runtime.player;
    final canPause = player.playing || player.loading;
    final label = player.loading
        ? '取消加载'
        : canPause
        ? '暂停'
        : '播放';
    final busy = player.loading || player.buffering || _busy || _cancelling;
    final VoidCallback? onPressed =
        track == null || _cancelling || (_busy && !canPause)
        ? null
        : () {
            AppLog.instance.trace(
              "lib/pages/player_panel.dart::_PlayerPanelState._dockPlayControl.closure#1",
            );
            unawaited(_playPause());
          };
    final showCover = coverBackground && coverUrl?.isNotEmpty == true;
    const size = 48.0;
    return Tooltip(
      message: label,
      child: SizedBox.square(
        dimension: size,
        child: Material(
          key: const ValueKey('dockPlayPause'),
          color: showCover ? palette.raised : Colors.transparent,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (showCover) ...[
                  Positioned.fill(
                    child: ClipOval(
                      child: ColoredBox(
                        color: palette.sunken,
                        child: _cover(coverUrl, size),
                      ),
                    ),
                  ),
                  // Keeps the glyph legible on a bright artwork.
                  const Positioned.fill(
                    child: ColoredBox(color: Color(0x4D000000)),
                  ),
                ],
                if (busy)
                  SizedBox.square(
                    dimension: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: showCover ? Colors.white : palette.textSecondary,
                    ),
                  ),
                Icon(
                  canPause ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  size: 24,
                  color: showCover ? Colors.white : palette.textSecondary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState.build",
    );
    return ListenableBuilder(
      listenable: _runtime,
      builder: (context, _) {
        AppLog.instance.trace(
          "lib/pages/player_panel.dart::_PlayerPanelState.build.closure#1",
        );
        if (!widget.expanded) return _dock();
        final track = _runtime.player.current;
        final palette = AppPalette.of(context);
        final media = MediaQuery.of(context);
        final landscape = media.orientation == Orientation.landscape;
        final topInset = media.padding.top;
        final topBarHeight = landscape ? 46.0 : AppMetric.topBarHeight;
        // 横屏两侧按较大的安全边距对称留白，避免刘海或圆角让内容整体偏移。
        final sideInset = math.max(media.padding.left, media.padding.right);
        final topBar = _topBar(landscape: landscape);
        // 横竖屏保持同一棵组件树结构，仅切换是否响应点按；否则旋转时
        // PageView 会被重建并回到第 0 页，而标签仍停留在「文稿」。
        // Like on phones, the landscape chrome starts hidden and shows on tap;
        // ESC and the menu entry still leave the player when it is hidden.
        final chromeVisible = !landscape || _landscapeChromeVisible;
        final Widget content = GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: landscape ? _toggleLandscapeChrome : null,
          child: _paneArea(),
        );
        // 桌面端鼠标悬停顶部热区自动显示顶栏；MouseRegion 包在最外层，
        // 保证顶栏被 IgnorePointer 放行或拦截时悬停跟踪都持续有效。
        return _withKeyboard(
          MouseRegion(
            onHover: _handleChromeHover,
            onExit: (_) => _handleChromeHoverExit(),
            child: Scaffold(
            extendBodyBehindAppBar: true,
            appBar: landscape
                ? PreferredSize(
                    preferredSize: Size.fromHeight(topBarHeight),
                    child: IgnorePointer(
                      ignoring: !chromeVisible,
                      child: AnimatedOpacity(
                        opacity: chromeVisible ? 1 : 0,
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOut,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                palette.bg.withValues(alpha: .92),
                                palette.bg.withValues(alpha: .55),
                                palette.bg.withValues(alpha: 0),
                              ],
                              stops: const [0, .55, 1],
                            ),
                          ),
                          child: topBar,
                        ),
                      ),
                    ),
                  )
                : topBar,
            body: CoverPlaybackBackdrop(
              coverUrl: track?.displayCoverUrl?.toString(),
              child: Padding(
                padding: EdgeInsets.only(
                  top: landscape ? 0 : topInset + topBarHeight,
                  left: landscape ? sideInset : 0,
                  right: landscape ? sideInset : 0,
                ),
                child: SafeArea(
                  top: false,
                  left: !landscape,
                  right: !landscape,
                  child: content,
                ),
              ),
            ),
          ),
          ),
        );
      },
    );
  }
}

/// Reveals the artwork once when the player opens.
class _CoverReveal extends StatefulWidget {
  const _CoverReveal({required this.child});

  final Widget child;

  @override
  State<_CoverReveal> createState() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_CoverReveal.createState",
    );
    return _CoverRevealState();
  }
}

class _CoverRevealState extends State<_CoverReveal>
    with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  )..forward();
  late final _curve = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );

  @override
  void dispose() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_CoverRevealState.dispose",
    );
    _curve.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_CoverRevealState.build",
    );
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    return FadeTransition(
      opacity: _curve,
      child: ScaleTransition(
        scale: Tween<double>(begin: .96, end: 1).animate(_curve),
        child: widget.child,
      ),
    );
  }
}

class _PlayerPage extends StatefulWidget {
  const _PlayerPage({required this.child, required this.visible, super.key});

  final Widget child;
  final bool visible;

  @override
  State<_PlayerPage> createState() {
    AppLog.instance.trace(
      'lib/pages/player_panel.dart::_PlayerPage.createState',
    );
    return _PlayerPageState();
  }
}

class _PlayerPageState extends State<_PlayerPage>
    with AutomaticKeepAliveClientMixin {
  Widget? _retainedChild;
  @override
  bool get wantKeepAlive {
    AppLog.instance.trace(
      'lib/pages/player_panel.dart::_PlayerPageState.wantKeepAlive.get',
    );
    return true;
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      'lib/pages/player_panel.dart::_PlayerPageState.build',
    );
    super.build(context);
    if (widget.visible) _retainedChild = widget.child;
    return _retainedChild ?? widget.child;
  }
}

class _PlayerExpandTarget extends StatefulWidget {
  const _PlayerExpandTarget({required this.onTap, required this.child});

  final VoidCallback onTap;
  final Widget child;

  @override
  State<_PlayerExpandTarget> createState() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerExpandTarget.createState",
    );
    return _PlayerExpandTargetState();
  }
}

class _PlayerExpandTargetState extends State<_PlayerExpandTarget> {
  final _states = WidgetStatesController();

  @override
  void dispose() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerExpandTargetState.dispose",
    );

    _states.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerExpandTargetState.build",
    );
    return ListenableBuilder(
      listenable: _states,
      builder: (context, _) {
        AppLog.instance.trace(
          "lib/pages/player_panel.dart::_PlayerExpandTargetState.build.closure#1",
        );

        final radius = BorderRadius.circular(10);
        return InkWell(
          onTap: widget.onTap,
          statesController: _states,
          mouseCursor: SystemMouseCursors.click,
          borderRadius: radius,
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          splashFactory: NoSplash.splashFactory,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: radius,
              border: Border.all(
                width: 1.5,
                color: _states.value.contains(WidgetState.focused)
                    ? Theme.of(context).colorScheme.primary
                    : Colors.transparent,
              ),
            ),
            child: widget.child,
          ),
        );
      },
    );
  }
}

/// v7 第08屏进度游标：11dp 白底 + 2dp 墨边圆点。
class _RingThumbShape extends SliderComponentShape {
  const _RingThumbShape({required this.fill, required this.stroke});

  final Color fill;
  final Color stroke;
  static const double radius = 5.5;
  static const double border = 2;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) =>
      Size.fromRadius(radius);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final canvas = context.canvas;
    canvas.drawCircle(center, radius, Paint()..color = fill);
    canvas.drawCircle(
      center,
      radius - border / 2,
      Paint()
        ..color = stroke
        ..style = PaintingStyle.stroke
        ..strokeWidth = border,
    );
  }
}

/// 五键中间那两枚「绕圈箭头」。
///
/// 设计稿的 symbol 是一段开口圆弧 + 一段 L 形折线，折线整条落在圆弧外侧、
/// 只有一角贴着弧线，28dp 渲染出来就是「一边贴线、一边往外长」，还会顶到
/// 圈里的数字。这里不再用那个 symbol，改成几何绘制：
///
/// * 等半径圆弧，开口朝正上方、左右各 33°，两枚互为镜像（画完直接水平翻转，
///   所以左右绝对对称，不存在一边长一边短）；
/// * 箭头是实心三角，顶点落在弧线上、方向沿切线，长度只比线宽多一点，
///   绝不会越进内圈；
/// * 内圈净空 = 半径 - 线宽，始终包住 7dp 的数字。
class _SeekGlyph extends StatelessWidget {
  const _SeekGlyph({
    required this.forward,
    required this.color,
    this.size = 28,
  });

  final bool forward;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace("lib/pages/player_panel.dart::_SeekGlyph.build");
    return CustomPaint(
      size: Size.square(size),
      painter: _SeekGlyphPainter(forward: forward, color: color),
    );
  }
}

class _SeekGlyphPainter extends CustomPainter {
  _SeekGlyphPainter({required this.forward, required this.color});

  final bool forward;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final stroke = size.width * 0.052; // 28 → 1.46
    final radius = size.width * 0.395; // 28 → 11.06
    final rect = Rect.fromCircle(center: center, radius: radius);

    final strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;

    const gap = 66 * math.pi / 180;
    final start = -math.pi / 2 + gap / 2;
    final sweep = 2 * math.pi - gap;

    canvas.save();
    if (!forward) {
      // 镜像绘制：快退就是快进的左右翻转，保证两枚完全对称。
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }

    canvas.drawArc(rect, start, sweep, false, strokePaint);

    // 箭头贴在弧的末端（顺时针走完一圈的位置），方向沿切线向前。
    final endAngle = start + sweep;
    final dir = endAngle + math.pi / 2;
    final tip =
        center + Offset(math.cos(endAngle), math.sin(endAngle)) * radius;
    final unit = Offset(math.cos(dir), math.sin(dir));
    final normal = Offset(-unit.dy, unit.dx);
    final length = size.width * 0.135;
    final halfWidth = size.width * 0.075;
    final point = tip + unit * (length * 0.62);
    final back = tip - unit * (length * 0.38);
    final path = Path()
      ..moveTo(point.dx, point.dy)
      ..lineTo(back.dx + normal.dx * halfWidth, back.dy + normal.dy * halfWidth)
      ..lineTo(back.dx - normal.dx * halfWidth, back.dy - normal.dy * halfWidth)
      ..close();
    canvas.drawPath(path, Paint()..color = color);

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _SeekGlyphPainter oldDelegate) =>
      oldDelegate.forward != forward || oldDelegate.color != color;
}
