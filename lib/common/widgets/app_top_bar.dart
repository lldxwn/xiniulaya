import 'package:flutter/material.dart';

import "../../services/app_log.dart";
import "../theme.dart";
import "app_header.dart";

/// A 44dp page bar: a quiet title on the left, a 48dp leading slot and a short
/// action list on the right.
///
/// It only re-dresses [AppHeader] so the Windows window controls, tooltips and
/// the global `AppBarTheme` keep working.
class AppTopBar extends StatelessWidget implements PreferredSizeWidget {
  const AppTopBar({
    required this.title,
    this.leading,
    this.actions = const [],
    this.automaticallyImplyLeading = true,
    this.centerTitle,
    this.showBrand = false,
    this.titleStyle,
    this.windowControls = true,
    this.allowMaximize = true,
    this.closeTooltip = '关闭窗口',
    super.key,
  });

  final String title;
  final Widget? leading;
  final List<Widget> actions;
  final bool automaticallyImplyLeading;
  final bool? centerTitle;
  final bool showBrand;

  /// Overrides the default 17/w600 page title, for example the now-playing line.
  final TextStyle? titleStyle;
  final bool windowControls;
  final bool allowMaximize;
  final String closeTooltip;

  @override
  Size get preferredSize {
    AppLog.instance.trace(
      "lib/common/widgets/app_top_bar.dart::AppTopBar.preferredSize.get",
    );
    return const Size.fromHeight(AppMetric.topBarHeight);
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/common/widgets/app_top_bar.dart::AppTopBar.build",
    );

    final palette = AppPalette.of(context);
    return AppHeader(
      title: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: titleStyle ?? AppType.pageTitle(palette),
      ),
      leading: leading,
      leadingWidth: AppMetric.touchTarget,
      actions: actions,
      automaticallyImplyLeading: automaticallyImplyLeading,
      centerTitle: centerTitle,
      showBrand: showBrand,
      toolbarHeight: AppMetric.topBarHeight,
      windowControls: windowControls,
      allowMaximize: allowMaximize,
      closeTooltip: closeTooltip,
    );
  }
}
