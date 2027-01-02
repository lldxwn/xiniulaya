import 'package:flutter/material.dart';

/// 全局根导航器。
///
/// 桌面端底栏播放器与页面导航器在布局中是并列节点、不在导航器子树内，
/// 从底栏触发的弹窗无法通过 `Navigator.of(context)` 找到导航器；
/// 统一通过这个 key 兜底拿根导航器。
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

/// showLocalPanel 弹出的面板路由统一标记。
///
/// 用途一：快捷按钮“再次点击收回面板”的开关交互（LocalPanelSession）。
/// 用途二：面板属于轻量弹层，不算阻断式弹窗——dock 播放条在面板打开期间
/// 保持可点击（见 app.dart 的 _PlayerRouteObserver.hasPopup）。
const String kLocalPanelRouteName = 'xiniulayaLocalPanel';
