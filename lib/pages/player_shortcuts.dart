import 'package:flutter/material.dart';

import '../common/theme.dart';
import '../common/widgets/local_panel.dart';
import '../services/app_log.dart';
import '../services/app_runtime.dart';

/// 播放页底部可自定义的快捷操作，最多同时展示 8 个。
///
/// 候选范围与右上角「更多」菜单保持一致：菜单里列出的每个功能都可以
/// 被添加到快捷栏，快捷栏展示最常用的若干个。
enum PlayerQuickAction {
  speed('倍速', '倍速', Icons.speed_rounded),
  sleep('定时', '定时', Icons.timer_outlined),
  download('下载', '下载', Icons.download_rounded),
  mode('播放模式', '模式', Icons.repeat_rounded),
  bookmark('书签', '书签', Icons.bookmark_add_outlined),
  like('点赞', '点赞', Icons.thumb_up_outlined),
  queue('播放列表', '列表', Icons.queue_music_rounded),
  manuscript('文稿', '文稿', Icons.article_outlined),
  comments('评论', '评论', Icons.comment_outlined),
  segments('片头片尾', '片头片尾', Icons.fast_forward_rounded),
  settings('播放设置', '设置', Icons.settings_rounded),
  album('查看专辑', '专辑', Icons.album_outlined),
  anchor('查看主播', '主播', Icons.podcasts_rounded);

  const PlayerQuickAction(this.label, this.shortLabel, this.icon);

  /// 「更多」菜单与快捷设置里展示的完整名称。
  final String label;

  /// 快捷按钮上展示的精简名称，避免窄格子里被截断。
  final String shortLabel;
  final IconData icon;
}

/// 快捷栏最多可添加的数量；播放页超过 4 个时自动排成两行。
const kMaxPlayerQuickActions = 8;

const _defaultPlayerQuickActions = [
  PlayerQuickAction.speed,
  PlayerQuickAction.sleep,
  PlayerQuickAction.download,
  PlayerQuickAction.mode,
  PlayerQuickAction.queue,
  PlayerQuickAction.comments,
];

/// 读取已选快捷操作；未配置时使用默认四项。最多保留 8 项，按存储顺序返回。
List<PlayerQuickAction> playerQuickActions(AppRuntime runtime) {
  AppLog.instance.trace('lib/pages/player_shortcuts.dart::playerQuickActions');
  final settings = runtime.storage.state['settings'];
  final appearance = settings is Map ? settings['appearance'] : null;
  final stored = appearance is Map ? appearance['playerShortcuts'] : null;
  if (stored is! List) return _defaultPlayerQuickActions;
  final result = <PlayerQuickAction>[];
  for (final name in stored) {
    for (final action in PlayerQuickAction.values) {
      if (action.name == name && !result.contains(action)) {
        result.add(action);
      }
    }
    if (result.length >= kMaxPlayerQuickActions) break;
  }
  return result;
}

Future<void> showPlayerShortcutSettings(
  BuildContext context,
  AppRuntime runtime,
) async {
  AppLog.instance.trace(
    'lib/pages/player_shortcuts.dart::showPlayerShortcutSettings',
  );
  await showLocalPanel<void>(
    context: context,
    title: '播放器快捷操作',
    height: 620,
    builder: (_) => _PlayerShortcutPanel(runtime: runtime),
  );
}

class _PlayerShortcutPanel extends StatefulWidget {
  const _PlayerShortcutPanel({required this.runtime});
  final AppRuntime runtime;

  @override
  State<_PlayerShortcutPanel> createState() => _PlayerShortcutPanelState();
}

class _PlayerShortcutPanelState extends State<_PlayerShortcutPanel> {
  late List<PlayerQuickAction> _selected = playerQuickActions(widget.runtime);
  bool _saving = false;
  String? _error;

  Future<void> _toggle(PlayerQuickAction action) async {
    if (_saving) return;
    final previous = List<PlayerQuickAction>.of(_selected);
    final next = List<PlayerQuickAction>.of(_selected);
    if (next.contains(action)) {
      next.remove(action);
    } else {
      if (next.length >= kMaxPlayerQuickActions) return;
      next.add(action);
    }
    setState(() {
      _selected = next;
      _saving = true;
      _error = null;
    });
    try {
      await widget.runtime.storage.transaction((state) {
        final settings = state['settings'] as Map;
        final appearance = Map<String, dynamic>.from(
          settings['appearance'] as Map? ?? const {},
        );
        appearance['playerShortcuts'] = [for (final item in next) item.name];
        settings['appearance'] = appearance;
      });
      widget.runtime.changed();
    } catch (error, stack) {
      if (!AppLog.instance.errorWasRecorded(error)) {
        AppLog.instance.write(
          AppLogLevel.error,
          'settings',
          'Saving player shortcuts failed',
          error: error,
          stackTrace: stack,
          promptUser: true,
        );
      }
      if (mounted) {
        setState(() {
          _selected = previous;
          _error = '保存失败，原设置已保留，请重试';
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 4),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '底部快捷按钮',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: palette.textPrimary,
                  ),
                ),
              ),
              Text(
                '已选 ${_selected.length}/$kMaxPlayerQuickActions',
                style: TextStyle(fontSize: 12, color: palette.textSecondary),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 6),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '最多展示 $kMaxPlayerQuickActions 项，超过 4 项时自动排成两行；右上角「更多」中的功能都可以添加到这里。',
              style: TextStyle(fontSize: 11.5, color: palette.textFaint),
            ),
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 0, 18, 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                _error!,
                style: TextStyle(fontSize: 12, color: palette.accent),
              ),
            ),
          ),
        if (_saving) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 12),
            children: [
              for (final action in PlayerQuickAction.values)
                CheckboxListTile(
                  key: ValueKey('playerQuickAction:${action.name}'),
                  dense: true,
                  controlAffinity: ListTileControlAffinity.trailing,
                  secondary: Icon(
                    action.icon,
                    size: 20,
                    color: palette.textSecondary,
                  ),
                  title: Text(
                    action.label,
                    style: TextStyle(fontSize: 14, color: palette.textPrimary),
                  ),
                  value: _selected.contains(action),
                  onChanged:
                      _saving ||
                          (!_selected.contains(action) &&
                              _selected.length >= kMaxPlayerQuickActions)
                      ? null
                      : (_) => _toggle(action),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
