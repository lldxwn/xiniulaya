import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../common/theme.dart';
import '../common/widgets/app_icon.dart';
import '../common/widgets/app_controls.dart';
import '../common/widgets/confirmation_dialog.dart';
import '../services/app_log.dart';
import '../services/app_runtime.dart';
import '../services/error_reporting.dart';
import '../services/log_export.dart';
import '../storage/app_storage.dart';

class DeveloperSettingsPage extends StatefulWidget {
  const DeveloperSettingsPage({
    required this.runtime,
    this.embedded = false,
    super.key,
  });

  final AppRuntime runtime;

  /// 宽屏（设置页右侧分栏）外层没有导航栏，需要页内标题；
  /// 窄屏是一个带 AppTopBar 的路由，再画一遍标题就重复了。
  final bool embedded;

  @override
  State<DeveloperSettingsPage> createState() {
    AppLog.instance.trace(
      "lib/pages/developer_settings_page.dart::DeveloperSettingsPage.createState",
    );
    return _DeveloperSettingsPageState();
  }
}

class _DeveloperSettingsPageState extends State<DeveloperSettingsPage> {
  final _log = AppLog.instance;
  List<LogSession> _sessions = const [];
  String? _selected;
  String? _error;
  bool _busy = false;
  bool _leaving = false;

  bool _canContinueExport() {
    AppLog.instance.trace(
      "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState._canContinueExport",
    );
    return mounted && !_leaving;
  }

  @override
  void initState() {
    AppLog.instance.trace(
      "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState.initState",
    );

    super.initState();
    _refresh();
  }

  Future<void> _refresh() {
    AppLog.instance.trace(
      "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState._refresh",
    );
    return _log.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState._refresh.closure#1",
      );

