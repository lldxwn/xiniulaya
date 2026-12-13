import 'package:flutter/material.dart';

import '../../services/app_log.dart';
import '../theme.dart';

/// Equal-width tab row whose 20 × 2 accent underline interpolates with the
/// pager instead of jumping after the tap.
///
/// [progress] is the continuous page position (`2.4` = 40 % from tab 2 to 3),
/// so a drag moves the underline at exactly the same rate as the content.
class AppSegmentedTabs extends StatelessWidget {
  const AppSegmentedTabs({
    required this.labels,
    required this.progress,
    required this.selected,
    required this.onSelected,
    this.padding = const EdgeInsets.symmetric(horizontal: 8),
    super.key,
  });

  final List<String> labels;
  final double progress;
  final int selected;
  final ValueChanged<int> onSelected;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/common/widgets/app_segmented_tabs.dart::AppSegmentedTabs.build",
    );

    final palette = AppPalette.of(context);
    return SizedBox(
      height: AppMetric.tabRowHeight,
      child: Padding(
        padding: padding,
        child: LayoutBuilder(
          builder: (context, constraints) {
            AppLog.instance.trace(
              "lib/common/widgets/app_segmented_tabs.dart::AppSegmentedTabs.build.closure#1",
            );
            final cell = constraints.maxWidth / labels.length;
            final clamped = progress.clamp(0.0, (labels.length - 1).toDouble());
            return Stack(
              children: [
                Row(
                  children: [
                    for (final (index, label) in labels.indexed)
                      Expanded(
                        child: Semantics(
                          button: true,
                          selected: selected == index,
                          inMutuallyExclusiveGroup: true,
                          label: label,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(
                              AppMetric.radiusChip,
                            ),
                            onTap: () {
                              AppLog.instance.trace(
                                "lib/common/widgets/app_segmented_tabs.dart::AppSegmentedTabs.build.closure#1.closure#1",
                              );
                              onSelected(index);
                            },
                            child: Center(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 2,
                                  ),
                                  child: Text(
                                    label,
                                    maxLines: 1,
                                    style: TextStyle(
                                      fontSize: 14,
                                      height: 1.2,
                                      letterSpacing: .01,
                                      fontWeight: selected == index
                                          ? FontWeight.w600
                                          : FontWeight.w500,
                                      color: selected == index
                                          ? palette.textPrimary
                                          : palette.textFaint,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                Positioned(
                  left: cell * clamped + (cell - 20) / 2,
                  bottom: 4,
                  child: Container(
                    width: 20,
                    height: 2,
                    decoration: BoxDecoration(
                      color: palette.accent,
                      borderRadius: BorderRadius.circular(1),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
