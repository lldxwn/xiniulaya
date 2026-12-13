import 'dart:math' as math;

import 'package:flutter/material.dart';

import "../../services/app_log.dart";
import "../theme.dart";

/// Keeps short player tasks over the current page on both phones and desktops.
Future<T?> showLocalPanel<T>({
  required BuildContext context,
  required String title,
  required WidgetBuilder builder,
  double width = 480,
  double height = 680,
  bool showHeader = true,
}) {
  AppLog.instance.trace("lib/common/widgets/local_panel.dart::showLocalPanel");
  final theme = Theme.of(context);
  final colors = theme.colorScheme;
  final dark = theme.brightness == Brightness.dark;
  final animationStyle = MediaQuery.disableAnimationsOf(context)
      ? AnimationStyle.noAnimation
      : const AnimationStyle(
          duration: Duration(milliseconds: 180),
          reverseDuration: Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );

  Widget frame(BuildContext context) {
    AppLog.instance.trace(
      "lib/common/widgets/local_panel.dart::showLocalPanel.frame",
    );
    final palette = AppPalette.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 700;
    return Material(
      color: palette.raised,
      clipBehavior: Clip.antiAlias,
      borderRadius: BorderRadius.circular(22),
      child: Column(
        children: [
          if (showHeader) ...[
            SizedBox(
              height: 52,
              child: Row(
                children: [
                  const SizedBox(width: 20),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16.5,
                        height: 1.2,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -.1,
                        color: palette.textPrimary,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '收起$title',
                    onPressed: () {
                      AppLog.instance.trace(
                        "lib/common/widgets/local_panel.dart::showLocalPanel.frame.closure#1",
                      );
                      Navigator.of(context).maybePop();
                    },
                    icon: Icon(
                      wide
                          ? Icons.close_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      size: 22,
                      color: palette.textSecondary,
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
              ),
            ),
            Divider(height: 1, thickness: 1, color: palette.hairline),
          ],
          Expanded(child: builder(context)),
        ],
      ),
    );
  }

  if (MediaQuery.sizeOf(context).width >= 700) {
    return showDialog<T>(
      context: context,
      barrierColor: colors.scrim.withValues(alpha: dark ? .34 : .18),
      animationStyle: animationStyle,
      builder: (context) {
        AppLog.instance.trace(
          "lib/common/widgets/local_panel.dart::showLocalPanel.closure#1",
        );
        return Dialog(
          alignment: Alignment.centerRight,
          insetPadding: const EdgeInsets.fromLTRB(24, 64, 20, 24),
          elevation: 16,
          shadowColor: colors.shadow.withValues(alpha: dark ? .32 : .14),
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: colors.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          constraints: BoxConstraints(maxWidth: width),
          child: SizedBox(width: width, height: height, child: frame(context)),
        );
      },
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    sheetAnimationStyle: animationStyle,
    // Drag dismissal calls pop directly and bypasses forms' saving PopScopes.
    enableDrag: false,
    useSafeArea: true,
    builder: (context) {
      AppLog.instance.trace(
        "lib/common/widgets/local_panel.dart::showLocalPanel.closure#2",
      );
      return Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            AppLog.instance.trace(
              "lib/common/widgets/local_panel.dart::showLocalPanel.closure#2.closure#1",
            );
            return SizedBox(
              height: math.min(height, constraints.maxHeight * 0.9),
              child: frame(context),
            );
          },
        ),
      );
    },
  );
}
