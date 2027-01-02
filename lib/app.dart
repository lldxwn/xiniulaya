// Adapted from PiliPlus lib/main.dart::MyApp, commit
// d9e9626f1a3f89cd9ca85e18f61aaba02634e12a (GNU GPL v3).
// Source: https://github.com/bggRGjQaUbCoE/PiliPlus
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:get/get.dart';
import 'package:synchronized/synchronized.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:window_manager/window_manager.dart';

import 'common/theme.dart';
import 'common/widgets/app_navigator.dart';
import 'common/widgets/app_toast.dart';
import 'common/widgets/scroll_behavior.dart';
import 'common/widgets/app_shutdown_overlay.dart';
import 'common/widgets/log_upload_prompt_host.dart';
import 'pages/shell_page.dart';
import 'pages/player_panel.dart';
import 'pages/mini_player_page.dart';
import 'pages/window_close_preferences.dart';
import 'services/app_runtime.dart';
import 'services/android_platform.dart';
import 'services/app_log.dart';
import 'services/desktop_playback_window.dart';
import 'services/desktop_tray.dart';
import 'storage/app_storage.dart';

class MyApp extends StatefulWidget {
  const MyApp({required this.runtime, super.key});

  final AppRuntime runtime;

  @override
  State<MyApp> createState() {
    AppLog.instance.trace("lib/app.dart::MyApp.createState");
    return _MyAppState();
  }
}

