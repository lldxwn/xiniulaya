import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../services/app_log.dart';
import '../theme.dart';

/// v7 播放页八格工具位（`.tools .t`）：66dp 高、图标 20、文字 10/500。
///
/// 命中区域就是整格 66×W。历史版本只把 [InkWell] 盖在图标那一小块上，
/// 结果是“点图标有反应、点文字没反应”。这里做了两层保险：
/// 1. 外层 [GestureDetector] 用 `opaque` 覆盖整格（文字、留白都算命中）；
/// 2. 内层 [InkWell] 只负责水波，两者不会重复触发（手势竞技场里深层节点胜出）。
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
    this.trailing,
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

  /// 该工具当前处于开启态（点赞 / 定时 / 文稿）：朱砂文字 + 浅朱底。
  final bool active;

  /// 可选的第二行（倍速的“倍速”、定时的说明）。
  final String? subLabel;

  /// 紧跟文案的小图标（如已下载的小勾）。
  final Widget? trailing;

  /// Exact hit box; defaults to a square of [size].
  final double? width;
  final double? height;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      'lib/common/widgets/playback_action_button.dart::PlaybackActionButton.build',
    );

    final palette = AppPalette.of(context);
    final enabled = onPressed != null;
    final foreground = !enabled
        ? palette.textFaint
        : active
        ? palette.accent
        : emphasized
        ? palette.onAccent
        : palette.textSecondary;
    final extent = math.max(44.0, size);
    final sub = subLabel;
    final radius = BorderRadius.circular(AppMetric.radiusChip + 4);

    // 固定 66dp 的格子里放 10px 文案：系统字体放大后（用户把字号调大）
    // 文字会顶出格子甚至压住图标，所以格内文字最多按 1.15 倍渲染。
    final content = MediaQuery.withClampedTextScaling(
      minScaleFactor: 1,
      maxScaleFactor: 1.15,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          IconTheme.merge(
            data: IconThemeData(size: 20, color: foreground),
            child: icon,
          ),
          const SizedBox(height: 5),
          if (trailing == null)
            Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10,
                height: 1.2,
                fontWeight: FontWeight.w500,
                letterSpacing: .1,
                color: foreground,
              ),
            )
          else
            Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10,
                      height: 1.2,
                      fontWeight: FontWeight.w500,
                      letterSpacing: .1,
                      color: foreground,
                    ),
                  ),
                ),
                const SizedBox(width: 2),
                trailing!,
              ],
            ),
          if (sub != null && sub.isNotEmpty)
            Text(
              sub,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 9.5,
                height: 1.2,
                color: palette.textFaint,
              ),
            ),
        ],
      ),
    );

    return Semantics(
      button: true,
      enabled: enabled,
      selected: active,
      label: tooltip ?? label,
      child: SizedBox(
        width: width ?? extent,
        height: height ?? extent,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onPressed,
          child: Material(
            color: Colors.transparent,
            borderRadius: radius,
            child: InkWell(
              onTap: onPressed,
              borderRadius: radius,
              child: Center(
                child: showLabel
                    ? content
                    : IconTheme.merge(
                        data: IconThemeData(size: 20, color: foreground),
                        child: icon,
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
