import 'dart:async' show unawaited;
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import "../../services/app_log.dart";
import "../theme.dart";
import "app_navigator.dart";

/// 同一组快捷按钮共享的面板会话协调器。
///
/// 交互约定：同一按钮再次点击＝收起面板；面板开着时点击其他按钮＝
/// 先收起旧面板再弹新的。按钮包括底栏的倍速、顺序模式、片头片尾、列表。
abstract final class LocalPanelSession {
  static Future<void>? _active;
  static String? _kind;

  static void toggle(String kind, Future<void> Function() open) {
    AppLog.instance.trace(
      "lib/common/widgets/local_panel.dart::LocalPanelSession.toggle",
    );
    if (_kind == kind && _active != null) {
      _close();
      return;
    }
    _close();
    final panel = open();
    _active = panel;
    _kind = kind;
    unawaited(
      panel.whenComplete(() {
        if (identical(_active, panel)) {
          _active = null;
          _kind = null;
        }
      }),
    );
  }

  /// 只收起栈顶恰好是我们面板的那一层；栈顶不是面板时是安全空操作，
  /// 不会误伤其他路由（与旧会话的裸 pop 相比没有误 pop 的竞态）。
  static void _close() {
    _active = null;
    _kind = null;
    final navigator = appNavigatorKey.currentState;
    if (navigator == null) return;
    var popped = false;
    navigator.popUntil((route) {
      if (popped) return true;
      popped = route.settings.name == kLocalPanelRouteName;
      return !popped;
    });
  }
}

/// Keeps short player tasks over the current page on both phones and desktops.
Future<T?> showLocalPanel<T>({
  required BuildContext context,
  required String title,
  required WidgetBuilder builder,
  double width = 480,
  double height = 680,
  ValueListenable<double>? heightListenable,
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
    final screen = MediaQuery.sizeOf(context);
    final wide = screen.width >= 700;
    // 横屏手机高度有限，压缩面板标题栏，给列表内容多留一行空间。
    final compactHeader = screen.height < 480;
    return Material(
      color: palette.raised,
      clipBehavior: Clip.antiAlias,
      borderRadius: BorderRadius.circular(22),
      child: Column(
        children: [
          if (showHeader) ...[
            SizedBox(
              height: compactHeader ? 42 : 52,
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

  final screen = MediaQuery.sizeOf(context);
  if (screen.width >= 700) {
    final landscape = screen.width > screen.height;
    // 横屏（手机横屏、平板横屏）时屏幕高度很小：收窄四周留白并放宽面板，
    // 让弹窗接近可用高度，列表、评论等内容能显示更多行。
    final inset = landscape
        ? const EdgeInsets.symmetric(horizontal: 12, vertical: 8)
        : const EdgeInsets.fromLTRB(24, 64, 20, 24);
    final maxPanelWidth = math.max(0.0, screen.width - inset.horizontal);
    final maxPanelHeight = math.max(0.0, screen.height - inset.vertical);
    final panelWidth = math.min(
      landscape ? math.min(math.max(width, screen.width * 0.72), 720.0) : width,
      maxPanelWidth,
    );
    final panelHeight = math.min(height, maxPanelHeight);
    // 桌面端底栏播放器不在 Navigator 子树内，showDialog→Navigator.of 会
    // 空指针崩溃；找不到祖先时用根导航器兜底，直接压入弹窗路由。
    final navigator =
        Navigator.maybeOf(context) ?? appNavigatorKey.currentState;
    if (navigator == null) {
      throw StateError('showLocalPanel: no Navigator available');
    }
    final themes = InheritedTheme.capture(
      from: context,
      to: navigator.context,
    );
    return navigator.push<T>(
      DialogRoute<T>(
        context: context,
        themes: themes,
        settings: const RouteSettings(name: kLocalPanelRouteName),
        barrierColor: colors.scrim.withValues(alpha: dark ? .34 : .18),
        barrierDismissible: true,
        barrierLabel:
            MaterialLocalizations.of(context).modalBarrierDismissLabel,
        useSafeArea: true,
        traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
        animationStyle: animationStyle,
        builder: (context) {
          AppLog.instance.trace(
            "lib/common/widgets/local_panel.dart::showLocalPanel.closure#1",
          );
          return Dialog(
            alignment: Alignment.centerRight,
            insetPadding: inset,
            elevation: 16,
            shadowColor: colors.shadow.withValues(alpha: dark ? .32 : .14),
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(color: colors.outlineVariant),
            ),
            clipBehavior: Clip.antiAlias,
            constraints: BoxConstraints(maxWidth: panelWidth),
            child: heightListenable == null
                ? SizedBox(
                    width: panelWidth,
                    height: panelHeight,
                    child: frame(context),
                  )
                : ValueListenableBuilder<double>(
                    valueListenable: heightListenable,
                    builder: (context, value, _) => SizedBox(
                      width: panelWidth,
                      height: math.min(value, maxPanelHeight),
                      child: frame(context),
                    ),
                  ),
          );
        },
      ),
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    routeSettings: const RouteSettings(name: kLocalPanelRouteName),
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
            final maxHeight = constraints.maxHeight * 0.9;
            if (heightListenable == null) {
              return SizedBox(
                height: math.min(height, maxHeight),
                child: frame(context),
              );
            }
            return ValueListenableBuilder<double>(
              valueListenable: heightListenable,
              builder: (context, value, _) => SizedBox(
                height: math.min(value, maxHeight),
                child: frame(context),
              ),
            );
          },
        ),
      );
    },
  );
}
