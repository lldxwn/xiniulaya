import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../theme.dart';

/// 设计稿 v7 的线性图标（assets/icons 下 47 个 SVG，来自设计稿 symbol 定义）。
///
/// 统一 24 viewBox、stroke-width 1.7、圆头圆角，颜色用 [colorFilter] 染色，
/// 保证与设计稿逐像素一致，而不是拿 Material Icons 近似。
class AppIcon extends StatelessWidget {
  const AppIcon(
    this.name, {
    this.size = 20,
    this.color,
    this.semanticLabel,
    super.key,
  });

  /// 设计稿 symbol id，如 `i-search`。
  final String name;
  final double size;

  /// 为空时取当前 [AppPalette.textPrimary]。
  final Color? color;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final tint = color ?? AppPalette.of(context).textPrimary;
    return SvgPicture.asset(
      'assets/icons/$name.svg',
      width: size,
      height: size,
      colorFilter: ColorFilter.mode(tint, BlendMode.srcIn),
      semanticsLabel: semanticLabel,
    );
  }
}
