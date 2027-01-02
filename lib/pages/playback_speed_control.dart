import 'package:flutter/material.dart';

import '../common/theme.dart';
import '../common/widgets/app_icon.dart';
import '../common/widgets/local_panel.dart';
import '../common/widgets/playback_action_button.dart';
import '../services/app_log.dart';
import '../services/app_runtime.dart';
import '../storage/app_storage.dart';
import 'playback_settings_page.dart';

class PlaybackSpeedControl extends StatefulWidget {
  const PlaybackSpeedControl({
    required this.runtime,
    this.albumId,
    this.size = 64,
    this.toolMode = false,
    this.width,
    this.height,
    super.key,
  });

  final AppRuntime runtime;
  final String? albumId;
  final double size;

  /// Renders the value as the primary line and 倍速 as the caption, so the
  /// player's 4×2 tool grid reads as a control panel instead of eight icons.
  final bool toolMode;

  /// Exact grid cell; defaults to the square [size].
  final double? width;
  final double? height;

  @override
  State<PlaybackSpeedControl> createState() {
    AppLog.instance.trace(
      "lib/pages/playback_speed_control.dart::PlaybackSpeedControl.createState",
    );
    return _PlaybackSpeedControlState();
  }
}

Future<void> showPlaybackSpeedPanel(
  BuildContext context,
  AppRuntime runtime, {
  String? albumId,
}) {
  AppLog.instance.trace(
    'lib/pages/playback_speed_control.dart::showPlaybackSpeedPanel',
  );
  return showLocalPanel<void>(
    context: context,
    title: '播放倍速',
    height: 588,
    builder: (_) => _SpeedSheet(runtime: runtime, albumId: albumId),
  );
}

class _PlaybackSpeedControlState extends State<PlaybackSpeedControl> {
  String _label(double value) {
    AppLog.instance.trace(
      "lib/pages/playback_speed_control.dart::_PlaybackSpeedControlState._label",
    );
    return '${value.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '')}×';
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/playback_speed_control.dart::_PlaybackSpeedControlState.build",
    );

    final current = widget.runtime.player.effectiveSettings.speed;
    final palette = AppPalette.of(context);
    return PlaybackActionButton(
      size: widget.size,
      width: widget.width,
      height: widget.height,
      tooltip: '调整播放倍速',
      icon: widget.toolMode
          ? Text(
              _label(current),
              maxLines: 1,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.1,
                fontWeight: FontWeight.w600,
                letterSpacing: -.2,
                color: palette.textSecondary,
              ),
            )
          : const Icon(Icons.speed_rounded),
      label: widget.toolMode ? '倍速' : _label(current),
      onPressed: () {
        AppLog.instance.trace(
          "lib/pages/playback_speed_control.dart::_PlaybackSpeedControlState.build.closure#4.closure#1",
        );
        // 再点一次同一按钮＝收回倍速面板（LocalPanelSession 开关交互）。
        LocalPanelSession.toggle('speed', () async {
          await showPlaybackSpeedPanel(
            context,
            widget.runtime,
            albumId: widget.albumId,
          );
        });
      },
    );
  }
}

/// v7 第09屏倍速：40 号大字 + 六档列表，当前档浅朱底。
class _SpeedSheet extends StatefulWidget {
  const _SpeedSheet({required this.runtime, this.albumId});

  final AppRuntime runtime;
  final String? albumId;

  @override
  State<_SpeedSheet> createState() => _SpeedSheetState();
}

class _SpeedSheetState extends State<_SpeedSheet> {
  static const _presets = <(double, String)>[
    (0.5, '慢'),
    (0.75, ''),
    (1.0, '默认'),
    (1.25, ''),
    (1.5, ''),
    (2.0, '快'),
  ];

  bool _saving = false;
  double? _draft;
  String? _error;

  double get _current =>
      _draft ?? widget.runtime.player.effectiveSettings.speed;

  String _label(double value) =>
      '${value.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '')}×';