      if (_busy) return;
      setState(() {
        AppLog.instance.trace(
          "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState._refresh.closure#1.closure#1",
        );

        _busy = true;
        _error = null;
      });
      try {
        await _log.flush();
        final sessions = (await _log.sessions())
            .take(7)
            .toList(growable: false);
        if (!mounted) return;
        setState(() {
          AppLog.instance.trace(
            "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState._refresh.closure#1.closure#2",
          );

          _sessions = sessions;
          if (!sessions.any((session) {
            AppLog.instance.trace(
              "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState._refresh.closure#1.closure#2.closure#1",
            );
            return session.fileName == _selected;
          })) {
            _selected =
                sessions
                    .where((session) {
                      AppLog.instance.trace(
                        "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState._refresh.closure#1.closure#2.closure#2",
                      );
                      return session.isCurrent;
                    })
                    .firstOrNull
                    ?.fileName ??
                sessions.firstOrNull?.fileName;
          }
        });
      } catch (error, stack) {
        if (!_log.errorWasRecorded(error)) {
          _log.write(
            AppLogLevel.warning,
            'log_export',
            'Reading log sessions failed',
            error: error,
            stackTrace: stack,
            promptUser: false,
          );
        }
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState._refresh.closure#1.closure#3",
            );
            _error = '无法读取日志会话：$error';
          });
      } finally {
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState._refresh.closure#1.closure#4",
            );
            _busy = false;
          });
      }
    });
  }

  Future<void> _save(String key, Object value) {
    AppLog.instance.trace(
      "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState._save",
    );
    return _log.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState._save.closure#1",
      );

      if (_busy) return;
      setState(() {
        AppLog.instance.trace(
          "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState._save.closure#1.closure#1",
        );

        _busy = true;
        _error = null;
      });
      try {
        await widget.runtime.storage.transaction((state) {
          AppLog.instance.trace(
            "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState._save.closure#1.closure#2",
          );

          final settings = state['settings'] as Map;
          final existing = settings['development'];
          final development = existing is Map ? existing : <String, dynamic>{};
          development[key] = value;
          settings['development'] = development;
        });
        AppRuntime.applyLogSettings(
          widget.runtime.storage.state['settings'] as Map,
        );
        widget.runtime.changed();
        _log.write(
          AppLogLevel.info,
          'settings',
          '开发设置已保存',
          data: {'key': key, 'value': value},
        );
      } catch (error, stack) {
        if (!(error is StorageException &&
                const {'too_large', 'secret_in_state'}.contains(error.code)) &&
            !_log.errorWasRecorded(error)) {
          _log.write(
            AppLogLevel.error,
            'settings',
            'Saving developer settings failed',
            error: error,
            stackTrace: stack,
            promptUser: true,
          );
        }
        if (mounted) {
          setState(() {
            AppLog.instance.trace(
              "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState._save.closure#1.closure#3",
            );
            _error = '设置保存失败，原设置已保留：$error';
          });
        }
      } finally {
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState._save.closure#1.closure#4",
            );
            _busy = false;
          });
      }
    });
  }

  Future<void> _export({required bool clipboard}) {
    AppLog.instance.trace(
      "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState._export",
    );
    return _log.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState._export.closure#1",
      );

      if (_busy || !_canContinueExport()) return;
      final session = _sessions.where((session) {
        AppLog.instance.trace(
          "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState._export.closure#1.closure#1",
        );
        return session.fileName == _selected;
      }).firstOrNull;
      if (session == null) return;
      setState(() {
        AppLog.instance.trace(
          "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState._export.closure#1.closure#2",
        );

        _busy = true;
        _error = null;
      });
      try {
        if (clipboard) {
          final snapshot = await _log.snapshot(session.fileName);
          try {
            if (!_canContinueExport()) return;
            if (!snapshot.canCopyToClipboard(android: Platform.isAndroid)) {
              throw StateError('日志过大，无法完整复制，请导出到文件');
            }
            final text = await snapshot.readForClipboard(
              android: Platform.isAndroid,
            );
            if (!_canContinueExport()) return;
            await Clipboard.setData(ClipboardData(text: text));
            if (_canContinueExport()) _message('日志已复制');
          } finally {
            try {
              await snapshot.dispose();
            } catch (error, stack) {
              _log.write(
                AppLogLevel.warning,
                'log_export',
                'Cleaning clipboard log snapshot failed',
                error: error,
                stackTrace: stack,
                promptUser: false,
              );
            }
          }
        } else {
          final destination = await exportLogSession(
            session,
            canStart: _canContinueExport,
          );
          if (destination != null && _canContinueExport()) _message('日志已导出');
        }
      } catch (error, stack) {
        if (!_canContinueExport()) return;
        if (!_log.errorWasRecorded(error)) {
          _log.write(
            AppLogLevel.warning,
            'log_export',
            'Exporting log failed',
            error: error,
            stackTrace: stack,
            promptUser: false,
          );
        }
        if (mounted) {
          setState(() {
            AppLog.instance.trace(
              "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState._export.closure#1.closure#3",
            );

            _error = error is StateError
                ? '${error.message}'
                : '${clipboard ? '复制' : '导出'}日志失败：$error';
          });
        }
      } finally {
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState._export.closure#1.closure#4",
            );
            _busy = false;
          });
      }
    });
  }

  void _message(String message) {
    AppLog.instance.trace(
      "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState._message",
    );

    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  static String _size(int bytes) {
    AppLog.instance.trace(
      "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState._size",
    );

    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KiB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MiB';
  }

  bool _selectedIsCurrent() {
    return _sessions.any((session) {
      AppLog.instance.trace(
        "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState._selectedIsCurrent.closure#1",
      );
      return session.fileName == _selected && session.isCurrent;
    });
  }

  Future<void> _deleteSelected() {
    AppLog.instance.trace(
      "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState._deleteSelected",
    );
    return _log.runWithErrorScope(() async {
      final name = _selected;
      if (_busy || name == null || _selectedIsCurrent()) return;
      if (!await showConfirmationDialog(
        context,
        const Text('删除此日志文件？'),
        confirmLabel: '删除',
      )) {
        return;
      }
      if (!mounted) return;
      setState(() {
        _busy = true;
        _error = null;
      });
      var removed = false;
      try {
        removed = await _log.deleteSession(name);
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      if (!mounted) return;
      if (!removed) {
        setState(() => _error = '删除日志失败');
        return;
      }
      _message('已删除所选日志');
      await _refresh();
    });
  }

  Future<void> _clearHistory() {
    AppLog.instance.trace(
      "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState._clearHistory",
    );
    return _log.runWithErrorScope(() async {
      if (_busy) return;
      final count = _sessions.where((session) {
        AppLog.instance.trace(
          "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState._clearHistory.closure#1",
        );
        return !session.isCurrent;
      }).length;
      if (count == 0) return;
      if (!await showConfirmationDialog(
        context,
        Text('清空 $count 个历史日志文件？'),
        content: const Text('本次运行正在使用的日志会保留。'),
        confirmLabel: '清空',
      )) {
        return;
      }
      if (!mounted) return;
      setState(() {
        _busy = true;
        _error = null;
      });
      var removed = 0;
      try {
        removed = await _log.clearHistory();
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      if (!mounted) return;
      _message(removed > 0 ? '已清空 $removed 个历史日志' : '没有可清空的日志');
      await _refresh();
    });
  }

  static String _sessionLabel(LogSession session) {
    AppLog.instance.trace(
      "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState._sessionLabel",
    );

    final time = session.startedAt.toLocal().toString().split('.').first;
    return '${session.isCurrent ? '本次运行 · ' : ''}$time · ${_size(session.byteLength)}';
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState.build",
    );

    final content = ListenableBuilder(
      listenable: widget.runtime,
      builder: (context, _) {
        AppLog.instance.trace(
          "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState.build.closure#1",
        );
        return StreamBuilder<void>(
          stream: _log.status,
          builder: (context, _) {
            AppLog.instance.trace(
              "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState.build.closure#1.closure#1",
            );
            final palette = AppPalette.of(context);
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (widget.embedded)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(2, 6, 2, 4),
                        child: Text(
                          '开发设置',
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
                      padding: const EdgeInsets.fromLTRB(2, 0, 2, 16),
                      child: Text(
                        '运行日志与错误报告',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: palette.textFaint,
                        ),
                      ),
                    ),
                    if (_busy)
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
                              color: const Color(0xFFB03A32)
                                  .withValues(alpha: .14),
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
                    AppGroup(
                      title: '运行日志',
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: Column(
                            children: [
                              for (final entry in const [
                                (AppLogLevel.debug, '详细', '记录请求与状态'),
                                (AppLogLevel.info, '普通', '日常排查够用'),
                                (AppLogLevel.error, '仅错误', '最省空间'),
                              ])
                                _LogLevelRow(
                                  label: entry.$2,
                                  hint: entry.$3,
                                  selected: entry.$1 == AppLogLevel.error
                                      ? _log.level.index >=
                                            AppLogLevel.error.index
                                      : _log.level == entry.$1,
                                  onTap: _busy
                                      ? null
                                      : () => _save('logLevel', entry.$1.name),
                                ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 2, 20, 6),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              '共 ${_sessions.length} 个文件 · 合计 ${_size(_sessions.fold<int>(0, (sum, session) => sum + session.byteLength))}',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: palette.textFaint,
                              ),
                            ),
                          ),
                        ),
                        AppFieldRow(
                          title: '日志文件',
                          caption: _selected == null ? '暂无日志' : _selected,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 216),
                            child: DropdownButton<String>(
                              value: _selected,
                              isDense: true,
                              isExpanded: true,
                              underline: const SizedBox.shrink(),
                              borderRadius: BorderRadius.circular(8),
                              hint: Text(
                                '暂无日志',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: palette.textFaint,
                                ),
                              ),
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                color: palette.textPrimary,
                              ),
                              items: [
                                for (final session in _sessions)
                                  DropdownMenuItem(
                                    value: session.fileName,
                                    child: Text(
                                      _sessionLabel(session),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: _busy
                                  ? null
                                  : (value) {
                                      AppLog.instance.trace(
                                        "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState.build.closure#1.closure#1.closure#2",
                                      );
                                      setState(() {
                                        AppLog.instance.trace(
                                          "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState.build.closure#1.closure#1.closure#2.closure#1",
                                        );
                                        _selected = value;
                                      });
                                    },
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 8,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: FilledButton.icon(
                                      onPressed: _busy || _selected == null
                                          ? null
                                          : () {
                                              AppLog.instance.trace(
                                                "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState.build.closure#1.closure#1.closure#3",
                                              );
                                              _export(clipboard: false);
                                            },
                                      icon: const Icon(
                                        Icons.save_alt,
                                        size: 18,
                                      ),
                                      label: const Text('导出到文件'),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      onPressed: _busy || _selected == null
                                          ? null
                                          : () {
                                              AppLog.instance.trace(
                                                "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState.build.closure#1.closure#1.closure#4",
                                              );
                                              _export(clipboard: true);
                                            },
                                      icon: const Icon(
                                        Icons.copy_outlined,
                                        size: 18,
                                      ),
                                      label: const Text('复制到剪贴板'),
                                    ),
                                  ),
                                ],
                              ),
                              Row(
                                children: [
                                  Expanded(
                                    child: OutlinedButton(
                                      onPressed:
                                          _busy ||
                                              _selected == null ||
                                              _selectedIsCurrent()
                                          ? null
                                          : _deleteSelected,
                                      style: OutlinedButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                        ),
                                        minimumSize: const Size(0, 36),
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                        visualDensity: VisualDensity.compact,
                                      ),
                                      child: const Text('删除此日志'),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: OutlinedButton(
                                      onPressed:
                                          _busy ||
                                              !_sessions.any(
                                                (session) =>
                                                    !session.isCurrent,
                                              )
                                          ? null
                                          : _clearHistory,
                                      style: OutlinedButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                        ),
                                        minimumSize: const Size(0, 36),
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                        visualDensity: VisualDensity.compact,
                                      ),
                                      child: const Text('清空历史'),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: OutlinedButton(
                                      onPressed: _busy ? null : _refresh,
                                      style: OutlinedButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                        ),
                                        minimumSize: const Size(0, 36),
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                        visualDensity: VisualDensity.compact,
                                      ),
                                      child: const Text('刷新'),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 2, 14, 14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '保存位置',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: palette.textFaint,
                                ),
                              ),
                              const SizedBox(height: 3),
                              SelectableText(
                                _log.directory ?? '尚未取得日志目录',
                                style: TextStyle(
                                  fontSize: 12,
                                  height: 1.5,
                                  color: palette.textSecondary,
                                ),
                              ),
                              if (_log.persistenceError != null) ...[
                                const SizedBox(height: 8),
                                Text(
                                  '日志写入失败，当前导出仅含保留片段。\n${_log.persistenceError}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    height: 1.5,
                                    color: palette.accent,
                                  ),
                                ),
                                Text(
                                  '保留 ${_size(_log.retainedBytes)}；累计丢失 ${_log.lostRecords} 条 / ${_size(_log.lostBytes)}。',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    height: 1.5,
                                    color: palette.textFaint,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    AppGroup(
                      title: '反馈与报告',
                      children: [
                        AppFieldRow(
                          title: '问题反馈提醒',
                          caption: '出现错误时提醒你反馈',
                          child: Switch(
                            value: _log.promptLogUpload,
                            onChanged: _busy
                                ? null
                                : (value) {
                                    AppLog.instance.trace(
                                      "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState.build.closure#1.closure#1.closure#5",
                                    );
                                    _save('promptLogUpload', value);
                                  },
                          ),
                        ),
                        ValueListenableBuilder<ErrorReportingStatus>(
                          valueListenable: ErrorReporting.status,
                          builder: (context, status, _) {
                            AppLog.instance.trace(
                              "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState.build.closure#1.closure#1.closure#6",
                            );
                            // 发行包未注入上报地址时该功能不生效，直接隐藏整行。
                            if (status == ErrorReportingStatus.unconfigured) {
                              return const SizedBox.shrink();
                            }
                            return AppFieldRow(
                              title: '错误报告',
                              caption: '自动反馈运行问题',
                              child: Text(
                                switch (status) {
                                  ErrorReportingStatus.unconfigured => '未配置',
                                  ErrorReportingStatus.active => '已启用',
                                  ErrorReportingStatus.initializing => '初始化中',
                                  ErrorReportingStatus.failed => '未启用',
                                },
                                style: TextStyle(
                                  fontSize: 13,
                                  color: palette.textSecondary,
                                ),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
    return PopScope(
      child: content,
      onPopInvokedWithResult: (didPop, _) {
        AppLog.instance.trace(
          "lib/pages/developer_settings_page.dart::_DeveloperSettingsPageState.build.closure#2",
        );
        if (didPop) _leaving = true;
      },
    );
  }
}

/// v7 第18屏日志级别：三档平铺，当前行浅灰底 + 朱砂圆勾。
class _LogLevelRow extends StatelessWidget {
  const _LogLevelRow({
    required this.label,
    required this.hint,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final String hint;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Material(
      color: selected ? palette.sunken : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(
          height: 48,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.3,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: palette.textPrimary,
                  ),
                ),
                const Spacer(),
                if (selected)
                  Container(
                    width: 18,
                    height: 18,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: palette.accent,
                      shape: BoxShape.circle,
                    ),
                    child: AppIcon(
                      'i-check',
                      size: 11,
                      color: palette.onAccent,
                    ),
                  )
                else
                  Text(
                    hint,
                    style: TextStyle(
                      fontSize: 9,
                      height: 1.2,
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
