import 'package:flutter/material.dart';

import "../../services/app_log.dart";
import "../theme.dart";

/// A single 32dp filter chip. Selected chips use the accent wash, everything
/// else stays on the recessed plane so a row of chips never reads as buttons.
class AppChip extends StatelessWidget {
  const AppChip({
    required this.label,
    required this.selected,
    required this.onPressed,
    this.icon,
    super.key,
  });

  final String label;
  final bool selected;
  final VoidCallback? onPressed;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/common/widgets/app_chip_bar.dart::AppChip.build",
    );

    final palette = AppPalette.of(context);
    final radius = BorderRadius.circular(AppMetric.radiusChip);
    final icon = this.icon;
    return Semantics(
      selected: selected,
      button: true,
      inMutuallyExclusiveGroup: true,
      child: Padding(
        padding: const EdgeInsets.only(right: 8),
        child: SizedBox(
          height: AppMetric.chipHeight,
          child: Material(
            color: selected ? palette.accentSoft : palette.sunken,
            borderRadius: radius,
            child: InkWell(
              onTap: onPressed,
              borderRadius: radius,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (icon != null) ...[
                      Icon(
                        icon,
                        size: 14,
                        color: selected ? palette.accent : palette.textFaint,
                      ),
                      const SizedBox(width: 6),
                    ],
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.chipLabel(palette, selected: selected),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A horizontally scrolling row of [AppChip]s.
class AppChipBar extends StatelessWidget {
  const AppChipBar({
    required this.children,
    this.padding = const EdgeInsets.symmetric(
      horizontal: AppMetric.pageHorizontal,
    ),
    super.key,
  });

  final List<Widget> children;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/common/widgets/app_chip_bar.dart::AppChipBar.build",
    );
    return SizedBox(
      height: AppMetric.chipHeight,
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        child: SingleChildScrollView(
          primary: false,
          scrollDirection: Axis.horizontal,
          padding: padding,
          child: Row(mainAxisSize: MainAxisSize.min, children: children),
        ),
      ),
    );
  }
}
