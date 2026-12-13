import 'package:flutter/material.dart';

import "../../services/app_log.dart";
import "../theme.dart";

/// A quiet tab in one of two shapes.
///
/// * default: a 40dp label with a 2dp accent underline, no pill and no border;
/// * [compact]: a 32dp chip, used for dense filter rows.
class AppTabButton extends StatelessWidget {
  const AppTabButton({
    required this.label,
    required this.selected,
    required this.onPressed,
    this.icon,
    this.compact = false,
    super.key,
  });

  final String label;
  final bool selected;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/common/widgets/app_tab_button.dart::AppTabButton.build",
    );

    final palette = AppPalette.of(context);
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 160);
    final radius = BorderRadius.circular(AppMetric.radiusChip);
    final label_ = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(
            icon,
            size: 16,
            color: selected ? palette.accent : palette.textSecondary,
          ),
          const SizedBox(width: 6),
        ],
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: compact
                ? AppType.chipLabel(palette, selected: selected)
                : AppType.tabLabel(palette, selected: selected),
          ),
        ),
      ],
    );
    return Semantics(
      selected: selected,
      button: true,
      inMutuallyExclusiveGroup: true,
      child: compact
          ? Padding(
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
                      child: Center(child: label_),
                    ),
                  ),
                ),
              ),
            )
          : ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 240),
              child: SizedBox(
                height: AppMetric.tabRowHeight,
                child: InkWell(
                  onTap: onPressed,
                  borderRadius: radius,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: label_,
                      ),
                      const SizedBox(height: 6),
                      AnimatedContainer(
                        duration: duration,
                        curve: Curves.easeOutCubic,
                        height: 2,
                        width: selected ? 24 : 8,
                        decoration: BoxDecoration(
                          color: selected
                              ? palette.accent
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(1),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}

/// Keeps one row of tabs at [AppMetric.tabRowHeight] with horizontal scrolling.
class AppTabStrip extends StatefulWidget {
  const AppTabStrip({required this.children, super.key});

  final List<Widget> children;

  @override
  State<AppTabStrip> createState() {
    AppLog.instance.trace(
      "lib/common/widgets/app_tab_button.dart::AppTabStrip.createState",
    );
    return _AppTabStripState();
  }
}

class _AppTabStripState extends State<AppTabStrip> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    AppLog.instance.trace(
      "lib/common/widgets/app_tab_button.dart::_AppTabStripState.dispose",
    );

    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/common/widgets/app_tab_button.dart::_AppTabStripState.build",
    );
    return SizedBox(
      height: AppMetric.tabRowHeight,
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        child: SingleChildScrollView(
          controller: _scroll,
          primary: false,
          scrollDirection: Axis.horizontal,
          child: Row(mainAxisSize: MainAxisSize.min, children: widget.children),
        ),
      ),
    );
  }
}