  Future<void> _save(double value) {
    AppLog.instance.trace(
      "lib/pages/playback_speed_control.dart::_SpeedSheetState._save",
    );
    return AppLog.instance.runWithErrorScope(() async {
      if (!mounted || _saving) return;
      setState(() {
        _saving = true;
        _draft = value;
        _error = null;
      });
      try {
        await persistPlaybackSetting(
          widget.runtime,
          'speed',
          double.parse(value.toStringAsFixed(2)),
          albumId: widget.albumId,
        );
        if (mounted) setState(() => _draft = null);
      } catch (error, stack) {
        if (error is! FormatException &&
            !(error is StorageException &&
                const {'too_large', 'secret_in_state'}.contains(error.code)) &&
            !AppLog.instance.errorWasRecorded(error)) {
          AppLog.instance.write(
            AppLogLevel.error,
            'settings',
            'Applying playback speed failed',
            error: error,
            stackTrace: stack,
            promptUser: true,
          );
        }
        if (mounted) {
          setState(() {
            _draft = null;
            _error = '倍速保存或应用失败，请重试';
          });
        }
      } finally {
        if (mounted) setState(() => _saving = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final current = _current;
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            children: [
              Text(
                '全局倍速',
                style: TextStyle(
                  fontSize: 10.5,
                  height: 1.3,
                  color: palette.textFaint,
                ),
              ),
              const SizedBox(height: 6),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    current.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), ''),
                    style: TextStyle(
                      fontSize: 40,
                      height: 1.1,
                      fontWeight: FontWeight.w500,
                      letterSpacing: -.8,
                      color: palette.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '×',
                    style: TextStyle(fontSize: 18, color: palette.textFaint),
                  ),
                  const Spacer(),
                  if (_saving)
                    const SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                widget.albumId == null
                    ? '对所有专辑生效；单个专辑可以在专辑页单独设置'
                    : '仅对当前专辑生效，其他专辑仍用全局倍速',
                style: TextStyle(
                  fontSize: 10,
                  height: 1.7,
                  color: palette.textFaint,
                ),
              ),
              const SizedBox(height: 10),
              Container(
                decoration: BoxDecoration(
                  color: palette.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: palette.hairline),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  children: [
                    for (var i = 0; i < _presets.length; i++) ...[
                      if (i > 0)
                        Divider(height: 1, color: palette.hairline, indent: 14),
                      _SpeedRow(
                        label: _label(_presets[i].$1),
                        hint: _presets[i].$2,
                        selected: (current - _presets[i].$1).abs() < 0.001,
                        onTap: _saving ? null : () => _save(_presets[i].$1),
                      ),
                    ],
                  ],
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    _error!,
                    style: TextStyle(fontSize: 10.5, color: palette.accent),
                  ),
                ),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 42,
                    child: OutlinedButton(
                      onPressed: _saving ? null : () => _save(1.0),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: palette.textSecondary,
                        side: BorderSide(color: palette.hairlineStrong),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(11),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      child: const Text('恢复 1.0×'),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SizedBox(
                    height: 42,
                    child: FilledButton(
                      onPressed: () => Navigator.of(context).maybePop(),
                      style: FilledButton.styleFrom(
                        backgroundColor: palette.accent,
                        foregroundColor: palette.onAccent,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(11),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      child: const Text('完成'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _SpeedRow extends StatelessWidget {
  const _SpeedRow({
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
      color: selected ? palette.accentSoft : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          height: 46,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.2,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? palette.accent : palette.textPrimary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const Spacer(),
                if (selected) ...[
                  Text(
                    '当前',
                    style: TextStyle(fontSize: 10, color: palette.accent),
                  ),
                  const SizedBox(width: 6),
                  AppIcon('i-check', size: 15, color: palette.accent),
                ] else if (hint.isNotEmpty)
                  Text(
                    hint,
                    style: TextStyle(fontSize: 10, color: palette.textFaint),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
