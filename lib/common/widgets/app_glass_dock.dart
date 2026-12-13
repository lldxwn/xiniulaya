import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../services/app_log.dart';
import '../theme.dart';
import 'logged_network_image.dart';

/// One of the two side entries in the floating dock.
class AppDockDestination {
  const AppDockDestination({
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final bool selected;
  final VoidCallback onTap;
}

/// The single floating glass layer of the app.
///
/// Five stacked layers, in paint order:
/// 1. backdrop blur (σ22) + saturation 1.32;
/// 2. vertical white gradient 62 % → 40 % (72 % → 48 % while scrolling);
/// 3. 4 % page tint so the glass always has a colour to refract;
/// 4. 1px top-lit gradient stroke;
/// 5. floating shadow + a 62 × 52 capsule behind the selected icon *and* label.
///
/// The centre is a 52dp vinyl disc inside a 58dp progress ring. Tapping opens
/// the player; it never toggles playback, and long-press does nothing.
class AppGlassDock extends StatelessWidget {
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
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/common/widgets/app_glass_dock.dart::AppGlassDock.build",
    );

    final palette = AppPalette.of(context);
    final reduceEffects =
        MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.sizeOf(context).width < 360;
    final tintColor = (tint ?? palette.accent).withValues(alpha: .04);
    final top = scrolling
        ? Color.alphaBlend(const Color(0x1AFFFFFF), palette.glassTop)
        : palette.glassTop;
    final bottom = scrolling
        ? Color.alphaBlend(const Color(0x14FFFFFF), palette.glassBottom)
        : palette.glassBottom;

    final glass = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppMetric.radiusDock),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Degraded mode is a flat 92 % surface — no gradient, no blur.
          if (!reduceEffects) ...[
            DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppMetric.radiusDock),
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [top, bottom],
                ),
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppMetric.radiusDock),
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [tintColor, tintColor.withValues(alpha: 0)],
                ),
              ),
            ),
          ],
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                Expanded(child: _DockItem(destination: leading)),
                _DockCenter(
                  onPlayer: onPlayer,
                  playerKey: playerKey,
                  trackTitle: trackTitle,
                  coverUrl: coverUrl,
                  playing: playing,
                  progress: progress,
                ),
                Expanded(child: _DockItem(destination: trailing)),
              ],
            ),
          ),
        ],
      ),
    );

    // A 112dp wash above the dock gives the glass something to refract even
    // when the list ends right above it. It is painted over the content, so it
    // must never take hits.
    final fade = IgnorePointer(
      child: Container(
        // Short landscape windows keep the dock, but not a 112dp wash.
        height: MediaQuery.sizeOf(context).height < 480 ? 40 : 112,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              tintColor.withValues(alpha: 0),
              tintColor.withValues(alpha: .10),
            ],
          ),
        ),
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        fade,
        SafeArea(
          top: false,
          minimum: const EdgeInsets.only(bottom: 22),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: AppMetric.dockMaxWidth,
                  minWidth: 288,
                ),
                child: SizedBox(
                  height: AppMetric.dockHeight,
                  child: CustomPaint(
                    painter: _GlassEdgePainter(
                      edge: palette.glassEdge,
                      radius: AppMetric.radiusDock,
                    ),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(
                          AppMetric.radiusDock,
                        ),
                        color: reduceEffects
                            ? palette.raised.withValues(alpha: .92)
                            : null,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha:
                                  Theme.of(context).brightness ==
                                      Brightness.dark
                                  ? .60
                                  : .20,
                            ),
                            blurRadius: 30,
                            offset: const Offset(0, 12),
                          ),
                        ],
                      ),
                      child: reduceEffects
                          ? glass
                          : ClipRRect(
                              borderRadius: BorderRadius.circular(
                                AppMetric.radiusDock,
                              ),
                              child: BackdropFilter(
                                filter: ui.ImageFilter.blur(
                                  sigmaX: 22,
                                  sigmaY: 22,
                                ),
                                child: glass,
                              ),
                            ),
                    ),
                  ),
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
  const _DockItem({required this.destination});

  final AppDockDestination destination;

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/common/widgets/app_glass_dock.dart::_DockItem.build",
    );

    final palette = AppPalette.of(context);
    final selected = destination.selected;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);
    return Semantics(
      button: true,
      selected: selected,
      label: destination.label,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppMetric.radiusDockPill),
        onTap: destination.onTap,
        child: Center(
          child: SizedBox(
            width: AppMetric.dockPillWidth,
            height: AppMetric.dockPillHeight,
            child: Stack(
              alignment: Alignment.center,
              children: [
                AnimatedOpacity(
                  opacity: selected ? 1 : 0,
                  duration: duration,
                  curve: Curves.easeOutCubic,
                  child: AnimatedScale(
                    scale: selected ? 1 : .94,
                    duration: duration,
                    curve: Curves.easeOutCubic,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: palette.accentSoft,
                        borderRadius: BorderRadius.circular(
                          AppMetric.radiusDockPill,
                        ),
                        border: Border.all(
                          color: palette.accent.withValues(alpha: .16),
                        ),
                      ),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      selected ? destination.selectedIcon : destination.icon,
                      size: 20,
                      color: selected ? palette.accent : palette.textFaint,
                    ),
                    const SizedBox(height: 3),
                    Text(
                      destination.label,
                      maxLines: 1,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 10.5,
                        height: 1,
                        letterSpacing: .01,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                        color: selected ? palette.accent : palette.textFaint,
                      ),
                    ),
                  ],
                ),
              ],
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
                        color: palette.accent,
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

/// 1px gradient stroke: bright at the top, almost gone at the bottom.
class _GlassEdgePainter extends CustomPainter {
  const _GlassEdgePainter({required this.edge, required this.radius});

  final Color edge;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    AppLog.instance.trace(
      "lib/common/widgets/app_glass_dock.dart::_GlassEdgePainter.paint",
    );
    final rect = Offset.zero & size;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [edge, edge.withValues(alpha: .06)],
      ).createShader(rect);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect.deflate(.5), Radius.circular(radius)),
      paint,
    );
  }

  @override
  bool shouldRepaint(_GlassEdgePainter old) {
    AppLog.instance.trace(
      "lib/common/widgets/app_glass_dock.dart::_GlassEdgePainter.shouldRepaint",
    );
    return old.edge != edge || old.radius != radius;
  }
}
