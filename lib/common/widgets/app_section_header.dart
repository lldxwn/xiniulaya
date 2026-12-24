import 'package:flutter/material.dart';

import "../../services/app_log.dart";
import "../theme.dart";

/// A section heading with an optional "more" affordance.
///
/// The heading carries no background: sections are separated by whitespace so
/// the content, not the chrome, owns the screen.
class AppSectionHeader extends StatelessWidget {
  const AppSectionHeader({
    required this.title,
    this.onMore,
    this.onTitleTap,
    this.busy = false,
    this.moreLabel = '更多',
    this.padding = const EdgeInsets.only(top: 18, bottom: 9),
    super.key,
  });

  final String title;
  final VoidCallback? onMore;
  final VoidCallback? onTitleTap;
  final bool busy;
  final String moreLabel;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/common/widgets/app_section_header.dart::AppSectionHeader.build",
    );

    final palette = AppPalette.of(context);
    return Padding(
      padding: padding,
      child: Row(
        children: [
          Expanded(
            child: onTitleTap == null
                ? Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.sectionTitle(palette),
                  )
                : InkWell(
                    onTap: onTitleTap,
                    borderRadius: BorderRadius.circular(AppMetric.radiusChip),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppType.sectionTitle(palette),
                            ),
                          ),
                          if (busy) ...[
                            const SizedBox(width: 6),
                            SizedBox.square(
                              dimension: 12,
                              child: CircularProgressIndicator(
                                strokeWidth: 1.6,
                                color: palette.accent,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
          ),
          if (onMore != null) ...[
            const SizedBox(width: 8),
            InkWell(
              onTap: onMore,
              borderRadius: BorderRadius.circular(AppMetric.radiusChip),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(moreLabel, style: AppType.sectionMore(palette)),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 16,
                      color: palette.textFaint,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
