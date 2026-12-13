import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/xmly_client.dart';
import '../api/xmly_experience.dart';
import '../common/theme.dart';
import '../common/widgets/adaptive_text.dart';
import '../common/widgets/app_top_bar.dart';
import '../common/widgets/confirmation_dialog.dart';
import '../common/widgets/cover_playback_backdrop.dart';
import '../common/widgets/logged_network_image.dart';
import '../common/widgets/local_panel.dart';
import '../common/widgets/playback_action_button.dart';
import '../models/xmly_models.dart';
import '../services/app_log.dart';
import '../services/app_runtime.dart';
import 'anchor_page.dart';
import 'catalogue_page.dart';
import 'manuscript_reader.dart';
import 'playback_mode_control.dart';
import 'playback_settings_page.dart';
import 'playback_skip_control.dart';
import 'playback_speed_control.dart';
import 'player_queue_panel.dart';
import 'playback_volume_control.dart';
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
  log.write(
    recoverable || expected ? AppLogLevel.warning : AppLogLevel.error,
    'player_panel',
    operation,
    error: error,
    stackTrace: stack,
    promptUser: !recoverable && !expected,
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

class _PlayerPanelState extends State<PlayerPanel> {
  PageController _pages = PageController(keepPage: false);
  final _retiredPages = <PageController>{};
  int _paneCount = 1;
  (int, bool)? _pendingPaneLayout;
  bool _configuredManuscript = true;
  bool _changingPaneLayout = false;
  int _selectedPage = 0;
  final _keyboardFocus = FocusNode(
    debugLabel: 'Player shortcuts',
    skipTraversal: true,
  );
  bool _busy = false, _cancelling = false;
  double? _dragPosition;
  int? _dragEpoch;
  String? _error;

  /// Where a horizontal cover drag started; the left 24dp is reserved for the
  /// system back gesture and must not switch episodes.
  double? _coverDragStart;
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
  String? _manuscriptKey, _manuscriptTrackId, _manuscript, _manuscriptError;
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

  @override
  void initState() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState.initState",
    );

    super.initState();
    _runtime.addListener(_favoriteContextChanged);
    _runtime.addListener(_likeContextChanged);
    _runtime.addListener(_manuscriptContextChanged);
    _runtime.addListener(_creatorContextChanged);
    if (widget.expanded) {
      unawaited(_refreshFavorite());
      _refreshLikes();
      unawaited(_refreshManuscript());
      unawaited(_refreshCreator());
    }
  }

  @override
  void didUpdateWidget(covariant PlayerPanel oldWidget) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState.didUpdateWidget",
    );

    super.didUpdateWidget(oldWidget);
    if (oldWidget.runtime != _runtime) {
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
  }

  @override
  void dispose() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState.dispose",
    );

    _runtime.removeListener(_favoriteContextChanged);
    _runtime.removeListener(_likeContextChanged);
    _runtime.removeListener(_manuscriptContextChanged);
    _runtime.removeListener(_creatorContextChanged);
    _creatorRequest++;
    _creatorCancelled?.complete();
    _creatorCancelled = null;
    _manuscriptRequest++;
    _manuscriptCancelled?.complete();
    _manuscriptCancelled = null;
    _favoriteRequest++;
    _likeRequest++;
    _likeCountRequest++;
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

    // Descendant controls keep their own activation, editing and navigation.
    // Also exclude routes above this player, including non-focusing dialogs.
    if (!node.hasPrimaryFocus || ModalRoute.of(context)?.isCurrent == false) {
      return KeyEventResult.ignored;
    }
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
            return client.fetchManuscript(trackId!);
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
  }

  Widget _manuscriptPage(Track? track) {
    AppLog.instance.trace(
      'lib/pages/player_panel.dart::_PlayerPanelState._manuscriptPage',
    );
    if (track == null) return const Center(child: Text('尚未选择声音'));
    if (_manuscriptLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_manuscriptError != null) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_manuscriptError!, textAlign: TextAlign.center),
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
    }
    if (_manuscript == null) {
      return const Center(child: Text('此声音暂无文稿'));
    }
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900),
        child: ManuscriptReader(
          key: ValueKey((
            _manuscriptClient,
            _manuscriptKey,
            _manuscriptTrackId,
          )),
          manuscript: _manuscript!,
          showTitle: false,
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
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(desired ? '已点赞' : '已取消点赞')));
        }
      } catch (error, stack) {
        _recordPlayerPanelError('Like change failed', error, stack);
        if (_likeCurrent(client, key, track.id, request)) {
          setState(() {
            AppLog.instance.trace(
              "lib/pages/player_panel.dart::_PlayerPanelState._likeAction.closure#1.closure#5",
            );
            _likeError = error is XmlyException ? error.message : '点赞操作未完成，请重试';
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
  void _queue() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._queue",
    );
    showLocalPanel<void>(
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

  /// Album name for the player's top bar; the episode title lives at 22/600
  /// in the info block below the artwork.
  String get _albumTitle {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._albumTitle.get",
    );
    final album = _runtime.player.current?.album.trim() ?? '';
    return album.isEmpty ? '正在播放' : album;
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
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: SizedBox.square(
          dimension: size,
          child: url == null || url.isEmpty
              ? fallback
              : Image(
                  image: LoggedNetworkImage(url),
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) {
                    AppLog.instance.trace(
                      "lib/pages/player_panel.dart::_PlayerPanelState._cover.closure#1",
                    );
                    return fallback;
                  },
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
    double radius = AppMetric.radiusHero,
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
    final player = _runtime.player;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onDoubleTap: () {
        AppLog.instance.trace(
          "lib/pages/player_panel.dart::_PlayerPanelState._heroCover.closure#1",
        );
        unawaited(_playPause());
      },
      onHorizontalDragStart: (details) {
        AppLog.instance.trace(
          "lib/pages/player_panel.dart::_PlayerPanelState._heroCover.closure#2",
        );
        _coverDragStart = details.localPosition.dx;
      },
      onHorizontalDragEnd: (details) {
        AppLog.instance.trace(
          "lib/pages/player_panel.dart::_PlayerPanelState._heroCover.closure#3",
        );
        final start = _coverDragStart;
        _coverDragStart = null;
        if (start == null || start < 24 || _busy || _cancelling) return;
        final velocity = details.primaryVelocity ?? 0;
        if (velocity <= -280) {
          unawaited(_act(player.next));
        } else if (velocity >= 280) {
          unawaited(_act(player.previous));
        }
      },
      child: revealed,
    );
  }

  PreferredSizeWidget _topBar(String title) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._topBar",
    );
    final palette = AppPalette.of(context);
    return AppTopBar(
      title: title,
      automaticallyImplyLeading: false,
      centerTitle: true,
      titleStyle: AppType.pageTitle(palette).copyWith(fontSize: 15),
      leading: IconButton(
        tooltip: '收起播放器',
        onPressed: () {
          AppLog.instance.trace(
            "lib/pages/player_panel.dart::_PlayerPanelState._topBar.closure#1",
          );
          Navigator.of(context).maybePop();
        },
        icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 24),
      ),
      actions: [_favoriteTopAction(_runtime.player.current), _moreButton()],
    );
  }

  Widget _favoriteTopAction(Track? track) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._favoriteTopAction",
    );
    final palette = AppPalette.of(context);
    final Widget icon = Icon(
      _favorite == true
          ? Icons.favorite_rounded
          : Icons.favorite_border_rounded,
      size: 22,
      color: _favorite == true ? palette.accent : palette.textSecondary,
    );
    final unavailable = _favoriteError != null;
    return SizedBox(
      width: AppMetric.touchTarget,
      child: IconButton(
        key: const ValueKey('playerFavorite'),
        tooltip: unavailable
            ? '收藏状态暂不可用，点击查看'
            : '$_favoriteLabel · 收藏数：${_favoriteCount ?? '未知'}',
        onPressed: track == null
            ? null
            : () {
                AppLog.instance.trace(
                  "lib/pages/player_panel.dart::_PlayerPanelState._favoriteTopAction.closure#1",
                );
                if (unavailable) {
                  _showFavoriteIssue();
                } else {
                  unawaited(_favoriteAction(track));
                }
              },
        icon: unavailable
            ? Badge(
                smallSize: 6,
                backgroundColor: palette.hairlineStrong,
                child: icon,
              )
            : icon,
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
        icon: Icon(
          Icons.more_horiz_rounded,
          size: 22,
          color: palette.textSecondary,
        ),
        onSelected: (value) {
          AppLog.instance.trace(
            "lib/pages/player_panel.dart::_PlayerPanelState._moreButton.closure#1",
          );
          switch (value) {
            case 'settings':
              _settings();
            case 'segments':
              _skipSegments();
            case 'album':
              if (track != null) _openAlbum(track.albumId);
            case 'anchor':
              if (track != null) _openAnchor(track, artist);
          }
        },
        itemBuilder: (context) {
          AppLog.instance.trace(
            "lib/pages/player_panel.dart::_PlayerPanelState._moreButton.closure#2",
          );
          return [
            _menuItem('settings', Icons.tune_rounded, '播放设置'),
            _menuItem('segments', Icons.fast_forward_rounded, '片头片尾'),
            if (track != null && track.albumId.isNotEmpty)
              _menuItem('album', Icons.album_outlined, '查看专辑'),
            if (hasTrack && artist.isNotEmpty)
              _menuItem('anchor', Icons.podcasts_rounded, '查看主播'),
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

  Widget _infoAction({
    required String label,
    required VoidCallback? onPressed,
  }) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._infoAction",
    );
    final palette = AppPalette.of(context);
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        minimumSize: const Size(AppMetric.touchTarget, AppMetric.touchTarget),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        foregroundColor: palette.accent,
        disabledForegroundColor: palette.textFaint,
        textStyle: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          height: 1.2,
        ),
      ),
      child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
  }

  Widget _infoBlock() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._infoBlock",
    );
    final palette = AppPalette.of(context);
    final player = _runtime.player;
    final track = player.current;
    final artist = _trackArtist(track);
    final rawComments = track?.raw['count_comment'];
    final commentCount = rawComments is int && rawComments >= 0
        ? rawComments
        : null;
    final queueLength = player.queue.length;
    final message = _error ?? player.error ?? player.warning;
    final headline = track == null ? '尚未选择声音' : _title;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          headline,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: AppType.display(palette),
        ),
        if (artist.isNotEmpty)
          InkWell(
            key: const ValueKey('playerAnchorLink'),
            borderRadius: BorderRadius.circular(AppMetric.radiusChip),
            onTap: track == null
                ? null
                : () {
                    AppLog.instance.trace(
                      "lib/pages/player_panel.dart::_PlayerPanelState._infoBlock.closure#1",
                    );
                    _openAnchor(track, artist);
                  },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: Text(
                artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: AppType.trackArtist(palette),
              ),
            ),
          ),
        if (message != null)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              message,
              key: const ValueKey('playerMessage'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: AppType.caption(palette)
                  .copyWith(color: Theme.of(context).colorScheme.error),
            ),
          ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _infoAction(
              label: commentCount == null ? '评论' : '评论 · $commentCount',
              onPressed: track == null
                  ? null
                  : () {
                      AppLog.instance.trace(
                        "lib/pages/player_panel.dart::_PlayerPanelState._infoBlock.closure#2",
                      );
                      _comments();
                    },
            ),
            const SizedBox(width: AppMetric.pageHorizontal),
            _infoAction(
              label: queueLength == 0 ? '列表' : '列表 · $queueLength',
              onPressed: () {
                AppLog.instance.trace(
                  "lib/pages/player_panel.dart::_PlayerPanelState._infoBlock.closure#3",
                );
                _queue();
              },
            ),
          ],
        ),
      ],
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
          activeTrackColor: palette.accent,
          inactiveTrackColor: palette.sunken,
          thumbColor: palette.accent,
          disabledActiveTrackColor: palette.textFaint,
          disabledInactiveTrackColor: palette.sunken,
          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
          overlayShape: RoundSliderOverlayShape(overlayRadius: dock ? 14 : 16),
          overlayColor: palette.accent.withValues(alpha: .12),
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

  Widget _progressRow() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._progressRow",
    );
    final palette = AppPalette.of(context);
    return Row(
      children: [
        SizedBox(
          width: 48,
          child: Text(
            playbackTime(_positionValue),
            maxLines: 1,
            softWrap: false,
            style: AppType.caption(palette),
          ),
        ),
        Expanded(child: _seekSlider()),
        SizedBox(
          width: 48,
          child: Text(
            playbackTime(_durationValue),
            maxLines: 1,
            softWrap: false,
            textAlign: TextAlign.end,
            style: AppType.caption(palette),
          ),
        ),
      ],
    );
  }

  Widget _transportButton({
    required String label,
    required IconData icon,
    required VoidCallback? onPressed,
    double size = 40,
  }) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._transportButton",
    );
    final palette = AppPalette.of(context);
    return Tooltip(
      message: label,
      child: SizedBox.square(
        dimension: size,
        child: IconButton(
          onPressed: onPressed,
          padding: EdgeInsets.zero,
          constraints: BoxConstraints.tightFor(width: size, height: size),
          iconSize: 22,
          style: IconButton.styleFrom(
            foregroundColor: palette.textPrimary,
            disabledForegroundColor: palette.textFaint,
          ),
          icon: Icon(icon, semanticLabel: label),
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
          dimension: 64,
          child: Material(
            key: const ValueKey('playerPlayPause'),
            color: onPressed == null ? palette.sunken : palette.accent,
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
                    : Icon(
                        canPause
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        size: 32,
                        color: foreground,
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _transportRow(Track? track) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._transportRow",
    );
    final player = _runtime.player;
    final blocked = _busy || _cancelling;
    final back = player.effectiveSettings.seekBackwardSeconds;
    final forward = player.effectiveSettings.seekForwardSeconds;
    return SizedBox(
      height: 80,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _transportButton(
            label: '上一集',
            icon: Icons.skip_previous_rounded,
            onPressed: track == null || blocked
                ? null
                : () {
                    AppLog.instance.trace(
                      "lib/pages/player_panel.dart::_PlayerPanelState._transportRow.closure#1",
                    );
                    unawaited(_act(player.previous));
                  },
            size: 56,
          ),
          _skipButton(
            label: '快退 $back 秒',
            icon: Icons.replay_rounded,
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
            icon: Icons.forward_rounded,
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
            icon: Icons.skip_next_rounded,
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
    );
  }

  /// 56dp skip key with the second count set inside the circular arrow.
  Widget _skipButton({
    required String label,
    required IconData icon,
    required int seconds,
    required VoidCallback? onPressed,
  }) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._skipButton",
    );
    final palette = AppPalette.of(context);
    final color = onPressed == null ? palette.textFaint : palette.textPrimary;
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        enabled: onPressed != null,
        label: label,
        child: SizedBox.square(
          dimension: 56,
          child: InkResponse(
            radius: 28,
            onTap: onPressed,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Icon(icon, size: 30, color: color),
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Text(
                    '$seconds',
                    style: TextStyle(
                      fontSize: 8,
                      height: 1,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -.3,
                      color: color,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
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
    final policy = _runtime.player.policy;
    final sleep = policy.sleepRequest;
    if (sleep == null) return '定时';
    final remaining = policy.remainingDuration;
    if (policy.sleepWaitingForEnd || remaining == null) {
      return sleep.action.name == 'exit' ? '播完退出' : '播完暂停';
    }
    return playbackTime(remaining.inSeconds.toDouble());
  }

  Widget _toolPanel(Track? track) {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._toolPanel",
    );
    final player = _runtime.player;
    final sleep = player.policy.sleepRequest;
    final blocked = _busy || _cancelling;
    Widget cell(Widget child) {
      AppLog.instance.trace(
        "lib/pages/player_panel.dart::_PlayerPanelState._toolPanel.cell",
      );
      return Expanded(
        child: SizedBox(height: 72, child: Center(child: child)),
      );
    }

    // The grid keeps a fixed 72dp rhythm; labels stop growing at 1.3× so a
    // 2.0× system font never clips inside a cell.
    final grid = MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              cell(
                PlaybackSpeedControl(
                  key: ValueKey(('speed', track?.id)),
                  runtime: _runtime,
                  albumId: track?.albumId.isNotEmpty == true
                      ? track!.albumId
                      : null,
                  size: 72,
                  width: 76,
                  height: 72,
                  toolMode: true,
                ),
              ),
              cell(
                PlaybackActionButton(
                  width: 76,
                  height: 72,
                  tooltip: sleep == null ? '睡眠定时' : '睡眠定时 · ${_sleepLabel()}',
                  icon: Icon(
                    sleep == null ? Icons.timer_outlined : Icons.timer,
                  ),
                  label: '定时',
                  active: sleep != null,
                  onPressed: () {
                    AppLog.instance.trace(
                      "lib/pages/player_panel.dart::_PlayerPanelState._toolPanel.closure#1",
                    );
                    showSleepTimerDialog(context, _runtime);
                  },
                ),
              ),
              cell(
                PlaybackVolumeControl(
                  runtime: _runtime,
                  size: 72,
                  width: 76,
                  height: 72,
                  toolMode: true,
                ),
              ),
              cell(
                PlaybackModeButton(
                  runtime: _runtime,
                  size: 64,
                  showLabel: true,
                ),
              ),
            ],
          ),
          Row(
            children: [
              cell(
                PlaybackActionButton(
                  width: 76,
                  height: 72,
                  tooltip: '添加书签',
                  icon: const Icon(Icons.bookmark_add_outlined),
                  label: '书签',
                  onPressed: track == null || blocked
                      ? null
                      : () {
                          AppLog.instance.trace(
                            "lib/pages/player_panel.dart::_PlayerPanelState._toolPanel.closure#2",
                          );
                          unawaited(_bookmark(track));
                        },
                ),
              ),
              cell(
                PlaybackActionButton(
                  width: 76,
                  height: 72,
                  tooltip:
                      _likeError ?? _likeCountError ?? (_liked ? '取消点赞' : '点赞'),
                  icon: Icon(
                    _likeError != null || _likeCountError != null
                        ? Icons.thumb_up_alt_outlined
                        : _liked
                        ? Icons.thumb_up_rounded
                        : Icons.thumb_up_outlined,
                  ),
                  label: _liked ? '已赞' : '点赞',
                  active: _liked,
                  onPressed: track == null || _likeBusy || _likeCountLoading
                      ? null
                      : () {
                          AppLog.instance.trace(
                            "lib/pages/player_panel.dart::_PlayerPanelState._toolPanel.closure#3",
                          );
                          unawaited(_likeAction(track));
                        },
                ),
              ),
              cell(
                PlaybackActionButton(
                  width: 76,
                  height: 72,
                  tooltip: '播放列表',
                  icon: const Icon(Icons.queue_music_rounded),
                  label: '列表',
                  onPressed: () {
                    AppLog.instance.trace(
                      "lib/pages/player_panel.dart::_PlayerPanelState._toolPanel.closure#4",
                    );
                    _queue();
                  },
                ),
              ),
              cell(
                _hasManuscript && _paneCount == 1
                    ? PlaybackActionButton(
                        width: 76,
                        height: 72,
                        tooltip: '文稿',
                        icon: const Icon(Icons.article_outlined),
                        label: '文稿',
                        active: _selectedPage == 1,
                        onPressed: () {
                          AppLog.instance.trace(
                            "lib/pages/player_panel.dart::_PlayerPanelState._toolPanel.closure#5",
                          );
                          _selectPage(_selectedPage == 1 ? 0 : 1);
                        },
                      )
                    : PlaybackActionButton(
                        width: 76,
                        height: 72,
                        tooltip: '播放设置',
                        icon: const Icon(Icons.tune_rounded),
                        label: '设置',
                        onPressed: () {
                          AppLog.instance.trace(
                            "lib/pages/player_panel.dart::_PlayerPanelState._toolPanel.closure#6",
                          );
                          _settings();
                        },
                      ),
              ),
            ],
          ),
        ],
      ),
    );
    return grid;
  }

  /// The now-playing page: artwork absorbs the slack, controls sit at the
  /// bottom so no strip of empty surface appears under the card.
  Widget _nowPlayingPage() {
    AppLog.instance.trace(
      "lib/pages/player_panel.dart::_PlayerPanelState._nowPlayingPage",
    );
    final track = _runtime.player.current;
    final coverUrl = track?.coverUrl?.toString();
    final content = <Widget>[
      _infoBlock(),
      const SizedBox(height: 4),
      _progressRow(),
      _transportRow(track),
      _toolPanel(track),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        AppLog.instance.trace(
          "lib/pages/player_panel.dart::_PlayerPanelState._nowPlayingPage.closure#1",
        );
        // Info (124) + gap (4) + progress (48) + transport (80) + tools (144),
        // plus the 12dp floor above the gesture bar. The two text-driven strips
        // grow with the system scale, so the artwork yields space first.
        final textScale = MediaQuery.textScalerOf(context).scale(12) / 12;
        final fixed = 412.0 + 24 * textScale;
        final room = constraints.maxHeight - fixed;
        if (room < 140) {
          return SingleChildScrollView(
            key: const PageStorageKey('playerPlayback'),
            padding: const EdgeInsets.fromLTRB(
              AppMetric.pageHorizontal,
              12,
              AppMetric.pageHorizontal,
              12,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (room > 40)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _heroCover(
                      coverUrl,
                      math.max(
                        96,
                        math.min(
                          math.min(constraints.maxWidth * .72, 340),
                          room - 24,
                        ),
                      ),
                      interactive: true,
                    ),
                  ),
                ...content,
              ],
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.fromLTRB(
            AppMetric.pageHorizontal,
            0,
            AppMetric.pageHorizontal,
            12,
          ),
          child: Column(
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, artwork) {
                    AppLog.instance.trace(
                      "lib/pages/player_panel.dart::_PlayerPanelState._nowPlayingPage.closure#1.closure#1",
                    );
                    final ceiling = math.min(constraints.maxWidth * .72, 340.0);
                    final side = math.max(
                      0.0,
                      math.min(ceiling, artwork.maxHeight - 48),
                    );
                    return Center(
                      child: _heroCover(coverUrl, side, interactive: true),
                    );
                  },
                ),
              ),
              ...content,
            ],
          ),
        );
      },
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
        final minPaneWidth = math.max(
          460.0,
          MediaQuery.textScalerOf(context).scale(340),
        );
        _configurePanes(
          (constraints.maxWidth / minPaneWidth).floor().clamp(1, 2),
        );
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
    final coverUrl = track?.coverUrl?.toString();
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
                    if (availableWidth >= 960)
                      PlaybackVolumeControl(
                        runtime: _runtime,
                        vertical: true,
                        size: 48,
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
                        icon: const Icon(Icons.queue_music_rounded),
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
        return _withKeyboard(
          Scaffold(
            appBar: _topBar(_albumTitle),
            body: CoverPlaybackBackdrop(
              coverUrl: track?.coverUrl?.toString(),
              child: SafeArea(top: false, child: _paneArea()),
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
