import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../common/theme.dart';
import '../common/widgets/app_icon.dart';
import '../common/widgets/app_controls.dart';
import '../common/widgets/confirmation_dialog.dart';
import '../models/xmly_models.dart';
import '../services/account_service.dart';
import '../services/app_log.dart';
import '../services/app_runtime.dart';
import '../storage/app_storage.dart';
import '../storage/config_archive.dart';

class BackupPage extends StatefulWidget {
  const BackupPage({
    required this.runtime,
    this.onChanged,
    this.embedded = false,
    super.key,
  });
  final AppRuntime runtime;
  final VoidCallback? onChanged;

  /// 宽屏（设置页右侧分栏）外层没有导航栏，需要页内标题；
  /// 窄屏是一个带 AppTopBar 的路由，再画一遍标题就重复了。
  final bool embedded;

  @override
  State<BackupPage> createState() {
    AppLog.instance.trace("lib/pages/backup_page.dart::BackupPage.createState");
    return _BackupPageState();
  }
}

class _BackupPageState extends State<BackupPage> {
  late final ConfigArchive _archive = widget.runtime.backupArchive;
  Completer<void>? _cancelled;
  StreamIterator<Uint8List>? _importStream;
  bool _includeAccount = false;
  bool _busy = false;
  bool _waitingForReload = false;
  bool get _operationActive {
    AppLog.instance.trace(
      "lib/pages/backup_page.dart::_BackupPageState._operationActive.get",
    );
    return mounted && _cancelled?.isCompleted == false;
  }

  String? _message;
  String? get _statusMessage {
    AppLog.instance.trace(
      "lib/pages/backup_page.dart::_BackupPageState._statusMessage.get",
    );
    return _waitingForReload && !widget.runtime.restoreNeedsReload
        ? '备份已恢复，未完成任务保持暂停'
        : _message;
  }

  @override
  void dispose() {
    AppLog.instance.trace(
      "lib/pages/backup_page.dart::_BackupPageState.dispose",
    );
    _cancelOperation();
    super.dispose();
  }

  void _cancelOperation() {
    AppLog.instance.trace(
      "lib/pages/backup_page.dart::_BackupPageState._cancelOperation",
    );
    final cancelled = _cancelled;
    if (cancelled != null && !cancelled.isCompleted) cancelled.complete();
    // Provider cleanup errors cannot be shown after leaving the page.
    unawaited(
      _importStream?.cancel().catchError((_) {
        AppLog.instance.trace(
          "lib/pages/backup_page.dart::_BackupPageState._cancelOperation.closure#1",
        );
      }),
    );
  }

  Future<bool> _confirm(String title, Widget content, String action) {
    AppLog.instance.trace(
      "lib/pages/backup_page.dart::_BackupPageState._confirm",
    );
    return showConfirmationDialog(
      context,
      Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
      content: SingleChildScrollView(child: content),
      confirmLabel: action,
    );
  }

  Future<void> _run(Future<void> Function() action) {
    AppLog.instance.trace("lib/pages/backup_page.dart::_BackupPageState._run");
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/pages/backup_page.dart::_BackupPageState._run.closure#1",
      );

