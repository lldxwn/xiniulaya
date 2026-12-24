import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../common/theme.dart';
import '../common/widgets/app_controls.dart';
import '../services/app_runtime.dart';
import '../services/app_log.dart';
import '../services/android_background_service.dart';
import '../storage/app_storage.dart';

class DownloadSettingsPage extends StatefulWidget {
  const DownloadSettingsPage({
    required this.runtime,
    this.embedded = false,
    super.key,
  });
  final AppRuntime runtime;

  /// 宽屏（设置页右侧分栏）外层没有导航栏，需要页内标题；
  /// 窄屏是一个带 AppTopBar 的路由，再画一遍标题就重复了。
  final bool embedded;
  @override
  State<DownloadSettingsPage> createState() {
    AppLog.instance.trace(
      "lib/pages/download_settings_page.dart::DownloadSettingsPage.createState",
    );
    return _DownloadSettingsPageState();
  }
}

class _DownloadSettingsPageState extends State<DownloadSettingsPage>
    with WidgetsBindingObserver {
  int _segment = 0;
  String? _error;
  int _pendingSaves = 0;
  bool get _saving {
    AppLog.instance.trace(
      "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._saving.get",
    );
    return _pendingSaves > 0;
  }

  bool _disposing = false;
  Timer? _textSaveTimer;
  final Map<String, Object> _pendingText = {};
  ScaffoldMessengerState? _messenger;
  bool? _batteryExempt;
  bool _requestingBattery = false;
  bool _clearingUrlCache = false;

  @override
  void initState() {
    AppLog.instance.trace(
      "lib/pages/download_settings_page.dart::_DownloadSettingsPageState.initState",
    );

    super.initState();
    if (Platform.isAndroid) {
      WidgetsBinding.instance.addObserver(this);
      _readBatteryStatus();
    }
  }

  @override
  void didChangeDependencies() {
    AppLog.instance.trace(
      "lib/pages/download_settings_page.dart::_DownloadSettingsPageState.didChangeDependencies",
    );

    super.didChangeDependencies();
    _messenger = ScaffoldMessenger.maybeOf(context);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    AppLog.instance.trace(
      "lib/pages/download_settings_page.dart::_DownloadSettingsPageState.didChangeAppLifecycleState",
    );

    if (state != AppLifecycleState.resumed) unawaited(_flushText());
    if (state == AppLifecycleState.resumed) _readBatteryStatus();
  }

  Future<void> _readBatteryStatus() {
    AppLog.instance.trace(
      "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._readBatteryStatus",
    );
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._readBatteryStatus.closure#1",
      );

      try {
        final exempt =
            await AndroidBackgroundService.batteryOptimizationExempt();
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._readBatteryStatus.closure#1.closure#1",
            );
            _batteryExempt = exempt;
          });
      } catch (error, stack) {
        if (!AppLog.instance.errorWasRecorded(error)) {
          AppLog.instance.write(
            AppLogLevel.warning,
            'settings',
            'Reading battery settings failed',
            error: error,
            stackTrace: stack,
            promptUser: false,
          );
        }
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._readBatteryStatus.closure#1.closure#2",
            );
            _error = '无法读取电池优化状态：$error';
          });
      }
    });
  }

  Future<void> _requestBatteryExemption() {
    AppLog.instance.trace(
      "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._requestBatteryExemption",
    );
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._requestBatteryExemption.closure#1",
      );

      if (_requestingBattery) return;
      setState(() {
        AppLog.instance.trace(
          "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._requestBatteryExemption.closure#1.closure#1",
        );
        _requestingBattery = true;
      });
      try {
        await AndroidBackgroundService.requestBatteryOptimizationExemption();
        await _readBatteryStatus();
      } catch (error, stack) {
        if (!AppLog.instance.errorWasRecorded(error)) {
          AppLog.instance.write(
            AppLogLevel.warning,
            'settings',
            'Opening battery settings failed',
            error: error,
            stackTrace: stack,
            promptUser: false,
          );
        }
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._requestBatteryExemption.closure#1.closure#2",
            );
            _error = '无法打开系统电池优化申请：$error';
          });
      } finally {
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._requestBatteryExemption.closure#1.closure#3",
            );
            _requestingBattery = false;
          });
      }
    });
  }

  @override
  void dispose() {
    AppLog.instance.trace(
      "lib/pages/download_settings_page.dart::_DownloadSettingsPageState.dispose",
    );

    _disposing = true;
    unawaited(_flushText());
    if (Platform.isAndroid) WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Map get _settings {
    AppLog.instance.trace(
      "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._settings.get",
    );
    return (widget.runtime.storage.state['settings'] as Map)['download']
            as Map? ??
        const {};
  }

  void _editText(String key, Object? value) {
    AppLog.instance.trace(
      "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._editText",
    );

    if (value == null) {
      _pendingText.remove(key);
    } else {
      _pendingText[key] = value;
    }
    _textSaveTimer?.cancel();
    if (_pendingText.isNotEmpty) {
      _textSaveTimer = Timer(const Duration(milliseconds: 400), () {
        AppLog.instance.trace(
          "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._editText.closure#1",
        );
        unawaited(_flushText());
      });
    }
  }

  Map<String, Object> _takeText() {
    AppLog.instance.trace(
      "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._takeText",
    );

    _textSaveTimer?.cancel();
    final values = Map<String, Object>.from(_pendingText);
    _pendingText.clear();
    return values;
  }

  Future<void> _flushText() {
    AppLog.instance.trace(
      "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._flushText",
    );
    return _save(_takeText());
  }

  Future<void> _set(String key, Object value) {
    AppLog.instance.trace(
      "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._set",
    );
    return _save({..._takeText(), key: value});
  }

  Future<void> _save(Map<String, Object> values) {
    AppLog.instance.trace(
      "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._save",
    );
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._save.closure#1",
      );

      if (values.isEmpty) return;
      ++_pendingSaves;
      if (mounted && !_disposing)
        setState(() {
          AppLog.instance.trace(
            "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._save.closure#1.closure#1",
          );
          _error = null;
        });
      try {
        await widget.runtime.storage.transaction((state) {
          AppLog.instance.trace(
            "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._save.closure#1.closure#2",
          );

          final settings = state['settings'] as Map;
          final download = settings.putIfAbsent('download', () {
            AppLog.instance.trace(
              "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._save.closure#1.closure#2.closure#1",
            );
            return <String, dynamic>{};
          }) as Map;
          download.addAll(values);
        });
        widget.runtime.changed();
      } catch (error, stack) {
        if (!(error is StorageException &&
                const {'too_large', 'secret_in_state'}.contains(error.code)) &&
            !AppLog.instance.errorWasRecorded(error)) {
          AppLog.instance.write(
            AppLogLevel.error,
            'settings',
            'Saving download settings failed',
            error: error,
            stackTrace: stack,
            promptUser: true,
          );
        }
        if (mounted && !_disposing) {
          setState(() {
            AppLog.instance.trace(
              "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._save.closure#1.closure#3",
            );

            _error = '设置保存失败，请重新修改后重试';
          });
        } else if (_messenger?.mounted == true) {
          _messenger!.showSnackBar(
            const SnackBar(content: Text('下载设置保存失败，请返回设置页重试')),
          );
        }
      } finally {
        --_pendingSaves;
        if (mounted && !_disposing)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._save.closure#1.closure#4",
            );
          });
      }
    });
  }

  static String? _filenameError(String? text) {
    AppLog.instance.trace(
      "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._filenameError",
    );

    final value = text ?? '';
    if (value.contains('/') ||
        value.contains(r'\') ||
        value == '.' ||
        value == '..') {
      return '文件名不能包含目录路径，请使用“按专辑建立文件夹”';
    }
    final tokens = RegExp(r'\{([^{}]+)\}').allMatches(value).map((match) {
      AppLog.instance.trace(
        "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._filenameError.closure#1",
      );
      return match[1]!;
    });
    if (value.trim().isEmpty ||
        tokens.any((token) {
          AppLog.instance.trace(
            "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._filenameError.closure#2",
          );
          return !const {
            'index',
            'title',
            'trackId',
            'album',
            'albumId',
          }.contains(token);
        }) ||
        value.replaceAll(RegExp(r'\{[^{}]+\}'), '').contains(RegExp(r'[{}]'))) {
      return '文件名格式包含无效变量，尚未保存';
    }
    return null;
  }

  Future<void> _directory() {
    AppLog.instance.trace(
      "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._directory",
    );
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._directory.closure#1",
      );

      try {
        final directory = await FilePicker.getDirectoryPath(
          dialogTitle: '选择下载目录',
        );
        if (directory != null && mounted)
          await _set('rootDirectory', directory);
      } catch (error, stack) {
        if (!AppLog.instance.errorWasRecorded(error)) {
          AppLog.instance.write(
            AppLogLevel.error,
            'settings',
            'Choosing download directory failed',
            error: error,
            stackTrace: stack,
            promptUser: true,
          );
        }
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._directory.closure#1.closure#1",
            );
            _error = '无法选择下载目录，请重试';
          });
      }
    });
  }

  Future<void> _clearUrlCache() {
    AppLog.instance.trace(
      "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._clearUrlCache",
    );
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._clearUrlCache.closure#1",
      );

      if (_clearingUrlCache) return;
      setState(() {
        AppLog.instance.trace(
          "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._clearUrlCache.closure#1.closure#1",
        );

        _clearingUrlCache = true;
        _error = null;
      });
      try {
        final runtime = widget.runtime;
        await Future.wait([
          runtime.anonymous.clearUrlCache(),
          for (final id in runtime.accounts.accountIds)
            runtime.accounts.clientFor(id).clearUrlCache(),
        ]);
        if (mounted)
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('已清除所有 URL 缓存')));
      } catch (error, stack) {
        if (!AppLog.instance.errorWasRecorded(error)) {
          AppLog.instance.write(
            AppLogLevel.warning,
            'settings',
            'Clearing URL cache failed',
            error: error,
            stackTrace: stack,
            promptUser: false,
          );
        }
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._clearUrlCache.closure#1.closure#2",
            );
            _error = 'URL 缓存清除失败：$error';
          });
      } finally {
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._clearUrlCache.closure#1.closure#3",
            );
            _clearingUrlCache = false;
          });
      }
    });
  }

  Widget _number(String key, int fallback, int minimum, int maximum) {
    AppLog.instance.trace(
      "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._number",
    );
    final palette = AppPalette.of(context);
    return SizedBox(
      width: 88,
      child: TextFormField(
        key: ValueKey(key),
        initialValue: '${_settings[key] ?? fallback}',
        keyboardType: TextInputType.number,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: palette.textPrimary,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
        decoration: InputDecoration(
          isDense: true,
          filled: true,
          fillColor: palette.sunken,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 9,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide.none,
          ),
        ),
        autovalidateMode: AutovalidateMode.onUserInteraction,
        validator: (text) {
          AppLog.instance.trace(
            "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._number.closure#1",
          );
          final value = int.tryParse(text ?? '');
          return value == null || value < minimum || value > maximum
              ? '请输入 $minimum–$maximum 的整数，当前输入尚未保存'
              : null;
        },
        onChanged: (text) {
          AppLog.instance.trace(
            "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._number.closure#2",
          );
          final value = int.tryParse(text);
          _editText(
            key,
            value != null && value >= minimum && value <= maximum
                ? value
                : null,
          );
        },
        onTapOutside: (_) {
          AppLog.instance.trace(
            "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._number.closure#3",
          );
          unawaited(_flushText());
          FocusManager.instance.primaryFocus?.unfocus();
        },
        onFieldSubmitted: (text) {
          AppLog.instance.trace(
            "lib/pages/download_settings_page.dart::_DownloadSettingsPageState._number.closure#4",
          );
          final value = int.tryParse(text);
          if (value != null && value >= minimum && value <= maximum)
            _set(key, value);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/download_settings_page.dart::_DownloadSettingsPageState.build",
    );
    final palette = AppPalette.of(context);
    final rootDir = _settings['rootDirectory'] as String? ?? '首次下载时使用系统下载目录';
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(
          padding: EdgeInsets.all(
            MediaQuery.sizeOf(context).width < 320 ? 8 : 16,
          ),
          children: [
            if (!widget.embedded)
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 6, 2, 4),
                child: Text(
                  '下载设置',
                  style: TextStyle(
                    fontSize: 22,
                    height: 1.28,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -.2,
                    color: palette.textPrimary,
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 0, 2, 12),
              child: Row(
                children: [
                  _DownloadSegment(
                    label: '保存与速度',
                    selected: _segment == 0,
                    onTap: () => setState(() => _segment = 0),
                  ),
                  const SizedBox(width: 6),
                  _DownloadSegment(
                    label: '缓存与后台',
                    selected: _segment == 1,
                    onTap: () => setState(() => _segment = 1),
                  ),
                  const Spacer(),
                  Text(
                    '${_segment + 1}/2',
                    style: TextStyle(
                      fontSize: 10,
                      height: 1.2,
                      color: palette.textFaint,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 0, 2, 14),
              child: Text(
                _segment == 0 ? '目录、命名、并发与音质；有效输入会自动保存。' : '缓存、后台运行与系统实际生效值。',
                style: TextStyle(
                  fontSize: 10,
                  height: 1.7,
                  color: palette.textFaint,
                ),
              ),
            ),
            if (_saving)
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: LinearProgressIndicator(),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Container(
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFDF3F2),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: const Color(0xFFB03A32).withValues(alpha: .14),
                    ),
                  ),
                  child: Text(
                    _error!,
                    style: const TextStyle(
                      fontSize: 12,
                      height: 1.6,
                      color: Color(0xFF9E3329),
                    ),
                  ),
                ),
              ),
            if (_segment == 0)
              AppGroup(
                title: '保存位置',
                children: [
                  AppFieldRow(
                    title: '下载目录',
                    caption: rootDir,
                    onTap: _directory,
                    child: Icon(
                      Icons.chevron_right,
                      color: palette.textFaint,
                      size: 20,
                    ),
                  ),
                  AppFieldRow(
                    title: '按专辑建立文件夹',
                    child: Switch(
                      value: _settings['albumFolders'] as bool? ?? true,
                      onChanged: (value) {
                        AppLog.instance.trace(
                          "lib/pages/download_settings_page.dart::_DownloadSettingsPageState.build.closure#1",
                        );
                        _set('albumFolders', value);
                      },
                    ),
                  ),
                ],
              ),
            const SizedBox(height: 12),
            if (_segment == 0)
              AppGroup(
                title: '速度与空间',
                children: [
                  AppFieldRow(
                    title: '同时下载数量',
                    caption: '1–6',
                    child: _number('parallelism', 3, 1, 6),
                  ),
                  AppFieldRow(
                    title: '限流重试上限',
                    caption: '0–1000',
                    child: _number('retryLimit', 3, 0, 1000),
                  ),
                  AppFieldRow(
                    title: '最低剩余空间（MiB）',
                    caption: '512–1048576',
                    child: _number('minimumFreeMiB', 512, 512, 1048576),
                  ),
                  AppFieldRow(
                    title: '音质',
                    child: DropdownButton<String>(
                      value: _settings['quality'] as String? ?? 'auto',
                      isDense: true,
                      underline: const SizedBox.shrink(),
                      borderRadius: BorderRadius.circular(8),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: palette.textPrimary,
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'auto',
                          child: Text('自动（最高音质）'),
                        ),
                        DropdownMenuItem(
                          value: 'm4a_128',
                          child: Text('M4A 128'),
                        ),
                        DropdownMenuItem(
                          value: 'm4a_64',
                          child: Text('M4A 64'),
                        ),
                        DropdownMenuItem(
                          value: 'mp3_64',
                          child: Text('MP3 64'),
                        ),
                        DropdownMenuItem(
                          value: 'mp3_32',
                          child: Text('MP3 32'),
                        ),
                        DropdownMenuItem(
                          value: 'm4a_24',
                          child: Text('M4A 24'),
                        ),
                      ],
                      onChanged: (value) {
                        AppLog.instance.trace(
                          "lib/pages/download_settings_page.dart::_DownloadSettingsPageState.build.closure#2",
                        );
                        if (value != null) _set('quality', value);
                      },
                    ),
                  ),
                ],
                note: '限流后至少等待 5 分钟；0 表示不自动重试。',
              ),
            const SizedBox(height: 12),
            if (_segment == 0)
              AppGroup(
                title: '文件名',
                children: [
                  AppFieldRow(
                    title: '文件名格式',
                    caption: '{index} {title} {trackId} {album} {albumId}',
                    child: SizedBox(
                      width: 150,
                      child: TextFormField(
                        key: const ValueKey('filenamePattern'),
                        initialValue:
                            _settings['filenamePattern'] ==
                                '{index} - {title} [{trackId}]'
                            ? '{index} - {title}'
                            : _settings['filenamePattern'] as String? ??
                                  '{index} - {title}',
                        textAlign: TextAlign.end,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: palette.textPrimary,
                        ),
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: '{index} - {title}',
                          hintStyle: TextStyle(
                            fontSize: 11.5,
                            color: palette.textFaint,
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 9,
                          ),
                          filled: true,
                          fillColor: palette.sunken,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide.none,
                          ),
                        ),
                        autovalidateMode: AutovalidateMode.onUserInteraction,
                        validator: _filenameError,
                        onChanged: (value) {
                          AppLog.instance.trace(
                            "lib/pages/download_settings_page.dart::_DownloadSettingsPageState.build.closure#3",
                          );
                          _editText(
                            'filenamePattern',
                            _filenameError(value) == null ? value : null,
                          );
                        },
                        onTapOutside: (_) {
                          AppLog.instance.trace(
                            "lib/pages/download_settings_page.dart::_DownloadSettingsPageState.build.closure#4",
                          );
                          unawaited(_flushText());
                          FocusManager.instance.primaryFocus?.unfocus();
                        },
                        onFieldSubmitted: (value) {
                          AppLog.instance.trace(
                            "lib/pages/download_settings_page.dart::_DownloadSettingsPageState.build.closure#5",
                          );
                          if (_filenameError(value) == null) {
                            _set('filenamePattern', value);
                          }
                        },
                      ),
                    ),
                  ),
                  AppFieldRow(
                    title: '同名文件',
                    child: DropdownButton<String>(
                      value: _settings['conflict'] == 'overwrite'
                          ? 'overwrite'
                          : 'number',
                      isDense: true,
                      underline: const SizedBox.shrink(),
                      borderRadius: BorderRadius.circular(8),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: palette.textPrimary,
                      ),
                      items: const [
                        DropdownMenuItem(value: 'number', child: Text('自动加编号')),
                        DropdownMenuItem(value: 'overwrite', child: Text('替换')),
                      ],
                      onChanged: (value) {
                        AppLog.instance.trace(
                          "lib/pages/download_settings_page.dart::_DownloadSettingsPageState.build.closure#6",
                        );
                        if (value != null) _set('conflict', value);
                      },
                    ),
                  ),
                ],
              ),
            const SizedBox(height: 12),
            if (_segment == 1)
              AppGroup(
                title: '播放与下载',
                children: [
                  AppFieldRow(
                    title: '暂停播放时同步暂停下载',
                    child: Switch(
                      value:
                          _settings['pauseDownloadWithPlayback'] as bool? ??
                          false,
                      onChanged: (value) {
                        AppLog.instance.trace(
                          "lib/pages/download_settings_page.dart::_DownloadSettingsPageState.build.closure#7",
                        );
                        _set('pauseDownloadWithPlayback', value);
                      },
                    ),
                  ),
                  AppFieldRow(
                    title: '定时结束后继续下载',
                    child: Switch(
                      value:
                          _settings['continueDownloadAfterSleep'] as bool? ??
                          false,
                      onChanged: (value) {
                        AppLog.instance.trace(
                          "lib/pages/download_settings_page.dart::_DownloadSettingsPageState.build.closure#8",
                        );
                        _set('continueDownloadAfterSleep', value);
                      },
                    ),
                  ),
                ],
              ),
            const SizedBox(height: 12),
            if (_segment == 1)
              AppGroup(
                title: '缓存',
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '播放地址缓存',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w500,
                            color: palette.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '清除所有账号及匿名播放地址，下次使用时重新获取；不删除已下载音频。',
                          style: TextStyle(
                            fontSize: 11.5,
                            height: 1.4,
                            color: palette.textFaint,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: OutlinedButton.icon(
                            onPressed: _clearingUrlCache
                                ? null
                                : _clearUrlCache,
                            icon: const Icon(Icons.delete_outline, size: 18),
                            label: Text(
                              _clearingUrlCache ? '正在清除…' : '清除所有 URL 缓存',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            if (Platform.isAndroid) ...[
              const SizedBox(height: 12),
              if (_segment == 1)
                AppGroup(
                  title: '电池优化',
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '后台运行 / 电池优化',
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w500,
                              color: palette.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            _batteryExempt == null
                                ? '正在读取系统状态…'
                                : _batteryExempt!
                                ? '已忽略电池优化。下载仍受系统后台启动限制和 Android 15+ 下载服务时限约束。'
                                : '尚未忽略电池优化。下载时使用进度通知；系统仍可能限制后台运行。',
                            style: TextStyle(
                              fontSize: 11.5,
                              height: 1.5,
                              color: palette.textFaint,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: OutlinedButton.icon(
                              onPressed:
                                  _requestingBattery || _batteryExempt != false
                                  ? null
                                  : _requestBatteryExemption,
                              icon: const Icon(Icons.open_in_new, size: 18),
                              label: Text(
                                _batteryExempt == true ? '已获系统豁免' : '申请忽略电池优化',
                              ),
                            ),
                          ),
                          ValueListenableBuilder<String?>(
                            valueListenable: AndroidBackgroundService.error,
                            builder: (context, message, _) {
                              AppLog.instance.trace(
                                "lib/pages/download_settings_page.dart::_DownloadSettingsPageState.build.closure#9",
                              );
                              return message == null
                                  ? const SizedBox.shrink()
                                  : Padding(
                                      padding: const EdgeInsets.only(top: 8),
                                      child: Text(
                                        message,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: palette.accent,
                                        ),
                                      ),
                                    );
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
            ],
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

/// 下载设置里的两段切换：30dp 胶囊，选中浅朱底。
class _DownloadSegment extends StatelessWidget {
  const _DownloadSegment({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Material(
      color: selected ? palette.accentSoft : palette.sunken,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 13),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              height: 1.2,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? palette.accent : palette.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}
