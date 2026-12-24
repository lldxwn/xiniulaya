import 'dart:ffi' show Abi;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import '../app.dart';
import '../common/theme.dart';
import '../common/widgets/app_icon.dart';
import '../common/widgets/log_upload_prompt_host.dart';
import '../storage/app_storage.dart';
import '../storage/flutter_credential_store.dart';
import '../services/app_runtime.dart';
import '../services/account_service.dart';
import '../services/app_log.dart';
import '../services/startup_directory.dart';

class StartupPage extends StatefulWidget {
  const StartupPage({required this.arguments, super.key});
  final List<String> arguments;

  @override
  State<StartupPage> createState() {
    AppLog.instance.trace(
      "lib/pages/startup_page.dart::StartupPage.createState",
    );
    return _StartupPageState();
  }
}

class _StartupPageState extends State<StartupPage> {
  final _navigator = GlobalKey<NavigatorState>();
  final _promptRoutes = LogUploadPromptObserver();
  final _sentryRoutes = SentryNavigatorObserver();
  AppRuntime? _runtime;
  String? _directory;
  String? _error;
  bool _opening = false;
  ThemeMode _themeMode = ThemeMode.system;
  Color _seedColor = const Color(AppAppearance.defaultSeedColor);
  double _textScale = 1;
  bool _oledBlack = false;
  String _versionLine = '';

  @override
  void initState() {
    AppLog.instance.trace(
      "lib/pages/startup_page.dart::_StartupPageState.initState",
    );

    super.initState();
    _loadVersion();
    _open();
  }