      if (_busy || !mounted) return;
      final cancelled = _cancelled = Completer<void>();
      setState(() {
        AppLog.instance.trace(
          "lib/pages/backup_page.dart::_BackupPageState._run.closure#1.closure#1",
        );

        _busy = true;
        _waitingForReload = false;
        _message = null;
      });
      try {
        await action();
      } catch (error, stack) {
        if (cancelled.isCompleted) return;
        final expected =
            error is ConfigArchiveException ||
            error is FormatException ||
            (error is StorageException &&
                const {'too_large', 'secret_in_state'}.contains(error.code)) ||
            (error is AccountException &&
                const {
                  'credential_missing',
                  'credential_mismatch',
                  'missing',
                  'paused',
                  'closed',
                  'not_loaded',
                  'quota_invalid',
                  'unsettled',
                  'usage_uncertain',
                  'archive_invalid',
                }.contains(error.code)) ||
            (error is XmlyException &&
                const {
                  'invalid_credentials',
                  'login_required',
                  'login_expired',
                  'auth_required',
                  'confirmation_required',
                  'confirmation_changed',
                  'insufficient_quota',
                  'usage_uncertain',
                  'request_cancelled',
                  'client_closed',
                }.contains(error.code));
        if (!expected && !AppLog.instance.errorWasRecorded(error)) {
          AppLog.instance.write(
            AppLogLevel.error,
            'backup',
            'Backup action failed',
            error: error,
            stackTrace: stack,
            promptUser: true,
          );
        }
        setState(() {
          AppLog.instance.trace(
            "lib/pages/backup_page.dart::_BackupPageState._run.closure#1.closure#2",
          );
          _message = switch (error) {
            ConfigArchiveException e => e.message,
            AccountException e => e.message,
            StorageException e => e.message,
            XmlyException e => e.message,
            _ => '操作失败，原资料已保留，请检查文件和保存位置',
          };
        });
      } finally {
        if (!cancelled.isCompleted) cancelled.complete();
        _cancelled = null;
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/backup_page.dart::_BackupPageState._run.closure#1.closure#3",
            );
            _busy = false;
          });
      }
    });
  }

  Future<void> _export() {
    AppLog.instance.trace(
      "lib/pages/backup_page.dart::_BackupPageState._export",
    );
    return _run(() async {
      AppLog.instance.trace(
        "lib/pages/backup_page.dart::_BackupPageState._export.closure#1",
      );

      final includeAccount = _includeAccount;
      if (includeAccount &&
          !await _confirm(
            '导出登录信息？',
            const Text('此备份未加密，包含登录凭据。拿到文件的人可能使用你的账号，请妥善保存，不要发送给他人。'),
            '仍要导出',
          ))
        return;
      if (!_operationActive) return;
      final bytes = await _archive.export(
        includeAccount: includeAccount,
        cancelled: _cancelled?.future,
      );
      if (!_operationActive) return;
      final date = DateTime.now().toIso8601String().substring(0, 10);
      final saved = await FilePicker.saveFile(
        fileName: 'XMPlus-$date${includeAccount ? '-含账号' : ''}.zip',
        bytes: Uint8List.fromList(bytes),
        mimeType: 'application/zip',
        dialogTitle: '保存备份',
      );
      if (saved != null && _operationActive)
        setState(() {
          AppLog.instance.trace(
            "lib/pages/backup_page.dart::_BackupPageState._export.closure#1.closure#1",
          );
          _message = '备份已保存';
        });
    });
  }

  Future<void> _import() {
    AppLog.instance.trace(
      "lib/pages/backup_page.dart::_BackupPageState._import",
    );
    return _run(() async {
      AppLog.instance.trace(
        "lib/pages/backup_page.dart::_BackupPageState._import.closure#1",
      );

      final file = await FilePicker.pickFile(
        dialogTitle: '选择 XMPlus 备份',
        type: FileType.custom,
        allowedExtensions: ['zip'],
      );
      if (file == null || !_operationActive) return;
      final length = await file.length();
      if (!_operationActive) return;
      if (length != null && length > ConfigArchive.maxBytes) {
        throw const ConfigArchiveException('备份超过 64 MiB');
      }
      // A bounded stream also handles providers which do not report file length.
      final bytes = BytesBuilder(copy: false);
      final stream = _importStream = StreamIterator(file.readAsByteStream());
      try {
        while (await stream.moveNext()) {
          if (!_operationActive) return;
          final chunk = stream.current;
          if (bytes.length + chunk.length > ConfigArchive.maxBytes) {
            throw const ConfigArchiveException('备份超过 64 MiB');
          }
          bytes.add(chunk);
        }
      } finally {
        _importStream = null;
        await stream.cancel();
      }
      if (!_operationActive) return;
      final draft = await _archive.inspect(
        bytes.takeBytes(),
        cancelled: _cancelled?.future,
      );
      if (!_operationActive) return;
      final replacements = <String, String>{};
      for (final oldRoot in draft.missingDirectories) {
        if (!await _confirm(
          '下载目录已失效',
          Text('原目录：$oldRoot\n请选择新的下载目录；旧音频和缓存不会自动复制。'),
          '选择目录',
        ))
          return;
        if (!_operationActive) return;
        final selected = await FilePicker.getDirectoryPath(
          dialogTitle: '选择新的下载目录',
        );
        if (selected == null || !_operationActive) return;
        replacements[oldRoot] = selected;
      }
      final accepted = await _confirm(
        '恢复备份',
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final line in draft.summary)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text('• $line'),
              ),
            for (final replacement in replacements.entries)
              Text('${replacement.key}\n→ ${replacement.value}\n'),
            const Text('取消不会修改现有资料。恢复后不会自动播放或开始下载。'),
          ],
        ),
        '确认恢复',
      );
      if (!accepted || !_operationActive) return;
      try {
        await widget.runtime.restoreBackup(draft, relocatedRoots: replacements);
      } catch (_) {
        if (!widget.runtime.restoreNeedsReload) rethrow;
        if (mounted)
          setState(() {
            AppLog.instance.trace(
              "lib/pages/backup_page.dart::_BackupPageState._import.closure#1.closure#1",
            );
            _waitingForReload = true;
            _message = '备份已保存，但加载未完成；请重试加载或退出后重新打开应用';
          });
        return;
      } finally {
        widget.onChanged?.call();
      }
      if (mounted)
        setState(() {
          AppLog.instance.trace(
            "lib/pages/backup_page.dart::_BackupPageState._import.closure#1.closure#2",
          );
          _message = '备份已恢复，未完成任务保持暂停';
        });
    });
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace("lib/pages/backup_page.dart::_BackupPageState.build");
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        AppLog.instance.trace(
          "lib/pages/backup_page.dart::_BackupPageState.build.closure#1",
        );
        if (didPop) _cancelOperation();
      },
      child: ListenableBuilder(
        listenable: widget.runtime,
        builder: (context, _) {
          AppLog.instance.trace(
            "lib/pages/backup_page.dart::_BackupPageState.build.closure#2",
          );
          return _content(context);
        },
      ),
    );
  }

  Widget _content(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/backup_page.dart::_BackupPageState._content",
    );
    final palette = AppPalette.of(context);
    final libraries = widget.runtime.storage.state['library'];
    var bookmarks = 0;
    if (libraries is Map) {
      for (final entry in libraries.values) {
        if (entry is Map && entry['bookmarks'] is List) {
          bookmarks += (entry['bookmarks'] as List).length;
        }
      }
    }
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
                  '备份与恢复',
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
              padding: const EdgeInsets.fromLTRB(2, 0, 2, 14),
              child: Container(
                padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
                decoration: BoxDecoration(
                  color: palette.sunken,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '默认备份设置、书签和任务记录，不包含音频、云端收藏与历史。',
                  style: TextStyle(
                    fontSize: 9.5,
                    height: 1.8,
                    color: palette.textSecondary,
                  ),
                ),
              ),
            ),
            _BackupBlockLabel(label: '备份内容'),
            const SizedBox(height: 8),
            AppGroup(
              children: [
                _BackupContentRow(
                  icon: 'i-settings',
                  title: '偏好设置',
                  caption: '九组偏好，含外观、播放与下载',
                  value: '9 组',
                ),
                _BackupContentRow(
                  icon: 'i-bookmark',
                  title: '书签',
                  caption: '位置、备注与所属专辑',
                  value: '$bookmarks 条',
                ),
                _BackupContentRow(
                  icon: 'i-dl',
                  title: '下载任务',
                  caption: '任务与分集进度，恢复后保持暂停',
                  value: '包含',
                ),
              ],
            ),
            const SizedBox(height: 12),
            AppGroup(
              children: [
                AppFieldRow(
                  title: '包含登录信息',
                  caption: '账号凭据与设备 ID，恢复后可免登录',
                  child: Switch(
                    value: _includeAccount,
                    onChanged: _busy
                        ? null
                        : (value) {
                            AppLog.instance.trace(
                              "lib/pages/backup_page.dart::_BackupPageState._content.closure#1",
                            );
                            setState(() {
                              _includeAccount = value;
                            });
                          },
                  ),
                ),
              ],
            ),
            if (_includeAccount)
              Padding(
                padding: const EdgeInsets.only(top: 9),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(11, 9, 11, 9),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFDF3F2),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.lock_outline_rounded,
                        size: 14,
                        color: palette.accent,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '未加密，包含登录凭据。请勿分享此备份。',
                          style: TextStyle(
                            fontSize: 9.5,
                            height: 1.7,
                            color: palette.accent,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 14),
            SizedBox(
              height: 46,
              child: FilledButton(
                onPressed: _busy ? null : _export,
                style: FilledButton.styleFrom(
                  backgroundColor: palette.accent,
                  foregroundColor: palette.onAccent,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(11),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                child: const Text('导出备份'),
              ),
            ),
            const SizedBox(height: 12),
            _BackupBlockLabel(label: '恢复'),
            const SizedBox(height: 8),
            AppGroup(
              children: [
                AppFieldRow(
                  title: '恢复备份',
                  caption: '先查看内容，再确认覆盖',
                  onTap: _busy ? null : _import,
                  child: Icon(
                    Icons.chevron_right,
                    color: palette.textFaint,
                    size: 20,
                  ),
                ),
                AppFieldRow(
                  title: '未完成任务',
                  caption: '恢复后保持暂停，不会自行开始下载',
                  child: Icon(
                    Icons.pause_circle_outline_rounded,
                    color: palette.textFaint,
                    size: 20,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              '超过 64 MiB 会拒绝导出；下载目录失效时会要求重新选择。',
              style: TextStyle(
                fontSize: 9,
                height: 1.7,
                color: palette.textFaint,
              ),
            ),
            if (_busy)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: LinearProgressIndicator(),
              ),
            if (_statusMessage != null)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: Semantics(
                  liveRegion: true,
                  child: Text(_statusMessage!),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _BackupBlockLabel extends StatelessWidget {
  const _BackupBlockLabel({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 2),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          height: 1.2,
          fontWeight: FontWeight.w600,
          color: AppPalette.of(context).textFaint,
        ),
      ),
    );
  }
}

class _BackupContentRow extends StatelessWidget {
  const _BackupContentRow({
    required this.icon,
    required this.title,
    required this.caption,
    required this.value,
  });

  final String icon;
  final String title;
  final String caption;
  final String value;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
      child: Row(
        children: [
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: palette.sunken,
              borderRadius: BorderRadius.circular(7),
            ),
            child: AppIcon(icon, size: 15, color: palette.textSecondary),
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
                Text(
                  caption,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 9,
                    height: 1.5,
                    color: palette.textFaint,
                  ),
                ),
              ],
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 10.5,
              height: 1.2,
              color: palette.textFaint,
            ),
          ),
        ],
      ),
    );
  }
}
