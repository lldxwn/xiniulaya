import 'package:flutter/material.dart';

import "../../services/app_log.dart";
import "../theme.dart";

/// A calm empty state: a soft icon block, one headline, one short explanation
/// and up to two actions.
class AppEmptyState extends StatelessWidget {
  const AppEmptyState({
    required this.icon,
    required this.title,
    this.description,
    this.primaryLabel,
    this.onPrimary,
    this.secondaryLabel,
    this.onSecondary,
    this.hints = const [],
    this.scrollable = true,
    super.key,
  });

  final IconData icon;
  final String title;
  final String? description;
  final String? primaryLabel;
  final VoidCallback? onPrimary;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;

  /// Short footnote lines rendered under the actions.
  final List<String> hints;

  /// Set to false when the parent already scrolls.
  final bool scrollable;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/common/widgets/app_empty_state.dart::AppEmptyState.build",
    );

    final palette = AppPalette.of(context);
    final description = this.description;
    final primaryLabel = this.primaryLabel;
    final secondaryLabel = this.secondaryLabel;
    final content = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 320),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: palette.accentSoft,
              borderRadius: BorderRadius.circular(AppMetric.radiusDock),
            ),
            child: SizedBox.square(
              dimension: 120,
              child: Icon(icon, size: 40, color: palette.accent),
            ),
          ),
          const SizedBox(height: AppMetric.sectionGap),
          Text(
            title,
            textAlign: TextAlign.center,
            style: AppType.emptyTitle(palette),
          ),
          if (description != null) ...[
            const SizedBox(height: AppMetric.titleToContent),
            Text(
              description,
              textAlign: TextAlign.center,
              style: AppType.emptyBody(palette),
            ),
          ],
          if (primaryLabel != null && onPrimary != null) ...[
            const SizedBox(height: AppMetric.sectionGap),
            SizedBox(
              width: double.infinity,
              height: AppMetric.buttonHeight,
              child: FilledButton(
                onPressed: onPrimary,
                child: Text(primaryLabel),
              ),
            ),
          ],
          if (secondaryLabel != null && onSecondary != null) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              height: AppMetric.buttonHeight,
              child: TextButton(
                onPressed: onSecondary,
                child: Text(
                  secondaryLabel,
                  style: TextStyle(color: palette.textSecondary),
                ),
              ),
            ),
          ],
          if (hints.isNotEmpty) ...[
            const SizedBox(height: AppMetric.sectionGap),
            for (final hint in hints)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(
                  hint,
                  textAlign: TextAlign.center,
                  style: AppType.hint(palette),
                ),
              ),
          ],
        ],
      ),
    );
    const padding = EdgeInsets.symmetric(
      horizontal: AppMetric.pageHorizontal * 2,
      vertical: AppMetric.sectionGap,
    );
    if (!scrollable) {
      return Center(child: Padding(padding: padding, child: content));
    }
    return Center(
      child: SingleChildScrollView(padding: padding, child: content),
    );
  }
}
