import 'package:flutter/material.dart';

import '../common/theme.dart';
import '../common/widgets/local_panel.dart';
import '../common/widgets/playback_action_button.dart';
import '../services/app_log.dart';
import '../services/app_runtime.dart';

String playbackModeLabel(String mode) {
  AppLog.instance.trace(
    "lib/pages/playback_mode_control.dart::playbackModeLabel",
  );

  return switch (mode) {
    'single' => '单集循环',
    'all' => '列表循环',
    'shuffle' => '随机播放',
    _ => '顺序播放',
  };
}

IconData playbackModeIcon(String mode) {
  AppLog.instance.trace(
    "lib/pages/playback_mode_control.dart::playbackModeIcon",
  );

  // v7 设计稿图标：顺序=i-next / 单集循环=i-replay / 列表循环=i-sort / 随机=i-shuffle。
  return switch (mode) {
    'single' => Icons.replay_rounded,
    'all' => Icons.swap_vert_rounded,
    'shuffle' => Icons.shuffle_rounded,
    _ => Icons.skip_next_rounded,
  };
}

/// v7 第09屏「播放方式」弹层：标题 + 当前模式，四条高 52dp 菜单行，
/// 当前项浅朱底 + 文字加粗，底部说明文字。
Future<void> showPlaybackModeSheet(BuildContext context, AppRuntime runtime) {
  AppLog.instance.trace(
    "lib/pages/playback_mode_control.dart::showPlaybackModeSheet",
  );
  return showLocalPanel<void>(
    context: context,
    title: '播放方式',
    height: 500,
    builder: (context) {
      AppLog.instance.trace(
        "lib/pages/playback_mode_control.dart::showPlaybackModeSheet.closure#1",
      );
      return _PlaybackModeSheet(runtime: runtime);
    },
  );
}

class _PlaybackModeSheet extends StatefulWidget {
  const _PlaybackModeSheet({required this.runtime});
  final AppRuntime runtime;

  @override
  State<_PlaybackModeSheet> createState() {
    AppLog.instance.trace(
      "lib/pages/playback_mode_control.dart::_PlaybackModeSheet.createState",
    );
    return _PlaybackModeSheetState();
  }
}

class _PlaybackModeSheetState extends State<_PlaybackModeSheet> {
  bool _saving = false;
  String? _mode;

  @override
  void initState() {
    super.initState();
    _mode = widget.runtime.player.effectiveSettings.loopMode;
    widget.runtime.addListener(_runtimeChanged);
  }

  @override
  void dispose() {
    widget.runtime.removeListener(_runtimeChanged);
    super.dispose();
  }

  void _runtimeChanged() {
    final mode = widget.runtime.player.effectiveSettings.loopMode;
    if (mode == _mode) return;
    _mode = mode;
    if (mounted) setState(() {});
  }

  Future<void> _select(String mode) async {
    AppLog.instance.trace(
      "lib/pages/playback_mode_control.dart::_PlaybackModeSheetState._select",
    );

    if (!mounted || _saving) return;
    setState(() {
      AppLog.instance.trace(
        "lib/pages/playback_mode_control.dart::_PlaybackModeSheetState._select.closure#1",
      );
      _saving = true;
    });
    try {
      await widget.runtime.player.setPlaybackMode(mode);
      widget.runtime.changed();
    } catch (error, stack) {
      if (!AppLog.instance.errorWasRecorded(error)) {
        AppLog.instance.write(
          AppLogLevel.error,
          'player',
          'Saving playback mode failed',
          error: error,
          stackTrace: stack,
        );
      }
      if (mounted) {
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(const SnackBar(content: Text('播放方式未保存，请重试')));
      }
    } finally {
      if (mounted) {
        setState(() {
          AppLog.instance.trace(
            "lib/pages/playback_mode_control.dart::_PlaybackModeSheetState._select.closure#2",
          );
          _saving = false;
        });
      }
    }
  }