class _MyAppState extends State<MyApp>
    with WindowListener, WidgetsBindingObserver {
  late final _appearance = AppAppearance(widget.runtime.storage);
  // 与 showLocalPanel 共用全局根导航器：桌面端底栏播放器不在 Navigator
  // 子树内，弹窗需要通过这个 key 兜底。
  final _navigator = appNavigatorKey;
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  final _playerReturnTarget = GlobalKey(debugLabel: 'playerReturnTarget');
  final _playerRoutes = _PlayerRouteObserver();
  final _promptRoutes = LogUploadPromptObserver();
  final _sentryRoutes = SentryNavigatorObserver();
  final _toastRoutes = _ToastRouteObserver();
  final _windowActions = Lock();
  final _playbackWindow = DesktopPlaybackWindow();
  late final _tray = DesktopTray(
    onRestore: () {
      AppLog.instance.trace("lib/app.dart::_MyAppState._tray.closure#1");
      return _switchWindow(restore: true);
    },
    onMini: () {
      AppLog.instance.trace("lib/app.dart::_MyAppState._tray.closure#2");
      return _switchWindow();
    },
    onPlayPause: () {
      AppLog.instance.trace("lib/app.dart::_MyAppState._tray.closure#3");
      final player = widget.runtime.player;
      return _trayPlayback(
        player.playing || player.loading ? player.pause : player.resume,
        cancelLoading: player.loading,
      );
    },
    onNext: () {
      AppLog.instance.trace("lib/app.dart::_MyAppState._tray.closure#4");
      return _trayPlayback(widget.runtime.player.next);
    },
    onExit: () {
      AppLog.instance.trace("lib/app.dart::_MyAppState._tray.closure#5");
      return onCloseRequested(explicitExit: true);
    },
  );
  bool _trayPlaybackBusy = false, _trayCancelBusy = false;
  Route<void>? _miniRoute;
  Route<dynamic>? _closeDialog;
  Future<void>? _closeWork;
  bool _exitPending = false, _choosingCloseAction = false;
  String? _windowCloseError;

  @override
  void initState() {
    AppLog.instance.trace("lib/app.dart::_MyAppState.initState");

    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 收紧全局图片缓存：Flutter 默认上限 100MB，封面场景用不到这么多。
    // 桌面端常驻时间长给 50MB，移动端 30MB；被挤出的图片可从磁盘封面
    // 缓存即时重解码，不触发网络请求。
    PaintingBinding.instance.imageCache.maximumSizeBytes =
        (Platform.isWindows || Platform.isMacOS || Platform.isLinux)
        ? 50 << 20
        : 30 << 20;
    widget.runtime.requestExit = () {
      AppLog.instance.trace("lib/app.dart::_MyAppState.initState.closure#2");
      return onCloseRequested(explicitExit: true);
    };
    if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
      windowManager.addListener(this);
      unawaited(windowManager.setPreventClose(true));
    }
    if (Platform.isWindows) {
      _tray.ensureReady();
      widget.runtime.addListener(_updateTray);
      _updateTray();
    }
  }

  void _updateTray() {
    AppLog.instance.trace("lib/app.dart::_MyAppState._updateTray");
    final player = widget.runtime.player;
    final enabled =
        player.current != null &&
        !widget.runtime.closing &&
        !widget.runtime.restoringBackup &&
        !widget.runtime.restoreNeedsReload &&
        !_trayCancelBusy;
    _tray.update(
      title: player.current?.title ?? '',
      playing: player.playing,
      loading: player.loading,
      playPauseEnabled: enabled && (!_trayPlaybackBusy || player.loading),
      nextEnabled: enabled && !_trayPlaybackBusy,
    );
  }

  Future<void> _trayPlayback(
    Future<void> Function() action, {
    bool cancelLoading = false,
  }) {
    AppLog.instance.trace("lib/app.dart::_MyAppState._trayPlayback");
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/app.dart::_MyAppState._trayPlayback.closure#1",
      );

      if ((_trayPlaybackBusy && !cancelLoading) ||
          _trayCancelBusy ||
          widget.runtime.closing ||
          widget.runtime.restoringBackup ||
          widget.runtime.restoreNeedsReload ||
          !mounted)
        return;
      // A load and its cancellation keep separate locks until each completes.
      if (cancelLoading) {
        _trayCancelBusy = true;
      } else {
        _trayPlaybackBusy = true;
      }
      try {
        _updateTray();
        await action();
      } catch (error, stack) {
        if (!AppLog.instance.errorWasRecorded(error)) {
          AppLog.instance.write(
            AppLogLevel.error,
            'window',
            'Tray playback operation failed',
            error: error,
            stackTrace: stack,
            promptUser: true,
          );
        }
        await _revealWindow();
        _showWindowError('播放操作未完成，请重试');
      } finally {
        if (cancelLoading) {
          _trayCancelBusy = false;
        } else {
          _trayPlaybackBusy = false;
        }
        widget.runtime.changed();
      }
    });
  }

  @override
  void onWindowClose() async {
    AppLog.instance.trace("lib/app.dart::_MyAppState.onWindowClose");

    var updating = false;
    if (Platform.isWindows) {
      try {
        updating =
            await const MethodChannel('teikengstudio.xmplus/update')
                .invokeMethod<bool>('isUpdateReady') ??
            false;
      } catch (error, stack) {
        AppLog.instance.write(
          AppLogLevel.warning,
          'update',
          'Reading installer readiness failed',
          error: error,
          stackTrace: stack,
          localOnly: true,
        );
      }
    }
    await onCloseRequested(explicitExit: updating);
  }

  @override
  void onWindowMinimize() {
    AppLog.instance.trace("lib/app.dart::_MyAppState.onWindowMinimize");
    if (Platform.isWindows && _miniRoute != null) unawaited(_sendToTray());
  }

  Future<void> onCloseRequested({bool explicitExit = false}) {
    AppLog.instance.trace("lib/app.dart::_MyAppState.onCloseRequested");

    if (!mounted) return Future.value();
    if (explicitExit ||
        widget.runtime.scheduledExit ||
        widget.runtime.exitOnly ||
        widget.runtime.restoringBackup ||
        widget.runtime.restoreNeedsReload) {
      _exitPending = true;
      // A timer can fire while a close dialog is waiting for user input.
      // Dismiss only our dialog; an explicit exit still confirms downloads.
      final dialog = _closeDialog;
      if (dialog != null &&
          dialog.isActive &&
          (_choosingCloseAction || widget.runtime.scheduledExit)) {
        _navigator.currentState?.removeRoute(dialog);
      }
    }
    return _closeWork ??= _windowActions.synchronized(_handleClose).whenComplete(
      () {
        AppLog.instance.trace(
          "lib/app.dart::_MyAppState.onCloseRequested.closure#1",
        );

        _closeWork = null;
        _exitPending = false;
        widget.runtime.scheduledExit = false;
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/app.dart::_MyAppState.onCloseRequested.closure#1.closure#1",
            );
          });
      },
    );
  }

  Future<T?> _askClose<T>(Widget dialog) async {
    AppLog.instance.trace("lib/app.dart::_MyAppState._askClose");

    await _restoreMainWindow();
    final context = _navigator.currentContext;
    if (context == null) return null;
    final route = DialogRoute<T>(
      context: context,
      settings: const RouteSettings(name: '/dialog/window-close'),
      builder: (_) {
        AppLog.instance.trace("lib/app.dart::_MyAppState._askClose.closure#1");
        return dialog;
      },
    );
    _closeDialog = route;
    try {
      return await _navigator.currentState!.push(route);
    } finally {
      if (identical(_closeDialog, route)) _closeDialog = null;
    }
  }

  Future<void> _handleClose() {
    AppLog.instance.trace("lib/app.dart::_MyAppState._handleClose");
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace("lib/app.dart::_MyAppState._handleClose.closure#1");

      if (!mounted) return;
      if (_windowCloseError != null)
        setState(() {
          AppLog.instance.trace(
            "lib/app.dart::_MyAppState._handleClose.closure#1.closure#1",
          );
          _windowCloseError = null;
        });
      try {
        if (Platform.isWindows && !_exitPending) {
          if (_miniRoute != null) {
            await _hideToTray();
            if (!_exitPending) return;
          } else {
            var action = WindowCloseAction.read(widget.runtime);
            if (action == WindowCloseAction.ask) {
              _choosingCloseAction = true;
              final choice = await _askClose<(WindowCloseAction, bool)>(
                const WindowCloseChoiceDialog(),
              );
              _choosingCloseAction = false;
              if (!_exitPending) {
                if (choice == null) return;
                action = choice.$1;
                if (choice.$2) {
                  try {
                    await action.save(widget.runtime);
                  } catch (error, stack) {
                    if (!(error is StorageException &&
                            const {
                              'too_large',
                              'secret_in_state',
                            }.contains(error.code)) &&
                        !AppLog.instance.errorWasRecorded(error)) {
                      AppLog.instance.write(
                        AppLogLevel.error,
                        'window',
                        'Saving close preference failed',
                        error: error,
                        stackTrace: stack,
                        promptUser: true,
                      );
                    }
                    _showWindowError('未能记住选择，本次仍按所选方式关闭');
                  }
                }
              }
            }
            if (!_exitPending && action == WindowCloseAction.mini) {
              await _enterMini();
              if (!_exitPending) return;
            }
            if (!_exitPending && action == WindowCloseAction.tray) {
              await _hideToTray();
              if (!_exitPending) return;
            }
          }
        }
        if (!widget.runtime.exitOnly &&
            !widget.runtime.scheduledExit &&
            !widget.runtime.restoringBackup &&
            !widget.runtime.restoreNeedsReload &&
            widget.runtime.downloads.tasks.any((task) {
              AppLog.instance.trace(
                "lib/app.dart::_MyAppState._handleClose.closure#1.closure#2",
              );
              return task.active;
            })) {
          final confirmed = await _askClose<bool>(
            Builder(
              builder: (context) {
                AppLog.instance.trace(
                  "lib/app.dart::_MyAppState._handleClose.closure#1.closure#3",
                );
                return AlertDialog(
                  title: const Text('暂停下载并退出？'),
                  content: const Text('下次打开后可手动继续。'),
                  actions: [
                    TextButton(
                      onPressed: () {
                        AppLog.instance.trace(
                          "lib/app.dart::_MyAppState._handleClose.closure#1.closure#3.closure#1",
                        );
                        Navigator.pop(context, false);
                      },
                      child: const Text('取消'),
                    ),
                    FilledButton(
                      onPressed: () {
                        AppLog.instance.trace(
                          "lib/app.dart::_MyAppState._handleClose.closure#1.closure#3.closure#2",
                        );
                        Navigator.pop(context, true);
                      },
                      child: const Text('暂停并退出'),
                    ),
                  ],
                );
              },
            ),
          );
          if (confirmed != true && !widget.runtime.scheduledExit) return;
        }
        bool closed;
        try {
          // 结算、关音频、写盘任何一步卡住，都不能把用户永久留在「正在退出…」
          // 这一页：等 4 秒就当作已退出，直接交给系统回收进程；close 本身
          // 仍在后台继续跑，进程被回收前能写完多少算多少。
          closed = await widget.runtime.close().timeout(
            const Duration(seconds: 8),
            onTimeout: () {
              AppLog.instance.write(
                AppLogLevel.warning,
                'lifecycle',
                '关闭超时，强制退出',
              );
              return true;
            },
          );
        } catch (error, stack) {
          AppLog.instance.write(
            AppLogLevel.warning,
            'lifecycle',
            '关闭失败，强制退出',
            error: error,
            stackTrace: stack,
            promptUser: false,
          );
          closed = true;
        }
        if (closed) {
          if (Platform.isWindows) _tray.dispose();
          AppLog.instance.write(AppLogLevel.info, 'lifecycle', '应用退出');
          // 日志刷盘同样不能无限等。
          await AppLog.instance.close().timeout(
            const Duration(seconds: 2),
            onTimeout: () {},
          );
          if (Platform.isAndroid) {
            await SystemNavigator.pop();
          } else {
            await windowManager.setPreventClose(false);
            await windowManager.close();
          }
        } else {
          await _revealWindow();
          _showWindowError(widget.runtime.lifecycleError ?? '退出未完成，请重试');
        }
      } catch (error, stack) {
        if (!AppLog.instance.errorWasRecorded(error)) {
          AppLog.instance.write(
            AppLogLevel.error,
            'window',
            'Closing window failed',
            error: error,
            stackTrace: stack,
            promptUser: true,
          );
        }
        if (mounted) {
          setState(() {
            AppLog.instance.trace(
              "lib/app.dart::_MyAppState._handleClose.closure#1.closure#4",
            );
            _windowCloseError = '窗口未能关闭，请重试退出';
          });
        }
        if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
          try {
            await windowManager.setPreventClose(true);
          } catch (cleanupError, cleanupStack) {
            AppLog.instance.write(
              AppLogLevel.warning,
              'window',
              'Restoring close prevention failed',
              error: cleanupError,
              stackTrace: cleanupStack,
              promptUser: false,
            );
          }
        }
        await _revealWindow();
        _showWindowError('窗口操作未完成，请重试');
      } finally {
        _choosingCloseAction = false;
      }
    });
  }

  Future<void> _revealWindow() async {
    AppLog.instance.trace("lib/app.dart::_MyAppState._revealWindow");

    if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
      if (await windowManager.isMinimized()) await windowManager.restore();
      await windowManager.show();
      await windowManager.focus();
    }
  }

  Future<void> _hideToTray() async {
    AppLog.instance.trace("lib/app.dart::_MyAppState._hideToTray");
    if (!_tray.ensureReady()) throw StateError('系统托盘暂不可用');
    _updateTray();
    try {
      await windowManager.hide();
    } catch (_) {
      await _revealWindow();
      rethrow;
    }
  }

  Future<void> _sendToTray() {
    AppLog.instance.trace("lib/app.dart::_MyAppState._sendToTray");
    return AppLog.instance.runWithErrorScope(() {
      AppLog.instance.trace("lib/app.dart::_MyAppState._sendToTray.closure#1");

      return _windowActions.synchronized(() async {
        AppLog.instance.trace(
          "lib/app.dart::_MyAppState._sendToTray.closure#1.closure#1",
        );

        if (!mounted || widget.runtime.closing) return;
        try {
          await _hideToTray();
        } catch (error, stack) {
          if (!AppLog.instance.errorWasRecorded(error)) {
            AppLog.instance.write(
              AppLogLevel.error,
              'window',
              'Hiding playback window to tray failed',
              error: error,
              stackTrace: stack,
              promptUser: true,
            );
          }
          await _revealWindow();
          _showWindowError('暂时无法收起到托盘，请重试');
        }
      });
    });
  }

  Future<void> _restoreMainWindow() async {
    AppLog.instance.trace("lib/app.dart::_MyAppState._restoreMainWindow");
    if (Platform.isWindows) {
      await _playbackWindow.restore();
      final route = _miniRoute;
      if (route != null) {
        _navigator.currentState?.removeRoute(route);
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/app.dart::_MyAppState._restoreMainWindow.closure#1",
            );
            _miniRoute = null;
          });
      }
    }
    await _revealWindow();
  }

  void _showWindowError(String message) {
    AppLog.instance.trace("lib/app.dart::_MyAppState._showWindowError");

    _messenger.currentState?.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _enterMini() {
    AppLog.instance.trace("lib/app.dart::_MyAppState._enterMini");
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace("lib/app.dart::_MyAppState._enterMini.closure#1");

      if (_miniRoute != null || !mounted) return;
      final route = MaterialPageRoute<void>(
        settings: const RouteSettings(name: MiniPlayerPage.routeName),
        builder: (_) {
          AppLog.instance.trace(
            "lib/app.dart::_MyAppState._enterMini.closure#1.closure#1",
          );
          return MiniPlayerPage(
            runtime: widget.runtime,
            onRestore: () {
              AppLog.instance.trace(
                "lib/app.dart::_MyAppState._enterMini.closure#1.closure#1.closure#1",
              );
              unawaited(_switchWindow(restore: true));
            },
            onExit: () {
              AppLog.instance.trace(
                "lib/app.dart::_MyAppState._enterMini.closure#1.closure#1.closure#2",
              );
              unawaited(onCloseRequested(explicitExit: true));
            },
          );
        },
      );
      setState(() {
        AppLog.instance.trace(
          "lib/app.dart::_MyAppState._enterMini.closure#1.closure#2",
        );
        _miniRoute = route;
      });
      unawaited(_navigator.currentState!.push(route));
      try {
        await _playbackWindow.enterMini();
      } catch (error, stack) {
        if (!AppLog.instance.errorWasRecorded(error)) {
          AppLog.instance.write(
            AppLogLevel.error,
            'window',
            'Entering mini window failed',
            error: error,
            stackTrace: stack,
            promptUser: true,
          );
        }
        if (!_playbackWindow.isMini) {
          _navigator.currentState?.removeRoute(route);
          if (mounted)
            setState(() {
              AppLog.instance.trace(
                "lib/app.dart::_MyAppState._enterMini.closure#1.closure#3",
              );
              _miniRoute = null;
            });
        }
        rethrow;
      }
    });
  }

  Future<void> _switchWindow({bool restore = false}) {
    AppLog.instance.trace("lib/app.dart::_MyAppState._switchWindow");
    return AppLog.instance.runWithErrorScope(() {
      AppLog.instance.trace(
        "lib/app.dart::_MyAppState._switchWindow.closure#1",
      );
      return _windowActions.synchronized(() async {
        AppLog.instance.trace(
          "lib/app.dart::_MyAppState._switchWindow.closure#1.closure#1",
        );

        if (!mounted || widget.runtime.closing) return;
        try {
          if (restore) {
            await _restoreMainWindow();
          } else {
            await _enterMini();
            await _revealWindow();
          }
        } catch (error, stack) {
          if (!AppLog.instance.errorWasRecorded(error)) {
            AppLog.instance.write(
              AppLogLevel.error,
              'window',
              'Switching playback window failed',
              error: error,
              stackTrace: stack,
              promptUser: true,
            );
          }
          await _revealWindow();
          _showWindowError('窗口切换失败，可重试或选择彻底退出');
        }
      });
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      widget.runtime.onResumed();
    }
    // 退到后台/最小化时清空已解码图片缓存，压低常驻内存；
    // 前台仍在使用的图片由组件自身持有引用，重新进入时按需重解码。
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      PaintingBinding.instance.imageCache.clear();
    }
  }

  void dispose() {
    AppLog.instance.trace("lib/app.dart::_MyAppState.dispose");

    WidgetsBinding.instance.removeObserver(this);
    if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
      windowManager.removeListener(this);
    }
    widget.runtime.requestExit = null;
    if (Platform.isWindows) {
      widget.runtime.removeListener(_updateTray);
      _tray.dispose();
    }
    _appearance.dispose();
    _playerRoutes.dispose();
    _promptRoutes.dispose();
    super.dispose();
  }

  void _expandPlayer() {
    AppLog.instance.trace('lib/app.dart::_MyAppState._expandPlayer');
    // Route observers update synchronously; do not rely on the next rebuild
    // to stop a rapid second tap or a tap after a popup has been pushed.
    if (!mounted ||
        _miniRoute != null ||
        _playerRoutes.hasPopup ||
        _playerRoutes.playerExpanded ||
        _playerRoutes.playerTransition != null ||
        widget.runtime.closing ||
        widget.runtime.restoringBackup ||
        widget.runtime.restoreNeedsReload) {
      return;
    }
    _navigator.currentState?.push(
      PlayerPanelRoute(
        runtime: widget.runtime,
        returnTarget: _playerReturnTarget,
      ),
    );
  }

  Widget? _cachedDockPlayer;
  bool? _cachedDockPlayerAndroid;

  Widget _playerWidget(bool android) {
    if (_cachedDockPlayer != null && _cachedDockPlayerAndroid == android) {
      return _cachedDockPlayer!;
    }
    _cachedDockPlayerAndroid = android;
    _cachedDockPlayer = PlayerPanel(
      key: _playerReturnTarget,
      runtime: widget.runtime,
      navigatorKey: _navigator,
      onExpand: android ? _expandPlayer : null,
    );
    return _cachedDockPlayer!;
  }

  Widget _buildPlayerLayout(BuildContext context, Widget navigator) {
    AppLog.instance.trace('lib/app.dart::_MyAppState._buildPlayerLayout');
    final android = Theme.of(context).platform == TargetPlatform.android;
    final route = android ? _playerRoutes.playerTransition : null;
    final blocked =
        _playerRoutes.hasPopup || _playerRoutes.playerExpanded || route != null;
    final player = SafeArea(
      top: false,
      child: ExcludeFocus(
        excluding: blocked,
        child: ExcludeSemantics(
          excluding: blocked,
          child: AbsorbPointer(
            absorbing: blocked,
            child: _playerWidget(android),
          ),
        ),
      ),
    );
    if (!android) {
      return Column(
        children: [
          Expanded(child: navigator),
          if (_miniRoute == null && !_playerRoutes.playerExpanded) player,
        ],
      );
    }
    return AnimatedBuilder(
      animation: route?.animation ?? kAlwaysDismissedAnimation,
      builder: (context, _) {
        AppLog.instance.trace(
          'lib/app.dart::_MyAppState._buildPlayerLayout.closure#1',
        );
        // Keep the Navigator under the same layout node for every Android
        // route. Only ordinary child pages own this global return target;
        // Shell launches continue to use their separate Dock target.
        // 弹出菜单、选集等弹层不应隐藏底部播放条，只有全屏播放页才隐藏。
        final showChildPlayer =
            _miniRoute == null &&
            _playerRoutes.hasChildPage &&
            !_playerRoutes.topPageHidesPlayer;
        // 返回动画期间保持 Navigator 尺寸不变：如果按动画进度逐帧缩小
        // 页面高度，底下的详情页会在每一帧重新布局，选集/下载栏和封面
        // 跟着抖动。等返回动画完全结束、底部播放条重新接管后再一次性让出
        // 播放条高度，过渡更干净。
        final reserve = route == null
            ? (_playerRoutes.playerExpanded ? 0.0 : 1.0)
            : 0.0;
        // 展开播放页或弹出面板时，底部播放条仍参与布局以便返回动画测量
        // 目标位置，但必须让出触摸：否则这条不可见的播放条会盖在页面底部
        // （以及底部弹层的按钮上）吞掉点击。
        final interactive = !blocked;
        return CustomMultiChildLayout(
          delegate: _PlayerLayoutDelegate(reserve: reserve),
          children: [
            LayoutId(id: 'navigator', child: navigator),
            if (showChildPlayer)
              LayoutId(
                id: 'player',
                child: IgnorePointer(
                  ignoring: !interactive,
                  child: Opacity(
                    opacity: route == null
                        ? (_playerRoutes.playerExpanded ? 0 : 1)
                        : (1 - route.expansion / 0.2).clamp(0.0, 1.0),
                    child: player,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace("lib/app.dart::_MyAppState.build");

    return ListenableBuilder(
      listenable: _appearance,
      builder: (context, _) {
        AppLog.instance.trace("lib/app.dart::_MyAppState.build.closure#1");
        return GetMaterialApp(
          title: '喜牛拉雅',
          navigatorKey: _navigator,
          scaffoldMessengerKey: _messenger,
          navigatorObservers: [
            _playerRoutes,
            _promptRoutes,
            _sentryRoutes,
            _toastRoutes,
          ],
          initialRoute: '/',
          debugShowCheckedModeBanner: false,
          theme: getThemeData(
            seedColor: _appearance.seedColor,
            brightness: Brightness.light,
            oledBlack: _appearance.oledBlack,
          ),
          darkTheme: getThemeData(
            seedColor: _appearance.seedColor,
            brightness: Brightness.dark,
            oledBlack: _appearance.oledBlack,
          ),
          themeMode: _appearance.themeMode,
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          locale: const Locale('zh', 'CN'),
          fallbackLocale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
          scrollBehavior: const CustomScrollBehavior(),
          builder: (context, child) {
            AppLog.instance.trace(
              "lib/app.dart::_MyAppState.build.closure#1.closure#1",
            );
            return MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: AppTextScaler(
                  MediaQuery.textScalerOf(context),
                  _appearance.textScale,
                ),
              ),
              child: ColoredBox(
                color: Theme.of(context).colorScheme.surface,
                child: AppShutdownOverlay(
                  runtime: widget.runtime,
                  windowError: _windowCloseError,
                  onRetry: () {
                    AppLog.instance.trace(
                      "lib/app.dart::_MyAppState.build.closure#1.closure#1.closure#1",
                    );
                    unawaited(onCloseRequested(explicitExit: true));
                  },
                  child: Overlay.wrap(
                    child: ListenableBuilder(
                      listenable: Listenable.merge([
                        _playerRoutes,
                        _promptRoutes,
                        widget.runtime,
                      ]),
                      child: child,
                      builder: (context, child) {
                        AppLog.instance.trace(
                          "lib/app.dart::_MyAppState.build.closure#1.closure#1.closure#2",
                        );
                        return LogUploadPromptHost(
                          navigatorKey: _navigator,
                          canShow: () {
                            AppLog.instance.trace(
                              "lib/app.dart::_MyAppState.build.closure#1.closure#1.closure#2.closure#1",
                            );
                            return !_promptRoutes.hasPopup &&
                                !widget.runtime.closing &&
                                !widget.runtime.restoringBackup &&
                                !widget.runtime.restoreNeedsReload &&
                                _closeWork == null &&
                                !_exitPending &&
                                _closeDialog == null;
                          },
                          child: _buildPlayerLayout(context, child!),
                        );
                      },
                    ),
                  ),
                ),
              ),
            );
          },
          home: PopScope(
            canPop: !Platform.isAndroid,
            onPopInvokedWithResult: (didPop, result) {
              AppLog.instance.trace(
                "lib/app.dart::_MyAppState.build.closure#1.closure#2",
              );

              if (didPop || !Platform.isAndroid) return;
              // 返回键先逐级回退路由；只有真正回到首页根路由时才最小化到后台，
              // 不再走关闭流程（不显示「正在退出…」也不杀进程）。
              final navigator = _navigator.currentState;
              if (navigator != null && navigator.canPop()) {
                unawaited(navigator.maybePop());
                return;
              }
              unawaited(AndroidPlatform.moveTaskToBack());
            },
            child: ShellPage(
              appearance: _appearance,
              runtime: widget.runtime,
              onMiniPlayer: Platform.isWindows
                  ? () {
                      AppLog.instance.trace(
                        "lib/app.dart::_MyAppState.build.closure#1.closure#3",
                      );
                      unawaited(_switchWindow());
                    }
                  : null,
              onTray: Platform.isWindows
                  ? () {
                      AppLog.instance.trace(
                        "lib/app.dart::_MyAppState.build.closure#1.closure#4",
                      );
                      unawaited(_sendToTray());
                    }
                  : null,
            ),
          ),
        );
      },
    );
  }
}

// Lay out the real bar first so the route can measure its current bounds even
// during rotation/font changes. The navigator stays full-size until pop ends.
class _PlayerLayoutDelegate extends MultiChildLayoutDelegate {
  _PlayerLayoutDelegate({required this.reserve}) {
    AppLog.instance.trace('lib/app.dart::_PlayerLayoutDelegate.new');
  }

  /// 0 = 页面占满全屏（播放页展开），1 = 页面底部完整让出播放条高度。
  final double reserve;

  @override
  void performLayout(Size size) {
    AppLog.instance.trace('lib/app.dart::_PlayerLayoutDelegate.performLayout');
    var barHeight = 0.0;
    if (hasChild('player')) {
      barHeight = layoutChild(
        'player',
        BoxConstraints(
          minWidth: size.width,
          maxWidth: size.width,
          maxHeight: size.height,
        ),
      ).height;
      positionChild('player', Offset(0, size.height - barHeight));
    }
    layoutChild(
      'navigator',
      BoxConstraints.tight(
        Size(size.width, size.height - barHeight * reserve.clamp(0.0, 1.0)),
      ),
    );
    positionChild('navigator', Offset.zero);
  }

  @override
  bool shouldRelayout(_PlayerLayoutDelegate oldDelegate) {
    AppLog.instance.trace('lib/app.dart::_PlayerLayoutDelegate.shouldRelayout');
    return reserve != oldDelegate.reserve;
  }
}

class _PlayerRouteObserver extends NavigatorObserver with ChangeNotifier {
  final _routes = <Route<dynamic>>[];
  Route<dynamic>? current;
  bool _disposed = false;
  PlayerPanelRoute? _exitingPlayer;

  PlayerPanelRoute? get playerTransition {
    AppLog.instance.trace(
      'lib/app.dart::_PlayerRouteObserver.playerTransition.get',
    );
    if (_exitingPlayer case final route?) return route;
    for (final route in _routes.reversed) {
      if (route is PageRoute) {
        return route is PlayerPanelRoute ? route : null;
      }
    }
    return null;
  }

  bool get hasChildPage {
    AppLog.instance.trace(
      "lib/app.dart::_PlayerRouteObserver.hasChildPage.get",
    );
    var ordinaryPages = 0;
    for (final route in _routes) {
      if (route is PageRoute && route.settings.name != PlayerPanel.routeName) {
        ordinaryPages++;
      }
    }
    return ordinaryPages > 1;
  }

  /// Settings is a full-screen secondary page and must not share its bottom
  /// edge with the global playback bar.
  bool get topPageHidesPlayer {
    for (final route in _routes.reversed) {
      if (route is PageRoute) {
        final name = route.settings.name ?? '';
        return name == '/settings' || name.startsWith('/settings/');
      }
    }
    return false;
  }

  bool get hasPopup {
    AppLog.instance.trace('lib/app.dart::_PlayerRouteObserver.hasPopup.get');
    return _routes.any((route) {
      AppLog.instance.trace(
        'lib/app.dart::_PlayerRouteObserver.hasPopup.get.closure#1',
      );
      // showLocalPanel 弹出的面板是轻量弹层，不算阻断式弹窗：
      // 面板开着时 dock 播放条必须保持可点击，否则“列表”按钮的
      // 开关交互（再点一次收回）会被 AbsorbPointer 吞掉点击。
      return route is PopupRoute &&
          route.isActive &&
          route.settings.name != kLocalPanelRouteName;
    });
  }

  bool get playerExpanded {
    AppLog.instance.trace(
      "lib/app.dart::_PlayerRouteObserver.playerExpanded.get",
    );

    for (final route in _routes.reversed) {
      if (route is PageRoute)
        return route.settings.name == PlayerPanel.routeName;
    }
    return false;
  }

  void _changed(Route<dynamic>? route) {
    AppLog.instance.trace("lib/app.dart::_PlayerRouteObserver._changed");

    current = route;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      AppLog.instance.trace(
        "lib/app.dart::_PlayerRouteObserver._changed.closure#1",
      );

      if (!_disposed) notifyListeners();
    });
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    AppLog.instance.trace("lib/app.dart::_PlayerRouteObserver.didPush");

    _routes.add(route);
    _changed(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    AppLog.instance.trace("lib/app.dart::_PlayerRouteObserver.didPop");

    if (route is PlayerPanelRoute) {
      _exitingPlayer = route;
      unawaited(
        route.completed.then((_) {
          AppLog.instance.trace(
            'lib/app.dart::_PlayerRouteObserver.didPop.closure#1',
          );
          if (!_disposed && identical(_exitingPlayer, route)) {
            _exitingPlayer = null;
            notifyListeners();
          }
        }),
      );
    }
    _routes.remove(route);
    _changed(previousRoute);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    AppLog.instance.trace("lib/app.dart::_PlayerRouteObserver.didReplace");

    final index = oldRoute == null ? -1 : _routes.indexOf(oldRoute);
    if (index >= 0) {
      if (newRoute == null) {
        _routes.removeAt(index);
      } else {
        _routes[index] = newRoute;
      }
    } else if (newRoute != null) {
      _routes.add(newRoute);
    }
    _changed(identical(current, oldRoute) ? newRoute : current);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    AppLog.instance.trace("lib/app.dart::_PlayerRouteObserver.didRemove");

    _routes.remove(route);
    _changed(identical(current, route) ? previousRoute : current);
  }

  @override
  void dispose() {
    AppLog.instance.trace("lib/app.dart::_PlayerRouteObserver.dispose");

    _disposed = true;
    super.dispose();
  }
}

/// 任何一次页面跳转都把浮层提示收掉：用户离开当前页就不该再看到上一页的提示。
class _ToastRouteObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    AppToast.hide();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    AppToast.hide();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    AppToast.hide();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    AppToast.hide();
  }
}
