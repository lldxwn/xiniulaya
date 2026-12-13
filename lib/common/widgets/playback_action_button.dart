import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../services/app_log.dart';

class PlaybackActionButton extends StatelessWidget {
  const PlaybackActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.tooltip,
    this.size = 64,
    this.emphasized = false,
    this.showLabel = true,
    this.active = false,
    this.subLabel,
    this.width,
    this.height,
  });

  final Widget icon;
  final String label;
  final VoidCallback? onPressed;
  final String? tooltip;
  final double size;
  final bool emphasized;
  final bool showLabel;

  /// Accent foreground for "this state is on" tools (点赞, 文稿, 定时).
  final bool active;

  /// Optional second line under [label], e.g. 倍速 under 1.0×.
  final String? subLabel;

  /// Exact hit box; defaults to a square of [size].
  final double? width;
  final double? height;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      'lib/common/widgets/playback_action_button.dart::PlaybackActionButton.build',
    );

    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 140);
    final textStyle =
        theme.textTheme.labelMedium ?? const TextStyle(fontSize: 12);
    final fontSize = textStyle.fontSize ?? 12;
    final iconSize = 20 + (size - 48) / 4;
    final extent = math.max(
      48.0,
      showLabel
          ? size *
                math.max(
                  1.0,
                  MediaQuery.textScalerOf(context).scale(fontSize) / fontSize,
                )
          : size,
    );
    final iconWidget = IconTheme.merge(
      data: IconThemeData(size: iconSize),
      child: icon,
    );

    final sub = subLabel;
    return Tooltip(
      message: tooltip ?? (sub == null ? label : '$label $sub'),
      child: SizedBox(
        width: width ?? extent,
        height: height ?? extent,
        child: TextButton(
          onPressed: onPressed,
          style:
              TextButton.styleFrom(
                foregroundColor: emphasized
                    ? colors.onPrimary
                    : active
                    ? colors.primary
                    : colors.onSurfaceVariant,
                backgroundColor: emphasized ? colors.primary : null,
                disabledBackgroundColor: emphasized
                    ? colors.onSurface.withValues(alpha: 0.12)
                    : null,
                padding: const EdgeInsets.all(4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textStyle: textStyle,
                shape: showLabel
                    ? RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      )
                    : const CircleBorder(),
              ).copyWith(
                animationDuration: duration,
                shadowColor: WidgetStatePropertyAll(
                  colors.primary.withValues(alpha: .18),
                ),
                elevation: WidgetStateProperty.resolveWith((states) {
                  AppLog.instance.trace(
                    "lib/common/widgets/playback_action_button.dart::PlaybackActionButton.build.closure#1",
                  );

                  if (!emphasized ||
                      states.contains(WidgetState.disabled) ||
                      states.contains(WidgetState.pressed)) {
                    return 0.0;
                  }
                  return states.contains(WidgetState.hovered) ? 2.5 : 1.0;
                }),
                overlayColor: WidgetStateProperty.resolveWith((states) {
                  AppLog.instance.trace(
                    "lib/common/widgets/playback_action_button.dart::PlaybackActionButton.build.closure#2",
                  );

                  final color = emphasized ? colors.onPrimary : colors.primary;
                  if (states.contains(WidgetState.focused)) {
                    return color.withValues(alpha: .12);
                  }
                  if (states.contains(WidgetState.pressed)) {
                    return color.withValues(alpha: .1);
                  }
                  return color.withValues(
                    alpha: states.contains(WidgetState.hovered) ? .045 : 0,
                  );
                }),
                side: WidgetStateProperty.resolveWith((states) {
                  AppLog.instance.trace(
                    "lib/common/widgets/playback_action_button.dart::PlaybackActionButton.build.closure#3",
                  );

                  return BorderSide(
                    color: states.contains(WidgetState.focused)
                        ? colors.primary.withValues(alpha: .6)
                        : Colors.transparent,
                  );
                }),
              ),
          child: showLabel
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    iconWidget,
                    SizedBox(height: sub == null ? 2 : 4),
                    Text(
                      label,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sub == null
                          ? null
                          : TextStyle(
                              fontSize: 12.5,
                              height: 1.1,
                              fontWeight: FontWeight.w600,
                              color: active ? colors.primary : colors.onSurface,
                            ),
                    ),
                    if (sub != null)
                      Text(
                        sub,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 10.5,
                          height: 1.2,
                          letterSpacing: .01,
                        ),
                      ),
                  ],
                )
              : Semantics(label: label, child: iconWidget),
        ),
      ),
    );
  }
}
