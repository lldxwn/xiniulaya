import 'package:flutter/material.dart';

/// 全局根导航器。
///
/// 桌面端底栏播放器与页面导航器在布局中是并列节点、不在导航器子树内，
/// 从底栏触发的弹窗无法通过 `Navigator.of(context)` 找到导航器；
/// 统一通过这个 key 兜底拿根导航器。
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();
