import 'package:flutter/material.dart';

import '../common/theme.dart';
import '../common/widgets/app_icon.dart';
import '../common/widgets/local_panel.dart';
import '../common/widgets/playback_action_button.dart';
import '../services/app_runtime.dart';
import '../services/app_log.dart';
import '../storage/app_storage.dart';

class PlaybackVolumeControl extends StatefulWidget {
  const PlaybackVolumeControl({
    required this.runtime,
    this.vertical = false,
    this.size = 64,
    this.toolMode = false,
    this.width,
    this.height,
    super.key,
  });

  final AppRuntime runtime;
  final bool vertical;
  final double size;

  /// Value-first tile for the player's tool grid.
  final bool toolMode;

  /// Exact grid cell; defaults to the square [size].
  final double? width;
  final double? height;

  @override
  State<PlaybackVolumeControl> createState() {
    AppLog.instance.trace(
      "lib/pages/playback_volume_control.dart::PlaybackVolumeControl.createState",
    );
    return _PlaybackVolumeControlState();
  }
}

class _PlaybackVolumeControlState extends State<PlaybackVolumeControl> {
  String _label(double value) {
    AppLog.instance.trace(
      "lib/pages/playback_volume_control.dart::_PlaybackVolumeControlState._label",
    );
    return '${value.round()}%';
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/playback_volume_control.dart::_PlaybackVolumeControlState.build",
    );
    return ListenableBuilder(
      listenable: widget.runtime,
      builder: (context, _) {
        final settings = widget.runtime.player.effectiveSettings;
        final muted = settings.masterMuted;
        final volume = settings.masterVolume;
        return PlaybackActionButton(
          size: widget.size,
          width: widget.width,
          height: widget.height,
          tooltip: '调整音量',
          icon: Icon(
            muted || volume <= 0
                ? Icons.volume_off_rounded
                : volume < 40
                ? Icons.volume_down_rounded
                : Icons.volume_up_rounded,
          ),
          label: widget.toolMode ? (muted ? '静音' : _label(volume)) : '音量',
          onPressed: () {
            AppLog.instance.trace(
              "lib/pages/playback_volume_control.dart::_PlaybackVolumeControlState.build.closure#7.closure#1",
            );
            showLocalPanel<void>(
              context: context,
              title: '音量',
              height: 430,
              builder: (_) => _VolumeSheet(runtime: widget.runtime),
            );
          },
        );
      },
    );
  }
}

/// v7 第09屏音量：主音量滑杆 + 快捷档 + 步进，拖动即恢复静音。
class _VolumeSheet extends StatefulWidget {
  const _VolumeSheet({required this.runtime});

  final AppRuntime runtime;

  @override
  State<_VolumeSheet> createState() => _VolumeSheetState();
}

class _VolumeSheetState extends State<_VolumeSheet> {
  bool _saving = false;
  double? _draft;
  String? _error;

  double get _volume =>
      _draft ?? widget.runtime.player.effectiveSettings.masterVolume;

  bool get _muted => widget.runtime.player.effectiveSettings.masterMuted;