  Future<void> _loadVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (!mounted) return;
      setState(() {
        _versionLine = '${info.version} (${info.buildNumber}) · ${_abiLabel()}';
      });
    } catch (_) {
      // 版本行只是脚注，取不到就不显示，不影响启动。
    }
  }

  String _abiLabel() {
    try {
      if (defaultTargetPlatform != TargetPlatform.android) return 'desktop';
      return switch (Abi.current()) {
        Abi.androidArm64 => 'arm64-v8a',
        Abi.androidArm => 'armeabi-v7a',
        Abi.androidX64 => 'x86_64',
        Abi.androidIA32 => 'x86',
        _ => 'android',
      };
    } catch (_) {
      return 'android';
    }
  }

  Future<void> _open([String? selected]) {
    AppLog.instance.trace(
      "lib/pages/startup_page.dart::_StartupPageState._open",
    );
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/pages/startup_page.dart::_StartupPageState._open.closure#1",
      );

      if (_opening) return;
      setState(() {
        AppLog.instance.trace(
          "lib/pages/startup_page.dart::_StartupPageState._open.closure#1.closure#1",
        );

        _opening = true;
        _error = null;
      });
      AppStorage? candidate;
      var invalidDirectoryArgument = false;
      try {
        if (selected != null) _directory = selected;
        if (_directory == null) {
          try {
            _directory = startupDataDirectory(widget.arguments);
          } on FormatException {
            invalidDirectoryArgument = true;
            rethrow;
          }
          _directory ??= (await getApplicationSupportDirectory()).path;
        }
        candidate = await AppStorage.open(_directory!);
        AppRuntime.applyLogSettings(candidate.state['settings'] as Map);
        // Validate persisted presentation values before leaving recovery UI.
        final appearance = AppAppearance(candidate);
        if (mounted) {
          setState(() {
            AppLog.instance.trace(
              "lib/pages/startup_page.dart::_StartupPageState._open.closure#1.closure#2",
            );

            _themeMode = appearance.themeMode;
            _seedColor = appearance.seedColor;
            _textScale = appearance.textScale;
            _oledBlack = appearance.oledBlack;
          });
        }
        appearance.dispose();
        final runtime = AppRuntime(
          storage: candidate,
          secrets: FlutterCredentialStore(),
        );
        await runtime.load();
        if (!mounted) {
          await candidate.close();
          return;
        }
        setState(() {
          AppLog.instance.trace(
            "lib/pages/startup_page.dart::_StartupPageState._open.closure#1.closure#3",
          );

          _runtime = runtime;
        });
      } catch (error, stackTrace) {
        final expected =
            (error is StorageException &&
                const {'directory', 'locked'}.contains(error.code)) ||
            invalidDirectoryArgument;
        if (!expected) {
          if (!AppLog.instance.errorWasRecorded(error)) {
            AppLog.instance.write(
              AppLogLevel.error,
              'startup',
              '无法打开资料目录',
              error: error,
              stackTrace: stackTrace,
              promptUser: true,
            );
          }
          AppLog.instance.requestUploadPrompt();
        }
        try {
          await candidate?.close();
        } catch (cleanupError, cleanupStack) {
          AppLog.instance.write(
            AppLogLevel.warning,
            'startup',
            '启动失败后的资料清理未完成',
            error: cleanupError,
            stackTrace: cleanupStack,
            promptUser: false,
          );
        } finally {
          await AppLog.instance.flush();
        }
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/startup_page.dart::_StartupPageState._open.closure#1.closure#4",
            );

            _error =
                error is StorageException ||
                    error is FormatException ||
                    error is AccountException
                ? error.toString()
                : '无法打开资料目录，请检查目录权限后重试';
          });
      } finally {
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/startup_page.dart::_StartupPageState._open.closure#1.closure#5",
            );

            _opening = false;
          });
      }
    });
  }

  Future<void> _choose() {
    AppLog.instance.trace(
      "lib/pages/startup_page.dart::_StartupPageState._choose",
    );
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/pages/startup_page.dart::_StartupPageState._choose.closure#1",
      );

      try {
        final value = await FilePicker.getDirectoryPath(dialogTitle: '选择资料目录');
        if (value != null && mounted) await _open(value);
      } catch (error, stack) {
        if (!AppLog.instance.errorWasRecorded(error)) {
          AppLog.instance.write(
            AppLogLevel.error,
            'startup',
            'Choosing profile directory failed',
            error: error,
            stackTrace: stack,
            promptUser: true,
          );
        }
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/startup_page.dart::_StartupPageState._choose.closure#1.closure#1",
            );
            _error = '无法选择资料目录，请重试';
          });
      }
    });
  }

  @override
  void dispose() {
    AppLog.instance.trace(
      "lib/pages/startup_page.dart::_StartupPageState.dispose",
    );

    _promptRoutes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/startup_page.dart::_StartupPageState.build",
    );

    if (_runtime case final runtime?) return MyApp(runtime: runtime);
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: '喜牛拉雅',
      navigatorKey: _navigator,
      navigatorObservers: [_promptRoutes, _sentryRoutes],
      initialRoute: '/startup/recovery',
      theme: getThemeData(
        seedColor: _seedColor,
        brightness: Brightness.light,
        oledBlack: _oledBlack,
      ),
      darkTheme: getThemeData(
        seedColor: _seedColor,
        brightness: Brightness.dark,
        oledBlack: _oledBlack,
      ),
      themeMode: _themeMode,
      builder: (context, child) {
        AppLog.instance.trace(
          "lib/pages/startup_page.dart::_StartupPageState.build.closure#1",
        );
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: AppTextScaler(
              MediaQuery.textScalerOf(context),
              _textScale,
            ),
          ),
          child: ListenableBuilder(
            listenable: _promptRoutes,
            builder: (context, _) {
              AppLog.instance.trace(
                "lib/pages/startup_page.dart::_StartupPageState.build.closure#1.closure#1",
              );
              return LogUploadPromptHost(
                navigatorKey: _navigator,
                canShow: () {
                  AppLog.instance.trace(
                    "lib/pages/startup_page.dart::_StartupPageState.build.closure#1.closure#1.closure#1",
                  );
                  return !_opening && _error != null && !_promptRoutes.hasPopup;
                },
                exportCurrent: true,
                child: child!,
              );
            },
          ),
        );
      },
      routes: {
        '/startup/recovery': (_) {
          AppLog.instance.trace(
            "lib/pages/startup_page.dart::_StartupPageState.build.closure#2",
          );
          if (_error == null) {
            return _SplashView(opening: _opening, versionLine: _versionLine);
          }
          return _RecoveryView(
            error: _error!,
            directory: _directory,
            opening: _opening,
            onRetry: () {
              AppLog.instance.trace(
                "lib/pages/startup_page.dart::_StartupPageState.build.closure#2.closure#1",
              );
              _open();
            },
            onChoose: _choose,
          );
        },
      },
    );
  }
}

