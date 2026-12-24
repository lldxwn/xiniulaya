import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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
    this.titleWidget,
    this.leading,
    this.actions = const [],
    this.automaticallyImplyLeading = true,
    this.centerTitle,
    this.showBrand = false,
    this.titleStyle,
    this.windowControls = true,
    this.allowMaximize = true,
    this.closeTooltip = '关闭窗口',
    this.backgroundColor,
    this.systemOverlayStyle,
    this.toolbarHeight = AppMetric.topBarHeight,
    super.key,
  });

  final String title;

  /// Replaces the single-line [title] text, for example a two-line player bar.
  final Widget? titleWidget;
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

  /// 为空时沿用全局 AppBar 背景；播放页传入透明色让顶栏与背景融合。
  final Color? backgroundColor;

  /// 透明顶栏时显式指定状态栏图标亮度。
  final SystemUiOverlayStyle? systemOverlayStyle;

  /// 顶栏高度，默认 52dp；横屏播放页可压缩以留出更多内容空间。
  final double toolbarHeight;

  @override
  Size get preferredSize {
    AppLog.instance.trace(
      "lib/common/widgets/app_top_bar.dart::AppTopBar.preferredSize.get",
    );
    return Size.fromHeight(toolbarHeight);
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/common/widgets/app_top_bar.dart::AppTopBar.build",
    );

    final palette = AppPalette.of(context);
    return AppHeader(
      title:
          titleWidget ??
          Text(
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
      toolbarHeight: toolbarHeight,
      backgroundColor: backgroundColor,
      systemOverlayStyle: systemOverlayStyle,
      windowControls: windowControls,
      allowMaximize: allowMaximize,
      closeTooltip: closeTooltip,
    );
  }
}
