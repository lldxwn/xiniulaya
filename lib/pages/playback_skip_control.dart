import 'package:flutter/material.dart';

import '../common/widgets/playback_action_button.dart';
import '../services/app_log.dart';
import '../services/app_runtime.dart';
import 'playback_settings_page.dart';

Future<void> showSkipSegmentsSettings(
  BuildContext context,
  AppRuntime runtime,
) {
  AppLog.instance.trace(
    "lib/pages/playback_skip_control.dart::showSkipSegmentsSettings",
  );

  final track = runtime.player.current;
  return showQuickPlaybackSettings(
    context,
    runtime,
    albumId: track?.albumId.isNotEmpty == true ? track!.albumId : null,
    albumTitle: track?.album,
    skipOnly: true,
  );
}

class PlaybackSkipButton extends StatelessWidget {
  const PlaybackSkipButton({
    required this.runtime,
    this.onPressed,
    this.size = 64,
    this.showLabel = false,
    super.key,
  });
  final AppRuntime runtime;
  final VoidCallback? onPressed;
  final double size;

  /// 底栏样式：图标下方带“片头片尾”文字，与其他三个按钮保持一致。
  final bool showLabel;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/pages/playback_skip_control.dart::PlaybackSkipButton.build",
    );

    return ListenableBuilder(
      listenable: runtime,
      builder: (context, _) {
        AppLog.instance.trace(
          "lib/pages/playback_skip_control.dart::PlaybackSkipButton.build.closure#1",
        );

        final settings = runtime.player.effectiveSettings;
        final enabled =
            settings.skipIntroSeconds > 0 || settings.skipOutroSeconds > 0;
        final tooltip = enabled
            ? '片头 ${settings.skipIntroSeconds} 秒 · 片尾 ${settings.skipOutroSeconds} 秒'
            : '跳过片头片尾';
        // 图标颜色与其余底栏按钮保持一致的浅灰，不再用主色突出。
        final neutralColor = Theme.of(context).colorScheme.onSurfaceVariant;
        if (showLabel) {
          return PlaybackActionButton(
            size: size,
            tooltip: tooltip,
            icon: Icon(Icons.content_cut_rounded, color: neutralColor),
            label: '片头片尾',
            onPressed:
                onPressed ??
                () {
                  AppLog.instance.trace(
                    "lib/pages/playback_skip_control.dart::PlaybackSkipButton.build.closure#1.closure#1",
                  );
                  showSkipSegmentsSettings(context, runtime);
                },
          );
        }
        return IconButton(
          key: const ValueKey('playbackSkipSegments'),
          tooltip: tooltip,
          color: neutralColor,
          icon: const Icon(Icons.content_cut_rounded),
          onPressed:
              onPressed ??
              () {
                AppLog.instance.trace(
                  "lib/pages/playback_skip_control.dart::PlaybackSkipButton.build.closure#1.closure#2",
                );
                showSkipSegmentsSettings(context, runtime);
              },
        );
      },
    );
  }
}