/// 36 号页面第一态：启动页不是一张 Logo 图，它要说明「正在载入资料」。
class _SplashView extends StatelessWidget {
  const _SplashView({required this.opening, required this.versionLine});

  final bool opening;
  final String versionLine;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Scaffold(
      body: DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(0, -1),
            radius: 1.25,
            colors: [
              Color.alphaBlend(
                palette.accent.withValues(alpha: .07),
                palette.bg,
              ),
              palette.bg,
            ],
            stops: const [0, .58],
          ),
        ),
        child: SafeArea(
          child: Stack(
            children: [
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(24),
                      child: Image.asset(
                        'assets/branding/logo.png',
                        width: 92,
                        height: 92,
                        filterQuality: FilterQuality.high,
                      ),
                    ),
                    const SizedBox(height: 22),
                    Text(
                      '喜牛拉雅',
                      style: TextStyle(
                        fontSize: 25,
                        height: 1.2,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 1,
                        color: palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 7),
                    Text(
                      'XI NIU LA YA',
                      style: TextStyle(
                        fontSize: 10,
                        height: 1.2,
                        letterSpacing: 1.4,
                        fontWeight: FontWeight.w500,
                        color: palette.textFaint,
                      ),
                    ),
                    const SizedBox(height: 30),
                    SizedBox(
                      width: 132,
                      height: 3,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: ColoredBox(
                          color: palette.hairlineStrong.withValues(alpha: .55),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: LayoutBuilder(
                              builder: (context, constraints) {
                                return TweenAnimationBuilder<double>(
                                  tween: Tween(begin: .06, end: .92),
                                  duration: const Duration(seconds: 4),
                                  curve: Curves.easeOutCubic,
                                  builder: (context, value, _) => Container(
                                    width: 132 * value,
                                    color: palette.accent,
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      opening ? '正在载入资料…' : '正在整理界面…',
                      style: TextStyle(
                        fontSize: 9.5,
                        height: 1.4,
                        color: palette.textFaint,
                      ),
                    ),
                  ],
                ),
              ),
              if (versionLine.isNotEmpty)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 28,
                  child: Text(
                    versionLine,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 8.5,
                      height: 1.4,
                      letterSpacing: .6,
                      color: palette.textFaint.withValues(alpha: .8),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 36 号页面第二态：失败时要说清是权限还是目录不可用。
class _RecoveryView extends StatelessWidget {
  const _RecoveryView({
    required this.error,
    required this.directory,
    required this.opening,
    required this.onRetry,
    required this.onChoose,
  });

  final String error;
  final String? directory;
  final bool opening;
  final VoidCallback onRetry;
  final VoidCallback onChoose;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final path = directory ?? '—';
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
              children: [
                Container(
                  width: 46,
                  height: 46,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: palette.accentSoft,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: AppIcon('i-info', size: 22, color: palette.accent),
                ),
                const SizedBox(height: 16),
                Text(
                  '无法打开资料目录',
                  style: TextStyle(
                    fontSize: 20,
                    height: 1.4,
                    fontWeight: FontWeight.w600,
                    color: palette.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  error,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.9,
                    color: palette.textSecondary,
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                  decoration: BoxDecoration(
                    color: palette.raised,
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(color: palette.hairline),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '原目录',
                        style: TextStyle(
                          fontSize: 8.5,
                          letterSpacing: .5,
                          height: 1.4,
                          color: palette.textFaint,
                        ),
                      ),
                      const SizedBox(height: 5),
                      SelectableText(
                        path,
                        style: TextStyle(
                          fontSize: 9.5,
                          height: 1.7,
                          color: palette.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Icon(
                            Icons.lock_outline_rounded,
                            size: 12,
                            color: palette.accent,
                          ),
                          const SizedBox(width: 5),
                          Expanded(
                            child: Text(
                              '目录不可写 · 原目录里的音频与缓存不会自动复制',
                              style: TextStyle(
                                fontSize: 9,
                                height: 1.5,
                                color: palette.accent,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  '可选目录',
                  style: TextStyle(
                    fontSize: 10,
                    height: 1.4,
                    fontWeight: FontWeight.w600,
                    color: palette.textFaint,
                  ),
                ),
                const SizedBox(height: 8),
                _RecoveryTile(
                  icon: 'i-archive',
                  title: '应用专属目录',
                  subtitle: '无需权限，卸载后一并删除',
                  trailing: _RecommendTag(palette: palette),
                ),
                const SizedBox(height: 6),
                _RecoveryTile(
                  icon: 'i-shelf',
                  title: '其他文件夹',
                  subtitle: '通过系统文件选择器授权',
                  onTap: opening ? null : onChoose,
                  trailing: AppIcon(
                    'i-chev',
                    size: 16,
                    color: palette.textFaint,
                  ),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  height: 46,
                  child: FilledButton(
                    onPressed: opening ? null : onRetry,
                    style: FilledButton.styleFrom(
                      backgroundColor: palette.accent,
                      foregroundColor: palette.onAccent,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(11),
                      ),
                      textStyle: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    child: Text(opening ? '正在重试…' : '重试'),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 42,
                  child: OutlinedButton(
                    onPressed: opening ? null : onChoose,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: palette.textPrimary,
                      side: BorderSide(color: palette.hairlineStrong),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(11),
                      ),
                      textStyle: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    child: const Text('选择其他资料目录'),
                  ),
                ),
                const SizedBox(height: 22),
                Text(
                  '这个目录存什么',
                  style: TextStyle(
                    fontSize: 10,
                    height: 1.4,
                    fontWeight: FontWeight.w600,
                    color: palette.textFaint,
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  decoration: BoxDecoration(
                    color: palette.raised,
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(color: palette.hairline),
                  ),
                  child: Column(
                    children: [
                      _NoteRow(text: '音频、缓存与下载都在这里', palette: palette),
                      Divider(height: 1, color: palette.hairline),
                      _NoteRow(text: '换目录后旧音频不会自动复制', palette: palette),
                      Divider(height: 1, color: palette.hairline),
                      _NoteRow(text: '卸载前请先导出备份', palette: palette),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  '启动失败后的资料清理未完成时，会再提示一次。',
                  style: TextStyle(
                    fontSize: 9,
                    height: 1.6,
                    color: palette.textFaint,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RecoveryTile extends StatelessWidget {
  const _RecoveryTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.trailing,
    this.onTap,
  });

  final String icon;
  final String title;
  final String subtitle;
  final Widget trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Material(
      color: palette.raised,
      borderRadius: BorderRadius.circular(13),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(13),
        child: Container(
          constraints: const BoxConstraints(minHeight: 54),
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(13),
            border: Border.all(color: palette.hairline),
          ),
          child: Row(
            children: [
              Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: palette.sunken,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: AppIcon(icon, size: 16, color: palette.textSecondary),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.3,
                        fontWeight: FontWeight.w500,
                        color: palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 9.5,
                        height: 1.4,
                        color: palette.textFaint,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              trailing,
            ],
          ),
        ),
      ),
    );
  }
}

class _RecommendTag extends StatelessWidget {
  const _RecommendTag({required this.palette});
  final AppPalette palette;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: palette.accentSoft,
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        '推荐',
        style: TextStyle(
          fontSize: 8.5,
          height: 1.2,
          fontWeight: FontWeight.w600,
          color: palette.accent,
        ),
      ),
    );
  }
}

class _NoteRow extends StatelessWidget {
  const _NoteRow({required this.text, required this.palette});
  final String text;
  final AppPalette palette;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(13, 10, 13, 10),
      child: Row(
        children: [
          AppIcon('i-doc', size: 14, color: palette.textFaint),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 11,
                height: 1.5,
                color: palette.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
