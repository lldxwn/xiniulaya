import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import '../../services/app_log.dart';
import '../theme.dart';
import 'app_icon.dart';
import 'logged_network_image.dart';

/// One of the two side entries in the floating dock.
class AppDockDestination {
  const AppDockDestination({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;

  /// 设计稿 symbol id，如 `i-explore`。
  final String icon;
  final bool selected;
  final VoidCallback onTap;
}

const double _dockSidePadding = 14;
const double _dockCenterWidth = 64;
const double _dockMaxWidth = 292;

/// The single floating liquid-glass dock of the app.
///
/// 液态玻璃材质由「轻透亮面 + 极轻背景折射 + 顶部镜面高光 + 底部折射亮边 +
/// 双层高光描边」构成；选中指示器是一枚会跟随手指位移、拉伸并在松手后
/// 弹性回弹的液态胶囊。左右按住横向拖动可切换「发现 / 书架」，
/// 中间播放碟仍只负责打开播放器。
class AppGlassDock extends StatefulWidget {
  const AppGlassDock({
    required this.leading,
    required this.trailing,
    required this.onPlayer,
    required this.playerKey,
    this.trackTitle,
    this.coverUrl,
    this.playing = false,
    this.progress,
    this.scrolling = false,
    this.tint,
    super.key,
  });

  final AppDockDestination leading;
  final AppDockDestination trailing;
  final VoidCallback onPlayer;
  final GlobalKey playerKey;
  final String? trackTitle;
  final String? coverUrl;
  final bool playing;
  final double? progress;
  final bool scrolling;
  final Color? tint;

  @override
  State<AppGlassDock> createState() {
    AppLog.instance.trace(
      "lib/common/widgets/app_glass_dock.dart::AppGlassDock.createState",
    );
    return _AppGlassDockState();
  }
}

class _AppGlassDockState extends State<AppGlassDock>
    with TickerProviderStateMixin {
  /// 0 = 发现, 1 = 书架。拖动时直接修改 value，松手后弹簧吸附。
  late final AnimationController _position = AnimationController(
    vsync: this,
    value: widget.trailing.selected ? 1 : 0,
    duration: const Duration(milliseconds: 420),
  );

  /// 液态拉伸量（0 ~ .3），拖动时随速度被拉长，松手回弹。
  late final AnimationController _stretch = AnimationController(
    vsync: this,
    value: 0,
    duration: const Duration(milliseconds: 320),
  );

  late double _target = widget.trailing.selected ? 1 : 0;
  bool _dragging = false;
  double _dragStart = 0;
  double _dragDx = 0;
  double _travel = 200;
  bool _reduceMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
  }

  @override
  void didUpdateWidget(covariant AppGlassDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.trailing.selected ? 1.0 : 0.0;
    if (next != _target) {
      _target = next;
      if (!_dragging) _settleTo(next, 0);
    }
  }

  @override
  void dispose() {
    _position.dispose();
    _stretch.dispose();
    super.dispose();
  }

  void _settleTo(double target, double velocity) {
    if (_reduceMotion) {
      _position.value = target;
      return;
    }
    final clampedVelocity = velocity.clamp(-6.0, 6.0).toDouble();
    _position.animateWith(
      SpringSimulation(
        SpringDescription.withDampingRatio(
          mass: 1,
          stiffness: 420,
          ratio: 0.74,
        ),
        _position.value,
        target,
        clampedVelocity,
      ),
    );
  }

  void _releaseStretch() {
    if (_reduceMotion) {
      _stretch.value = 0;
      return;
    }
    _stretch.animateTo(
      0,
      duration: const Duration(milliseconds: 340),
      curve: Curves.easeOutCubic,
    );
  }

  void _pulse() {
    if (_reduceMotion) return;
    _stretch.value = 0.13;
    _stretch.animateTo(
      0,
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
    );
  }

  void _onDragStart(DragStartDetails details) {
    _position.stop();
    _stretch.stop();
    _dragStart = _position.value;
    _dragDx = 0;
    setState(() => _dragging = true);
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (!_dragging) return;
    _dragDx += details.delta.dx;
    final fraction = (_dragStart + _dragDx / _travel).clamp(0.0, 1.0);
    _position.value = fraction;
    // 跟随手指速度把液滴横向拉长，停住时自然回缩。
    final pulse = (details.delta.dx.abs() * 0.055).clamp(0.0, 0.3);
    _stretch.value = (_stretch.value * 0.76 + pulse * 0.24).clamp(0.0, 0.3);
  }

  void _onDragEnd(DragEndDetails details) {
    if (!_dragging) return;
    final fraction = _position.value;
    final velocity = ((details.primaryVelocity ?? 0) / _travel)
        .clamp(-6.0, 6.0)
        .toDouble();
    final double target;
    if (velocity > 1.8) {
      target = 1;
    } else if (velocity < -1.8) {
      target = 0;
    } else {
      target = fraction >= 0.5 ? 1 : 0;
    }
    setState(() => _dragging = false);
    _releaseStretch();
    _target = target;
    _settleTo(target, velocity);
    final current = widget.trailing.selected ? 1.0 : 0.0;
    if (target != current) {
      if (target >= 0.5) {
        widget.trailing.onTap();
      } else {
        widget.leading.onTap();
      }
    }
  }

  void _onDragCancel() {
    if (!_dragging) return;
    setState(() => _dragging = false);
    _releaseStretch();
    _settleTo(_target, 0);
  }

  static ColorFilter _saturation(double amount) {
    final r = 0.2126, g = 0.7152, b = 0.0722;
    final inv = 1 - amount;
    return ColorFilter.matrix(<double>[
      inv * r + amount,
      inv * g,
      inv * b,
      0,
      0,
      inv * r,
      inv * g + amount,
      inv * b,
      0,
      0,
      inv * r,
      inv * g,
      inv * b + amount,
      0,
      0,
      0,
      0,
      0,
      1,
      0,
    ]);
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/common/widgets/app_glass_dock.dart::AppGlassDock.build",
    );

    final palette = AppPalette.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final reduceEffects =
        _reduceMotion || MediaQuery.sizeOf(context).width < 360;
    // 高透光水滴玻璃：几乎不上色，让下方内容直接透射进来。
    final top = Colors.white.withValues(
      alpha: (dark ? .06 : .10) + (widget.scrolling ? .04 : 0),
    );
    final bottom = Colors.white.withValues(
      alpha: (dark ? .02 : .04) + (widget.scrolling ? .02 : 0),
    );
    const radius = AppMetric.dockHeight / 2;

    final glassContent = Stack(
      fit: StackFit.expand,
      children: [
        // 1. 通透渐变底层；减少动效时退化为接近纯色的玻璃。
        if (!reduceEffects)
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  top,
                  Colors.white.withValues(alpha: dark ? .01 : .02),
                  bottom,
                ],
                stops: const [0, .55, 1],
              ),
            ),
          ),
        // 2. 镜面高光、底部折射亮边与双层描边。
        if (!reduceEffects)
          CustomPaint(
            painter: _LiquidGlassPainter(
              edge: palette.glassEdge,
              dark: dark,
              radius: radius,
            ),
          ),
        // 3. 跟随手指移动、可拉伸的液态选中指示器。
        if (!reduceEffects)
          AnimatedBuilder(
            animation: Listenable.merge([_position, _stretch]),
            builder: (context, _) {
              return CustomPaint(
                painter: _DockLensPainter(
                  fraction: _position.value,
                  stretch: _stretch.value.clamp(0.0, 0.3),
                  height: AppMetric.dockHeight,
                  accent: palette.accent,
                  dark: dark,
                  dragging: _dragging,
                ),
              );
            },
          ),
        // 4. 图标与中心播放碟。
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: _dockSidePadding),
          child: Row(
            children: [
              Expanded(
                child: AnimatedBuilder(
                  animation: _position,
                  builder: (context, _) => _DockItem(
                    destination: widget.leading,
                    highlight: (1 - _position.value).clamp(0.0, 1.0),
                    onTap: () {
                      _pulse();
                      widget.leading.onTap();
                    },
                  ),
                ),
              ),
              _DockCenter(
                onPlayer: widget.onPlayer,
                playerKey: widget.playerKey,
                trackTitle: widget.trackTitle,
                coverUrl: widget.coverUrl,
                playing: widget.playing,
                progress: widget.progress,
              ),
              Expanded(
                child: AnimatedBuilder(
                  animation: _position,
                  builder: (context, _) => _DockItem(
                    destination: widget.trailing,
                    highlight: _position.value.clamp(0.0, 1.0),
                    onTap: () {
                      _pulse();
                      widget.trailing.onTap();
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SafeArea(
          top: false,
          minimum: const EdgeInsets.only(bottom: 22),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Center(
              child: SizedBox(
                width: math.min(
                  _dockMaxWidth,
                  MediaQuery.sizeOf(context).width - 32,
                ),
                height: AppMetric.dockHeight,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final width = constraints.maxWidth;
                    final slotWidth = math.max(
                      0.0,
                      (width - _dockSidePadding * 2 - _dockCenterWidth) / 2,
                    );
                    _travel = math.max(
                      1,
                      width - _dockSidePadding * 2 - slotWidth,
                    );

                    return GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onHorizontalDragStart: _onDragStart,
                      onHorizontalDragUpdate: _onDragUpdate,
                      onHorizontalDragEnd: _onDragEnd,
                      onHorizontalDragCancel: _onDragCancel,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(radius),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(
                                alpha: dark ? .50 : .16,
                              ),
                              blurRadius: 26,
                              offset: const Offset(0, 12),
                            ),
                          ],
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(radius),
                          child: reduceEffects
                              ? ColoredBox(
                                  color: palette.raised.withValues(alpha: .92),
                                  child: glassContent,
                                )
                              : BackdropFilter(
                                  // 只保留极轻的折光感，背景内容清晰透出。
                                  filter: ui.ImageFilter.compose(
                                    outer: ui.ImageFilter.blur(
                                      sigmaX: 1.6,
                                      sigmaY: 1.6,
                                    ),
                                    inner: _saturation(1.1),
                                  ),
                                  child: glassContent,
                                ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _DockItem extends StatelessWidget {
  const _DockItem({
    required this.destination,
    required this.highlight,
    required this.onTap,
  });

  final AppDockDestination destination;

  /// 0 = 未选中，1 = 完全选中；拖动时会连续变化。
  final double highlight;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/common/widgets/app_glass_dock.dart::_DockItem.build",
    );

    final palette = AppPalette.of(context);
    final selected = destination.selected;
    final t = highlight.clamp(0.0, 1.0);
    final color =
        Color.lerp(palette.textSecondary, palette.accent, t) ??
        palette.textSecondary;
    return Semantics(
      button: true,
      selected: selected,
      label: destination.label,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppMetric.dockPillHeight / 2),
        onTap: onTap,
        child: Center(
          child: SizedBox(
            width: AppMetric.dockPillWidth,
            height: AppMetric.dockPillHeight,
            child: Transform.translate(
              offset: Offset(0, -1.2 * t),
              child: Transform.scale(
                scale: 1 + .05 * t,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    AppIcon(destination.icon, size: 20, color: color),
                    const SizedBox(height: 3),
                    Text(
                      destination.label,
                      maxLines: 1,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 10.5,
                        height: 1,
                        letterSpacing: .01,
                        fontWeight: t > .5 ? FontWeight.w600 : FontWeight.w500,
                        color: color,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DockCenter extends StatefulWidget {
  const _DockCenter({
    required this.onPlayer,
    required this.playerKey,
    required this.trackTitle,
    required this.coverUrl,
    required this.playing,
    required this.progress,
  });

  final VoidCallback onPlayer;
  final GlobalKey playerKey;
  final String? trackTitle;
  final String? coverUrl;
  final bool playing;
  final double? progress;

  @override
  State<_DockCenter> createState() {
    AppLog.instance.trace(
      "lib/common/widgets/app_glass_dock.dart::_DockCenter.createState",
    );
    return _DockCenterState();
  }
}

class _DockCenterState extends State<_DockCenter>
    with SingleTickerProviderStateMixin {
  /// One turn every 24 s while playing; stopping keeps the current angle.
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 24),
  );
  bool _reduceMotion = false;

  @override
  void initState() {
    AppLog.instance.trace(
      "lib/common/widgets/app_glass_dock.dart::_DockCenterState.initState",
    );
    super.initState();
    if (widget.playing) _spin.repeat();
  }

  @override
  void didChangeDependencies() {
    AppLog.instance.trace(
      "lib/common/widgets/app_glass_dock.dart::_DockCenterState.didChangeDependencies",
    );
    super.didChangeDependencies();
    final reduce = MediaQuery.disableAnimationsOf(context);
    if (reduce != _reduceMotion) {
      _reduceMotion = reduce;
      if (reduce) {
        _spin.stop();
      } else if (widget.playing) {
        _spin.repeat();
      }
    }
  }

  @override
  void didUpdateWidget(covariant _DockCenter oldWidget) {
    AppLog.instance.trace(
      "lib/common/widgets/app_glass_dock.dart::_DockCenterState.didUpdateWidget",
    );
    super.didUpdateWidget(oldWidget);
    if (widget.playing == oldWidget.playing) return;
    if (widget.playing && !_reduceMotion) {
      _spin.repeat();
    } else {
      _spin.stop();
    }
  }

  @override
  void dispose() {
    AppLog.instance.trace(
      "lib/common/widgets/app_glass_dock.dart::_DockCenterState.dispose",
    );
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/common/widgets/app_glass_dock.dart::_DockCenterState.build",
    );

    final palette = AppPalette.of(context);
    final hasTrack = widget.trackTitle != null;
    final hasCover =
        hasTrack && widget.coverUrl != null && widget.coverUrl!.isNotEmpty;
    final value = (widget.progress ?? 0).clamp(0.0, 1.0);
    final disc = Container(
      width: AppMetric.dockDisc,
      height: AppMetric.dockDisc,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: palette.sunken,
        border: Border.all(
          color: Colors.white.withValues(alpha: .55),
          width: 2,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: .22),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipOval(
        child: hasCover
            ? Image(
                image: LoggedNetworkImage(widget.coverUrl!),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) {
                  AppLog.instance.trace(
                    "lib/common/widgets/app_glass_dock.dart::_DockCenterState.build.closure#1",
                  );
                  return _discPlaceholder(palette, hasTrack);
                },
              )
            : _discPlaceholder(palette, hasTrack),
      ),
    );
    return Semantics(
      button: true,
      label: hasTrack ? '打开播放器，${widget.trackTitle}' : '打开播放器，尚未选择声音',
      child: Material(
        color: Colors.transparent,
        child: InkResponse(
          key: widget.playerKey,
          radius: 30,
          onTap: widget.onPlayer,
          child: SizedBox(
            width: 64,
            height: 58,
            child: Stack(
              alignment: Alignment.center,
              children: [
                if (hasTrack && value > 0)
                  CustomPaint(
                    size: const Size.square(AppMetric.dockRing),
                    painter: _DockRingPainter(
                      value: value,
                      color: palette.accent,
                      track: palette.textPrimary.withValues(alpha: .11),
                    ),
                  ),
                RepaintBoundary(
                  child: hasCover && !_reduceMotion
                      ? RotationTransition(turns: _spin, child: disc)
                      : disc,
                ),
                if (hasTrack)
                  Positioned(
                    right: 1,
                    bottom: 5,
                    child: Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        color: palette.textPrimary,
                        shape: BoxShape.circle,
                        border: Border.all(color: palette.bg, width: 2),
                      ),
                      child: Icon(
                        widget.playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        size: 9,
                        color: palette.onAccent,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _discPlaceholder(AppPalette palette, bool hasTrack) {
    AppLog.instance.trace(
      "lib/common/widgets/app_glass_dock.dart::_DockCenterState._discPlaceholder",
    );
    return ColoredBox(
      color: palette.sunken,
      child: hasTrack
          ? Icon(Icons.graphic_eq_rounded, size: 20, color: palette.textFaint)
          : Center(
              child: SizedBox.square(
                dimension: 4,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: palette.textFaint,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
    );
  }
}

/// 3dp conic progress ring, starting at twelve o'clock.
class _DockRingPainter extends CustomPainter {
  const _DockRingPainter({
    required this.value,
    required this.color,
    required this.track,
  });

  final double value;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    AppLog.instance.trace(
      "lib/common/widgets/app_glass_dock.dart::_DockRingPainter.paint",
    );
    final rect = Offset.zero & size;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      rect.deflate(1.5),
      0,
      math.pi * 2,
      false,
      stroke..color = track,
    );
    canvas.drawArc(
      rect.deflate(1.5),
      -math.pi / 2,
      math.pi * 2 * value,
      false,
      stroke..color = color,
    );
  }

  @override
  bool shouldRepaint(_DockRingPainter old) {
    AppLog.instance.trace(
      "lib/common/widgets/app_glass_dock.dart::_DockRingPainter.shouldRepaint",
    );
    return old.value != value || old.color != color || old.track != track;
  }
}

/// 水滴玻璃表面：几乎不上色，以细亮折射描边、顶部镜面高光与底部折射亮边
/// 勾勒轮廓，让下方内容清晰透射。
class _LiquidGlassPainter extends CustomPainter {
  const _LiquidGlassPainter({
    required this.edge,
    required this.dark,
    required this.radius,
  });

  final Color edge;
  final bool dark;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    AppLog.instance.trace(
      "lib/common/widgets/app_glass_dock.dart::_LiquidGlassPainter.paint",
    );
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius));
    canvas.save();
    canvas.clipRRect(rrect);

    final white = Colors.white;

    // 顶部极细的镜面高光，只压在上沿，不把整块玻璃洗白。
    final topSpec = Rect.fromLTWH(0, 0, size.width, size.height * .30);
    canvas.drawRect(
      topSpec,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            white.withValues(alpha: dark ? .18 : .34),
            white.withValues(alpha: 0),
          ],
        ).createShader(topSpec),
    );

    // 左上角一小团水光。
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-.78, -1.1),
          radius: .95,
          colors: [
            white.withValues(alpha: dark ? .12 : .22),
            white.withValues(alpha: 0),
          ],
          stops: const [0, 1],
        ).createShader(rect),
    );

    // 斜向流动反光带，拖动时提供液态流动感。
    canvas.save();
    canvas.translate(size.width * .52, size.height / 2);
    canvas.rotate(-.42);
    canvas.translate(-size.width / 2, -size.height * 1.3);
    final band = Rect.fromLTWH(0, 0, size.width * .26, size.height * 2.8);
    canvas.drawRect(
      band,
      Paint()
        ..shader = LinearGradient(
          colors: [
            white.withValues(alpha: 0),
            white.withValues(alpha: dark ? .06 : .14),
            white.withValues(alpha: 0),
          ],
          stops: const [0, .5, 1],
        ).createShader(band),
    );
    canvas.restore();

    // 底部折射亮边（背景光从水滴下沿透出）。
    final bottomEdge = Rect.fromLTWH(
      0,
      size.height * .62,
      size.width,
      size.height * .38,
    );
    canvas.drawRect(
      bottomEdge,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            white.withValues(alpha: 0),
            white.withValues(alpha: dark ? .10 : .20),
          ],
        ).createShader(bottomEdge),
    );

    // 内圈高光描边，左上一道亮线、右下一道折射亮边。
    final innerRim = RRect.fromRectAndRadius(
      rect.deflate(1.2),
      Radius.circular(radius - 1.2),
    );
    canvas.drawRRect(
      innerRim,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            white.withValues(alpha: dark ? .22 : .55),
            white.withValues(alpha: 0),
            white.withValues(alpha: dark ? .16 : .38),
          ],
          stops: const [0, .5, 1],
        ).createShader(rect),
    );
    canvas.restore();

    // 外沿：一道很细的暗边保证浅色背景上轮廓清晰，再叠亮边形成玻璃厚度。
    final border = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    canvas.drawRRect(
      rrect.deflate(.5),
      border..color = Colors.black.withValues(alpha: dark ? .28 : .07),
    );
    canvas.drawRRect(
      rrect.deflate(1.1),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            edge.withValues(alpha: dark ? .30 : .72),
            edge.withValues(alpha: dark ? .06 : .16),
            white.withValues(alpha: dark ? .16 : .45),
          ],
          stops: const [0, .5, 1],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_LiquidGlassPainter old) {
    AppLog.instance.trace(
      "lib/common/widgets/app_glass_dock.dart::_LiquidGlassPainter.shouldRepaint",
    );
    return old.edge != edge || old.dark != dark || old.radius != radius;
  }
}

/// 选中指示器：一滴透明的水珠胶囊，不带主题色光晕；
/// 拖动时被横向拉长，边缘折射出高光，松手后弹性回弹。
class _DockLensPainter extends CustomPainter {
  const _DockLensPainter({
    required this.fraction,
    required this.stretch,
    required this.height,
    required this.accent,
    required this.dark,
    required this.dragging,
  });

  final double fraction;
  final double stretch;
  final double height;
  final Color accent;
  final bool dark;
  final bool dragging;

  @override
  void paint(Canvas canvas, Size size) {
    AppLog.instance.trace(
      "lib/common/widgets/app_glass_dock.dart::_DockLensPainter.paint",
    );
    final width = size.width;
    final slotWidth = math.max(
      0.0,
      (width - _dockSidePadding * 2 - _dockCenterWidth) / 2,
    );
    final leftCenter = _dockSidePadding + slotWidth / 2;
    final rightCenter = width - _dockSidePadding - slotWidth / 2;
    final centerX = ui.lerpDouble(
      leftCenter,
      rightCenter,
      fraction.clamp(0.0, 1.0),
    )!;

    final s = stretch.clamp(0.0, 0.3);
    final lensWidth = AppMetric.dockPillWidth + 2 + s * 30;
    final lensHeight = AppMetric.dockPillHeight - 2 - s * 7;
    final lensRect = Rect.fromCenter(
      center: Offset(centerX, height / 2),
      width: lensWidth,
      height: lensHeight,
    );
    final lensRRect = RRect.fromRectAndRadius(
      lensRect,
      Radius.circular(lensHeight / 2),
    );

    // 水滴本体：极淡的白色亮面，只轻微提亮，不遮挡透出的背景。
    canvas.drawRRect(
      lensRRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: dark ? .14 : .34),
            Colors.white.withValues(alpha: dark ? .05 : .12),
          ],
        ).createShader(lensRect),
    );

    // 顶部内凹镜面高光，随拉伸一起拉长。
    final specRect = Rect.fromCenter(
      center: Offset(centerX, height / 2 - lensHeight * .28),
      width: lensWidth * (.58 + s * .22),
      height: lensHeight * .18,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(specRect, Radius.circular(specRect.height / 2)),
      Paint()
        ..color = Colors.white.withValues(alpha: dark ? .22 : .55)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
    );

    // 细亮折射描边：左上一道白光，右下带一点主题色折射暗示。
    canvas.drawRRect(
      lensRRect.deflate(.8),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: dark ? .35 : .85),
            accent.withValues(alpha: dark ? .20 : .22),
            Colors.white.withValues(alpha: dark ? .18 : .55),
          ],
          stops: const [0, .55, 1],
        ).createShader(lensRect),
    );

    if (dragging) {
      canvas.drawRRect(
        lensRRect.inflate(2),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = Colors.white.withValues(alpha: dark ? .18 : .55),
      );
    }
  }

  @override
  bool shouldRepaint(_DockLensPainter old) {
    AppLog.instance.trace(
      "lib/common/widgets/app_glass_dock.dart::_DockLensPainter.shouldRepaint",
    );
    return old.fraction != fraction ||
        old.stretch != stretch ||
        old.height != height ||
        old.accent != accent ||
        old.dark != dark ||
        old.dragging != dragging;
  }
}
