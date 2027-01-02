import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import "../../services/android_platform.dart";
import "../../services/app_log.dart";
import "local_panel.dart";

/// 统一的目录选择入口。
///
/// - Android：优先走"所有文件访问权限"（MANAGE_EXTERNAL_STORAGE）+ 应用内
///   目录浏览器，可选任意路径（包括系统 SAF 禁止的 Download 根目录）；
///   用户拒绝授权时回退到系统 SAF 文件夹选择器。
/// - 桌面端：沿用系统文件选择器（FilePicker）。
Future<String?> pickDirectory(
  BuildContext context, {
  String title = '选择文件夹',
  String? initialPath,
}) {
  AppLog.instance.trace("lib/common/widgets/directory_picker.dart::pickDirectory");
  return AppLog.instance.runWithErrorScope(() async {
    AppLog.instance.trace(
      "lib/common/widgets/directory_picker.dart::pickDirectory.closure#1",
    );

    if (Platform.isAndroid) {
      var granted = await AndroidPlatform.hasStorageAccess();
      if (!granted) {
        granted = await AndroidPlatform.requestStorageAccess();
      }
      if (granted) {
        if (!context.mounted) return null;
        final picked = await showLocalPanel<String>(
          context: context,
          title: title,
          builder: (_) => _AndroidDirectoryPicker(initialPath: initialPath),
        );
        if (picked == null || picked.isEmpty) return null;
        return p.normalize(picked);
      }
      // 未授权"所有文件访问"：回退系统 SAF 选择器（此时 Download 根目录
      // 仍会被系统拒绝，只能选择其子文件夹）。
    }
    return FilePicker.getDirectoryPath(dialogTitle: title);
  });
}

class _AndroidDirectoryPicker extends StatefulWidget {
  const _AndroidDirectoryPicker({this.initialPath});

  /// 打开选择器时优先定位到的目录（不存在则回退到内部存储根目录）。
  final String? initialPath;

  @override
  State<_AndroidDirectoryPicker> createState() =>
      _AndroidDirectoryPickerState();
}

class _AndroidDirectoryPickerState extends State<_AndroidDirectoryPicker> {
  static const _rootPath = '/storage/emulated/0';

  late String _current;
  List<Directory> _entries = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _current = _resolveStartPath(widget.initialPath);
    AppLog.instance.trace(
      "lib/common/widgets/directory_picker.dart::_AndroidDirectoryPickerState.initState",
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  static String _resolveStartPath(String? initialPath) {
    if (initialPath == null || initialPath.isEmpty) return _rootPath;
    try {
      final normalized = p.normalize(initialPath);
      if (!p.isAbsolute(normalized)) return _rootPath;
      final dir = Directory(normalized);
      return dir.existsSync() ? normalized : _rootPath;
    } catch (_) {
      return _rootPath;
    }
  }

  bool get _canGoUp => p.normalize(_current) != _rootPath;

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final directories = <Directory>[];
      await for (final entity in Directory(_current).list(followLinks: false)) {
        if (entity is! Directory) continue;
        if (p.basename(entity.path).startsWith('.')) continue;
        directories.add(entity);
      }
      directories.sort(
        (a, b) => p.basename(a.path).toLowerCase().compareTo(
          p.basename(b.path).toLowerCase(),
        ),
      );
      if (!mounted) return;
      setState(() {
        _entries = directories;
        _loading = false;
      });
    } catch (error, stack) {
      AppLog.instance.write(
        AppLogLevel.error,
        'directory_picker',
        'Listing Android directory failed',
        data: {'path': _current},
        error: error,
        stackTrace: stack,
        promptUser: false,
      );
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '无法读取该目录，请返回上一级重试';
      });
    }
  }

  Future<void> _createFolder() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('新建文件夹'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '文件夹名称'),
          onSubmitted: (value) => Navigator.of(dialogContext).pop(value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            child: const Text('创建'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    if (name.contains('/') || name == '.' || name == '..') {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('文件夹名称不合法')),
      );
      return;
    }
    try {
      final created = Directory(p.join(_current, name));
      if (created.existsSync()) {
        throw const FileSystemException('同名文件夹已存在');
      }
      await created.create();
    } catch (error, stack) {
      AppLog.instance.write(
        AppLogLevel.warning,
        'directory_picker',
        'Creating Android folder failed',
        data: {'parent': _current, 'name': name},
        error: error,
        stackTrace: stack,
        promptUser: false,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('创建文件夹失败，可能已存在同名文件夹')),
      );
      return;
    }
    await _load();
  }

  void _selectHere() {
    AppLog.instance.trace(
      "lib/common/widgets/directory_picker.dart::_AndroidDirectoryPickerState._selectHere",
    );
    Navigator.of(context).pop(_current);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final parent = p.basename(_current);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _current,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontFamily: 'monospace',
                  ),
                ),
              ),
              IconButton(
                tooltip: '上一级',
                onPressed: _loading
                    ? null
                    : (_canGoUp
                        ? () {
                            setState(() => _current = p.dirname(_current));
                            _load();
                          }
                        : null),
                icon: const Icon(Icons.arrow_upward),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 8),
                        OutlinedButton(
                          onPressed: _load,
                          child: const Text('重试'),
                        ),
                      ],
                    ),
                  )
                : _entries.isEmpty
                ? Center(
                    child: Text(
                      parent.isEmpty ? '没有子文件夹' : '该文件夹下没有子文件夹',
                      style: TextStyle(color: colors.onSurfaceVariant),
                    ),
                  )
                : ListView.separated(
                    itemCount: _entries.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final entry = _entries[index];
                      final name = p.basename(entry.path);
                      return ListTile(
                        leading: const Icon(Icons.folder_outlined),
                        title: Text(name),
                        onTap: () {
                          setState(() => _current = entry.path);
                          _load();
                        },
                      );
                    },
                  ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _loading ? null : _createFolder,
                  icon: const Icon(Icons.create_new_folder_outlined, size: 18),
                  label: const Text('新建文件夹'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _loading ? null : _selectHere,
                  icon: const Icon(Icons.check, size: 18),
                  label: const Text('使用此文件夹'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