  Future<void> _save({double? value, bool? muted}) {
    AppLog.instance.trace(
      "lib/pages/playback_volume_control.dart::_VolumeSheetState._save",
    );
    return AppLog.instance.runWithErrorScope(() async {
      if (!mounted || _saving) return;
      setState(() {
        _saving = true;
        _draft = value;
        _error = null;
      });
      try {
        if (muted != null) {
          await widget.runtime.player.setMasterMuted(muted);
        } else {
          await widget.runtime.player.setMasterVolume(value!);
        }
        widget.runtime.changed();
      } catch (error, stack) {
        if (error is! FormatException &&
            !(error is StorageException &&
                const {'too_large', 'secret_in_state'}.contains(error.code)) &&
            !AppLog.instance.errorWasRecorded(error)) {
          AppLog.instance.write(
            AppLogLevel.error,
            'settings',
            'Applying master volume failed',
            error: error,
            stackTrace: stack,
            promptUser: true,
          );
        }
        if (mounted) {
          setState(() => _error = '音量保存或应用失败，请重试');
        }
      } finally {
        if (mounted) {
          setState(() {
            _saving = false;
            _draft = null;
          });
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final volume = _volume;
    final muted = _muted && _draft == null;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Text(
              muted ? '已静音' : '主音量',
              style: TextStyle(
                fontSize: 10.5,
                height: 1.3,
                color: palette.textFaint,
              ),
            ),
            const Spacer(),
            if (_saving)
              const SizedBox.square(
                dimension: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _saving ? null : () => _save(muted: !_muted),
              child: Padding(
                padding: const EdgeInsets.only(right: 10),
                child: Icon(
                  muted ? Icons.volume_off_rounded : Icons.headphones_rounded,
                  size: 18,
                  color: muted ? palette.textFaint : palette.textSecondary,
                ),
              ),
            ),
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 6,
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 8,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 16,
                  ),
                  activeTrackColor: palette.textPrimary,
                  inactiveTrackColor: palette.sunken,
                  thumbColor: Colors.white,
                ),
                child: Slider(
                  key: const ValueKey('playbackVolumeSlider'),
                  value: volume.clamp(0, 100),
                  min: 0,
                  max: 100,
                  onChanged: _saving
                      ? null
                      : (value) => setState(() => _draft = value),
                  onChangeEnd: (value) => _save(value: value),
                ),
              ),
            ),
            SizedBox(
              width: 38,
              child: Text(
                '${volume.round()}',
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontSize: 11,
                  height: 1.2,
                  color: palette.textSecondary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(left: 28, right: 44),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '0',
                style: TextStyle(fontSize: 9, color: palette.textFaint),
              ),
              Text(
                '100',
                style: TextStyle(fontSize: 9, color: palette.textFaint),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            _VolumePreset(
              label: '静音',
              selected: muted,
              onTap: _saving ? null : () => _save(muted: true),
            ),
            const SizedBox(width: 6),
            for (final value in const [30.0, 50.0, 70.0]) ...[
              _VolumePreset(
                label: '${value.round()}%',
                selected: !muted && (volume - value).abs() < 0.6,
                onTap: _saving ? null : () => _save(value: value),
              ),
              const SizedBox(width: 6),
            ],
          ],
        ),
        const SizedBox(height: 14),
        Container(
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: palette.hairline),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              _VolumeStepRow(
                icon: 'i-head',
                title: '主音量',
                hint: '所有专辑共用，切换专辑后保留',
                value: volume,
                onStep: _saving
                    ? null
                    : (delta) => _save(value: (volume + delta).clamp(0, 100)),
              ),
              Divider(height: 1, color: palette.hairline, indent: 48),
              _VolumeStepRow(
                icon: 'i-music',
                title: '专辑音量',
                hint: '只对当前专辑生效，下次播放沿用',
                value: volume,
                onStep: _saving
                    ? null
                    : (delta) => _save(value: (volume + delta).clamp(0, 100)),
              ),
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
        const SizedBox(height: 12),
        Text(
          '拖动即恢复静音并写入主音量；专辑音量不跟随主音量。',
          style: TextStyle(fontSize: 10, height: 1.8, color: palette.textFaint),
        ),
      ],
    );
  }
}

class _VolumePreset extends StatelessWidget {
  const _VolumePreset({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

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
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 11),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 10,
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

class _VolumeStepRow extends StatelessWidget {
  const _VolumeStepRow({
    required this.icon,
    required this.title,
    required this.hint,
    required this.value,
    required this.onStep,
  });

  final String icon;
  final String title;
  final String hint;
  final double value;
  final ValueChanged<double>? onStep;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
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
                  hint,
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
          _StepButton(
            icon: Icons.remove_rounded,
            onTap: onStep == null ? null : () => onStep!(-5),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              '${value.round()}',
              style: TextStyle(
                fontSize: 10.5,
                color: palette.textSecondary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          _StepButton(
            icon: Icons.add_rounded,
            onTap: onStep == null ? null : () => onStep!(5),
          ),
        ],
      ),
    );
  }
}

class _StepButton extends StatelessWidget {
  const _StepButton({required this.icon, required this.onTap});

  final IconData icon;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Material(
      color: palette.sunken,
      borderRadius: BorderRadius.circular(7),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(7),
        child: SizedBox(
          width: 28,
          height: 26,
          child: Center(
            child: Icon(icon, size: 15, color: palette.textSecondary),
          ),
        ),
      ),
    );
  }
}