  Widget _row(String mode, {required bool selected}) {
    AppLog.instance.trace(
      "lib/pages/playback_mode_control.dart::_PlaybackModeSheetState._row",
    );
    final palette = AppPalette.of(context);
    final label = playbackModeLabel(mode);
    final hint = switch (mode) {
      'off' => '播完最后一集停止',
      _ => selected ? '当前' : null,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: _saving ? null : () => _select(mode),
        child: Container(
          height: 52,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: selected
              ? BoxDecoration(
                  color: palette.accentSoft,
                  borderRadius: BorderRadius.circular(10),
                )
              : null,
          child: Row(
            children: [
              Icon(
                playbackModeIcon(mode),
                size: 20,
                color: selected ? palette.accent : palette.textSecondary,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14.5,
                    height: 1.3,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? palette.accent : palette.textPrimary,
                  ),
                ),
              ),
              if (hint != null)
                Text(
                  hint,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.2,
                    color: selected ? palette.accent : palette.textFaint,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/playback_mode_control.dart::_PlaybackModeSheetState.build",
    );
    final palette = AppPalette.of(context);
    final mode = _mode ?? widget.runtime.player.effectiveSettings.loopMode;
    return SafeArea(
      top: false,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(10, 6, 10, 24),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 2, 8, 10),
                child: Text(
                  '当前 · ${playbackModeLabel(mode)}',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.4,
                    color: palette.textFaint,
                  ),
                ),
              ),
              for (final value in const ['off', 'single', 'all', 'shuffle'])
                _row(value, selected: mode == value),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 14, 8, 0),
                child: Text(
                  '播放方式按专辑记忆；从队列里点播会临时改为顺序，退出队列后恢复。',
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.75,
                    color: palette.textSecondary,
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

class PlaybackModeButton extends StatefulWidget {
  const PlaybackModeButton({
    required this.runtime,
    this.size = 64,
    this.showLabel = false,
    this.width,
    this.height,
    super.key,
  });

  final AppRuntime runtime;
  final double size;

  /// Icon + short label tile for the player's tool grid.
  final bool showLabel;

  /// Exact grid cell; defaults to the square [size].
  final double? width;
  final double? height;

  @override
  State<PlaybackModeButton> createState() {
    AppLog.instance.trace(
      "lib/pages/playback_mode_control.dart::PlaybackModeButton.createState",
    );

    return _PlaybackModeButtonState();
  }
}

class _PlaybackModeButtonState extends State<PlaybackModeButton> {
  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/playback_mode_control.dart::_PlaybackModeButtonState.build",
    );

    return ListenableBuilder(
      listenable: widget.runtime,
      builder: (context, _) {
        AppLog.instance.trace(
          "lib/pages/playback_mode_control.dart::_PlaybackModeButtonState.build.closure#1",
        );

        final mode = widget.runtime.player.effectiveSettings.loopMode;
        final colors = Theme.of(context).colorScheme;
        final onPressed = () {
          AppLog.instance.trace(
            "lib/pages/playback_mode_control.dart::_PlaybackModeButtonState.build.closure#1.closure#1",
          );
          // 再点一次同一按钮＝收回模式面板（LocalPanelSession 开关交互）。
          LocalPanelSession.toggle('mode', () async {
            await showPlaybackModeSheet(context, widget.runtime);
          });
        };
        if (widget.showLabel) {
          // 工具格只负责「当前是什么模式」，不做选中态：
          // 之前用 `active: mode != 'off'`，只要不是顺序播放整格就常亮朱砂，
          // 用户改完循环方式回到播放页会以为还停在设置面板里。
          return PlaybackActionButton(
            size: widget.size,
            width: widget.width,
            height: widget.height,
            tooltip: playbackModeLabel(mode),
            icon: Icon(playbackModeIcon(mode), color: colors.onSurfaceVariant),
            label: playbackModeLabel(mode),
            active: false,
            onPressed: onPressed,
          );
        }
        return IconButton(
          key: const ValueKey('playbackModeMenu'),
          tooltip: playbackModeLabel(mode),
          icon: Icon(
            playbackModeIcon(mode),
            color: mode == 'off' ? null : colors.primary,
          ),
          onPressed: onPressed,
        );
      },
    );
  }
}
