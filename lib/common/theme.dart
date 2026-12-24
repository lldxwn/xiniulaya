// Adapted from PiliPlus lib/utils/theme_utils.dart::getThemeData and
// lib/common/style.dart, commit d9e9626f1a3f89cd9ca85e18f61aaba02634e12a.
// Original source: https://github.com/bggRGjQaUbCoE/PiliPlus (GNU GPL v3).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PredictiveBackEvent;

import '../services/app_log.dart';
import '../storage/app_storage.dart';

class AppAppearance extends ChangeNotifier {
  /// 朱砂 — the single brand accent. Deliberately deeper than 0xFFC4553B so it
  /// reads as ink on white instead of a warning red.
  static const defaultSeedColor = 0xFFC0453A;

  AppAppearance(this.storage) {
    AppLog.instance.trace("lib/common/theme.dart::AppAppearance.new");

    _load();
  }

  final AppStorage storage;
  ThemeMode _themeMode = ThemeMode.system;
  Color _seedColor = const Color(defaultSeedColor);
  double _textScale = 1;
  bool _oledBlack = false;
  final _pending = <String, Object>{};
  String? error;

  void reload() {
    AppLog.instance.trace("lib/common/theme.dart::AppAppearance.reload");

    _load();
    notifyListeners();
  }

  void _load() {
    AppLog.instance.trace("lib/common/theme.dart::AppAppearance._load");

    final settings = storage.state['settings'] as Map;
    final value = settings['appearance'] as Map? ?? const {};
    final mode = value['themeMode'] ?? 'system';
    _themeMode = ThemeMode.values.firstWhere((item) {
      AppLog.instance.trace(
        "lib/common/theme.dart::AppAppearance._load.closure#1",
      );
      return item.name == mode;
    });
    final color = value['seedColor'] ?? defaultSeedColor;
    final scale = value['textScale'] ?? 1;
    final oledBlack = value['oledBlack'] ?? false;
    if (color is! int ||
        color < 0 ||
        color > 0xFFFFFFFF ||
        scale is! num ||
        !scale.isFinite ||
        scale < 0.8 ||
        scale > 1.5 ||
        oledBlack is! bool) {
      throw const FormatException('外观设置无效，请恢复有效备份');
    }
    // Both old defaults (0xFFCF4A3A, 0xFFC4553B) are treated as "never
    // customised" so existing installs land on the current 朱砂 instead of
    // keeping a colour that no longer exists in the palette.
    _seedColor = color == 0xFFCF4A3A || color == 0xFFC4553B
        ? const Color(defaultSeedColor)
        : Color(color);
    _textScale = scale.toDouble();
    _oledBlack = oledBlack;
  }

  Future<void> _save(Map<String, dynamic> changes) {
    AppLog.instance.trace("lib/common/theme.dart::AppAppearance._save");
    return AppLog.instance.runWithErrorScope(() async {
      AppLog.instance.trace(
        "lib/common/theme.dart::AppAppearance._save.closure#1",
      );

      final request = Object();
      for (final key in changes.keys) {
        _pending[key] = request;
      }
      try {
        await storage.transaction((state) {
          AppLog.instance.trace(
            "lib/common/theme.dart::AppAppearance._save.closure#1.closure#1",
          );

          final settings = state['settings'] as Map;
          final appearance = Map<String, dynamic>.from(
            settings['appearance'] as Map? ?? const {},
          );
          settings['appearance'] = appearance..addAll(changes);
        });
        _load();
        error = null;
      } catch (failure, stack) {
        if (!AppLog.instance.errorWasRecorded(failure)) {
          AppLog.instance.write(
            AppLogLevel.error,
            'appearance',
            'Saving appearance settings failed',
            error: failure,
            stackTrace: stack,
          );
        }
        AppLog.instance.requestUploadPrompt();
        error = '设置保存失败，原设置已保留';
      } finally {
        for (final key in changes.keys) {
          if (identical(_pending[key], request)) _pending.remove(key);
        }
      }
      notifyListeners();
    });
  }

  ThemeMode get themeMode {
    AppLog.instance.trace("lib/common/theme.dart::AppAppearance.themeMode.get");
    return _themeMode;
  }

  Color get seedColor {
    AppLog.instance.trace("lib/common/theme.dart::AppAppearance.seedColor.get");
    return _seedColor;
  }

  double get textScale {
    AppLog.instance.trace("lib/common/theme.dart::AppAppearance.textScale.get");
    return _textScale;
  }

  bool get oledBlack {
    AppLog.instance.trace("lib/common/theme.dart::AppAppearance.oledBlack.get");
    return _oledBlack;
  }

  set themeMode(ThemeMode value) {
    AppLog.instance.trace("lib/common/theme.dart::AppAppearance.themeMode.set");

    if (!_pending.containsKey('themeMode') && _themeMode == value) return;
    unawaited(_save({'themeMode': value.name}));
  }

  set seedColor(Color value) {
    AppLog.instance.trace("lib/common/theme.dart::AppAppearance.seedColor.set");

    if (!_pending.containsKey('seedColor') && _seedColor == value) return;
    unawaited(_save({'seedColor': value.toARGB32()}));
  }

  set textScale(double value) {
    AppLog.instance.trace("lib/common/theme.dart::AppAppearance.textScale.set");

    if (!value.isFinite || value < 0.8 || value > 1.5) {
      throw RangeError.value(
        value,
        'textScale',
        'Expected a finite value from 0.8 to 1.5',
      );
    }
    if (!_pending.containsKey('textScale') && _textScale == value) return;
    unawaited(_save({'textScale': value}));
  }

  set oledBlack(bool value) {
    AppLog.instance.trace("lib/common/theme.dart::AppAppearance.oledBlack.set");

    if (!_pending.containsKey('oledBlack') && _oledBlack == value) return;
    unawaited(_save({'oledBlack': value}));
  }
}

class AppTextScaler extends TextScaler {
  const AppTextScaler(this.systemScaler, this.appScale);

  final TextScaler systemScaler;
  final double appScale;

  @override
  double scale(double fontSize) {
    AppLog.instance.trace("lib/common/theme.dart::AppTextScaler.scale");
    return systemScaler.scale(fontSize) * appScale;
  }

  @override
  double get textScaleFactor {
    AppLog.instance.trace(
      "lib/common/theme.dart::AppTextScaler.textScaleFactor.get",
    );
    return scale(14) / 14;
  }
}

/// Semantic surface and text colors for the restrained, content-first layout.
///
/// [ColorScheme] only carries Material roles; the redesign also needs a few
/// neutral surfaces (raised/sunken) and hairline separators that stay identical
/// across seeds, so they live in this extension.
@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    required this.bg,
    required this.surface,
    required this.raised,
    required this.sunken,
    required this.textPrimary,
    required this.textSecondary,
    required this.textFaint,
    required this.hairline,
    required this.hairlineStrong,
    required this.accent,
    required this.accentSoft,
    required this.onAccent,
    required this.glassTop,
    required this.glassBottom,
    required this.glassEdge,
    required this.scrim,
  });

  /// Neutral light palette used when a [Theme] carries no [AppPalette].
  static const lightFallback = AppPalette(
    bg: Color(0xFFFFFFFF),
    surface: Color(0xFFFFFFFF),
    raised: Color(0xFFFFFFFF),
    sunken: Color(0xFFF4F5F7),
    textPrimary: Color(0xFF14161A),
    textSecondary: Color(0xFF5B6270),
    textFaint: Color(0xFF969CA6),
    hairline: Color(0xFFEDEEF1),
    hairlineStrong: Color(0xFFDCDFE4),
    accent: Color(0xFFC0453A),
    accentSoft: Color(0xFFFBF0EE),
    onAccent: Color(0xFFFFFFFF),
    glassTop: Color(0x8FFFFFFF), // v7 .dock 56%
    glassBottom: Color(0x4DFFFFFF), // v7 .dock 30%
    glassEdge: Color(0xF2FFFFFF), // v7 inset 0 1px 0 rgba(255,255,255,.95)
    scrim: Color(0x4714161A), // v7: rgba(20,22,26,.28) 墨色遮罩，不用纯黑
  );

  /// Page background.
  final Color bg;

  /// Lowest content plane (rows, sheets, cards).
  final Color surface;

  /// Plane lifted above [surface] (dock, menus, selected rows' host).
  final Color raised;

  /// Recessed plane (inline fields, rails).
  final Color sunken;

  /// Primary reading color.
  final Color textPrimary;

  /// Supporting copy.
  final Color textSecondary;

  /// Metadata and hints.
  final Color textFaint;

  /// 1dp separator.
  final Color hairline;

  /// Stronger separator or focus outline.
  final Color hairlineStrong;

  /// Seed-derived accent; identical to `ColorScheme.primary`.
  final Color accent;

  /// Accent wash for chips and seals.
  final Color accentSoft;

  /// Foreground painted on [accent].
  final Color onAccent;

  /// Top stop of the dock glass gradient (white at 62 % in light mode).
  final Color glassTop;

  /// Bottom stop of the dock glass gradient (white at 40 % in light mode).
  final Color glassBottom;

  /// 1px top highlight of the dock glass.
  final Color glassEdge;

  /// Modal scrim (44 % black).
  final Color scrim;

  /// Resolves the palette of [context], falling back to [lightFallback].
  static AppPalette of(BuildContext context) {
    AppLog.instance.trace("lib/common/theme.dart::AppPalette.of");
    return Theme.of(context).extension<AppPalette>() ?? lightFallback;
  }

  @override
  AppPalette copyWith({
    Color? bg,
    Color? surface,
    Color? raised,
    Color? sunken,
    Color? textPrimary,
    Color? textSecondary,
    Color? textFaint,
    Color? hairline,
    Color? hairlineStrong,
    Color? accent,
    Color? accentSoft,
    Color? onAccent,
    Color? glassTop,
    Color? glassBottom,
    Color? glassEdge,
    Color? scrim,
  }) {
    AppLog.instance.trace("lib/common/theme.dart::AppPalette.copyWith");
    return AppPalette(
      bg: bg ?? this.bg,
      surface: surface ?? this.surface,
      raised: raised ?? this.raised,
      sunken: sunken ?? this.sunken,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textFaint: textFaint ?? this.textFaint,
      hairline: hairline ?? this.hairline,
      hairlineStrong: hairlineStrong ?? this.hairlineStrong,
      accent: accent ?? this.accent,
      accentSoft: accentSoft ?? this.accentSoft,
      onAccent: onAccent ?? this.onAccent,
      glassTop: glassTop ?? this.glassTop,
      glassBottom: glassBottom ?? this.glassBottom,
      glassEdge: glassEdge ?? this.glassEdge,
      scrim: scrim ?? this.scrim,
    );
  }

  @override
  AppPalette lerp(ThemeExtension<AppPalette>? other, double t) {
    AppLog.instance.trace("lib/common/theme.dart::AppPalette.lerp");
    if (other is! AppPalette) return this;
    return AppPalette(
      bg: Color.lerp(bg, other.bg, t) ?? bg,
      surface: Color.lerp(surface, other.surface, t) ?? surface,
      raised: Color.lerp(raised, other.raised, t) ?? raised,
      sunken: Color.lerp(sunken, other.sunken, t) ?? sunken,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t) ?? textPrimary,
      textSecondary:
          Color.lerp(textSecondary, other.textSecondary, t) ?? textSecondary,
      textFaint: Color.lerp(textFaint, other.textFaint, t) ?? textFaint,
      hairline: Color.lerp(hairline, other.hairline, t) ?? hairline,
      hairlineStrong:
          Color.lerp(hairlineStrong, other.hairlineStrong, t) ?? hairlineStrong,
      accent: Color.lerp(accent, other.accent, t) ?? accent,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t) ?? accentSoft,
      onAccent: Color.lerp(onAccent, other.onAccent, t) ?? onAccent,
      glassTop: Color.lerp(glassTop, other.glassTop, t) ?? glassTop,
      glassBottom: Color.lerp(glassBottom, other.glassBottom, t) ?? glassBottom,
      glassEdge: Color.lerp(glassEdge, other.glassEdge, t) ?? glassEdge,
      scrim: Color.lerp(scrim, other.scrim, t) ?? scrim,
    );
  }
}

/// Fixed layout metrics so every page shares the same rhythm.
abstract final class AppMetric {
  /// Left and right page inset.
  static const double pageHorizontal = 16;

  /// Vertical gap between two sections.
  static const double sectionGap = 20;

  /// Gap between a section title and its content.
  static const double titleToContent = 8;

  /// Single-line row.
  static const double rowHeight = 56;

  /// Two-line row without a cover.
  static const double rowHeightText = 64;

  /// Row with a 48dp cover.
  static const double rowHeightCover = 72;

  /// Minimum touch target (v7 R4: ≥ 44dp; icon buttons are 38 visual / 44 hit).
  static const double touchTarget = 44;

  /// Icon button visual box (v7 `.iconbtn` 38×38, radius 11).
  static const double iconButton = 38;

  /// Underlined tab row.
  static const double tabRowHeight = 40;

  /// Filter chip.
  static const double chipHeight = 32;

  /// Text field / search bar.
  static const double fieldHeight = 40;

  /// Button height.
  static const double buttonHeight = 40;

  /// Page top bar (v7 `.nav` 52dp).
  static const double topBarHeight = 52;

  /// Row cover edge.
  static const double coverSize = 48;

  /// List rows are square; cards are not.
  static const double radiusRow = 8;

  /// Cover corner.
  static const double radiusCover = 8;

  /// Large artwork corner.
  static const double radiusHero = 16;

  /// Chip and search field corner.
  static const double radiusChip = 8;

  /// Search field corner.
  static const double radiusField = 10;

  /// Button corner (v7 按钮 11).
  static const double radiusButton = 11;

  /// Card corner (v7 卡 13).
  static const double radiusCard = 13;

  /// Dialog corner (v7 弹层 22).
  static const double radiusDialog = 22;

  /// Bottom sheet corner (v7 弹层 22).
  static const double radiusSheet = 22;

  /// Floating dock corner (v7 `.dock` 24).
  static const double radiusDock = 24;

  /// Dock glass height (v7 `.dock` 64).
  static const double dockHeight = 64;

  /// Maximum dock width; v7 `.dock` spans 390−14×2 = 362.
  static const double dockMaxWidth = 362;

  /// Selected dock capsule (v7 `.di` 60 × 50, corner 18).
  static const double dockPillWidth = 60;
  static const double dockPillHeight = 50;
  static const double radiusDockPill = 18;

  /// Centre vinyl (v7 `.dplay` 56dp disc).
  static const double dockDisc = 56;
  static const double dockRing = 56;

  /// Lists leave this much room below their last row so content can scroll
  /// under the floating dock instead of stopping above it.
  static const double dockClearance = 96;
}

/// Type scale for the redesign. Every style takes its colors from [AppPalette].
abstract final class AppType {
  /// Page title in the top bar (v7 `.ttl b` 16/600).
  static TextStyle pageTitle(AppPalette palette) {
    AppLog.instance.trace("lib/common/theme.dart::AppType.pageTitle");
    return TextStyle(
      fontSize: 16,
      fontWeight: FontWeight.w600,
      height: 1.3,
      letterSpacing: .01,
      color: palette.textPrimary,
    );
  }

  /// Section heading, for example "热播榜".
  static TextStyle sectionTitle(AppPalette palette) {
    AppLog.instance.trace("lib/common/theme.dart::AppType.sectionTitle");
    return TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w600,
      height: 1.3,
      color: palette.textPrimary,
    );
  }

  /// The "更多" affordance next to a section heading.
  static TextStyle sectionMore(AppPalette palette) {
    AppLog.instance.trace("lib/common/theme.dart::AppType.sectionMore");
    return TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w400,
      height: 1.3,
      color: palette.textFaint,
    );
  }

  /// List row title, at most two lines (v7 列表主行 12.5/500).
  static TextStyle listTitle(AppPalette palette) {
    AppLog.instance.trace("lib/common/theme.dart::AppType.listTitle");
    return TextStyle(
      fontSize: 12.5,
      fontWeight: FontWeight.w500,
      height: 1.35,
      color: palette.textPrimary,
    );
  }

  /// List row subtitle (v7 辅助 10.5).
  static TextStyle listSubtitle(AppPalette palette) {
    AppLog.instance.trace("lib/common/theme.dart::AppType.listSubtitle");
    return TextStyle(
      fontSize: 10.5,
      fontWeight: FontWeight.w400,
      height: 1.4,
      color: palette.textSecondary,
    );
  }

  /// Tabular metadata such as durations and ranks (v7 数字 9.5 mono).
  static TextStyle caption(AppPalette palette) {
    AppLog.instance.trace("lib/common/theme.dart::AppType.caption");
    return TextStyle(
      fontSize: 9.5,
      fontWeight: FontWeight.w400,
      height: 1.3,
      color: palette.textFaint,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
  }

  /// Underlined tab label.
  static TextStyle tabLabel(AppPalette palette, {required bool selected}) {
    AppLog.instance.trace("lib/common/theme.dart::AppType.tabLabel");
    return TextStyle(
      fontSize: 14,
      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
      height: 1.3,
      color: selected ? palette.accent : palette.textSecondary,
    );
  }

  /// Compact chip label.
  static TextStyle chipLabel(AppPalette palette, {required bool selected}) {
    AppLog.instance.trace("lib/common/theme.dart::AppType.chipLabel");
    return TextStyle(
      fontSize: 13,
      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
      height: 1.2,
      color: selected ? palette.accent : palette.textSecondary,
    );
  }

  /// Bottom dock label.
  static TextStyle dockLabel(AppPalette palette, {required bool selected}) {
    AppLog.instance.trace("lib/common/theme.dart::AppType.dockLabel");
    return TextStyle(
      fontSize: 11,
      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
      height: 1.2,
      color: selected ? palette.accent : palette.textFaint,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
  }

  /// Now-playing title.
  static TextStyle trackTitle(AppPalette palette) {
    AppLog.instance.trace("lib/common/theme.dart::AppType.trackTitle");
    return TextStyle(
      fontSize: 17,
      fontWeight: FontWeight.w600,
      height: 1.3,
      color: palette.textPrimary,
    );
  }

  /// Player episode headline (22/600) — one step above [pageTitle].
  static TextStyle display(AppPalette palette) {
    AppLog.instance.trace("lib/common/theme.dart::AppType.display");
    return TextStyle(
      fontSize: 22,
      fontWeight: FontWeight.w600,
      height: 1.28,
      letterSpacing: -.2,
      color: palette.textPrimary,
    );
  }

  /// Now-playing artist line.
  static TextStyle trackArtist(AppPalette palette) {
    AppLog.instance.trace("lib/common/theme.dart::AppType.trackArtist");
    return TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w400,
      height: 1.35,
      color: palette.textSecondary,
    );
  }

  /// Empty state headline.
  static TextStyle emptyTitle(AppPalette palette) {
    AppLog.instance.trace("lib/common/theme.dart::AppType.emptyTitle");
    return TextStyle(
      fontSize: 15,
      fontWeight: FontWeight.w600,
      height: 1.35,
      color: palette.textPrimary,
    );
  }

  /// Empty state body copy.
  static TextStyle emptyBody(AppPalette palette) {
    AppLog.instance.trace("lib/common/theme.dart::AppType.emptyBody");
    return TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w400,
      height: 1.5,
      color: palette.textSecondary,
    );
  }

  /// A hint line under an empty state.
  static TextStyle hint(AppPalette palette) {
    AppLog.instance.trace("lib/common/theme.dart::AppType.hint");
    return TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w400,
      height: 1.5,
      color: palette.textFaint,
    );
  }
}

/// Resolves the neutral surfaces for [brightness] and derives the accent wash
/// from the seed accent so that changing the theme color in settings still works.
///
/// The neutrals are fixed "paper and ink" values (#F6F4EF / #171614) and never
/// follow the seed: switching the accent must not tint the background, the text
/// or the hairlines, or contrast drifts away from the measured baseline.
AppPalette _buildPalette({
  required Brightness brightness,
  required Color accentSeed,
  bool oledBlack = false,
}) {
  AppLog.instance.trace("lib/common/theme.dart::_buildPalette");

  final dark = brightness == Brightness.dark;
  final oled = dark && oledBlack;
  // Pure white canvas. Layers are separated by hairlines and by the neutral
  // #F4F5F7 well, never by a tinted background: an accent-tinted page is what
  // made the previous warm beige version feel dirty on real screens.
  final bg = oled
      ? const Color(0xFF000000)
      : dark
      ? const Color(0xFF0E0F0E)
      : const Color(0xFFFFFFFF);
  final surface = oled
      ? const Color(0xFF000000)
      : dark
      ? const Color(0xFF17181A)
      : const Color(0xFFFFFFFF);
  final accent = dark ? _liftForDark(accentSeed) : accentSeed;
  return AppPalette(
    bg: bg,
    surface: surface,
    raised: oled
        ? const Color(0xFF101114)
        : dark
        ? const Color(0xFF1F2125)
        : const Color(0xFFFFFFFF),
    sunken: oled
        ? const Color(0xFF0B0C0E)
        : dark
        ? const Color(0xFF121316)
        : const Color(0xFFF4F5F7),
    textPrimary: dark ? const Color(0xFFD8D7D2) : const Color(0xFF14161A),
    textSecondary: dark ? const Color(0xFF9299A4) : const Color(0xFF5B6270),
    textFaint: dark ? const Color(0xFF68655F) : const Color(0xFF969CA6),
    hairline: dark ? const Color(0xFF26272B) : const Color(0xFFEDEEF1),
    hairlineStrong: dark ? const Color(0xFF383C44) : const Color(0xFFDCDFE4),
    accent: accent,
    // Opaque wash keeps text contrast predictable on every neutral surface.
    accentSoft: Color.alphaBlend(
      accent.withValues(alpha: dark ? .18 : .09),
      dark ? bg : Colors.white,
    ),
    onAccent: dark ? const Color(0xFF1A0F0C) : const Color(0xFFFFFFFF),
    glassTop: dark ? const Color(0x2EFFFFFF) : const Color(0x8FFFFFFF),
    glassBottom: dark ? const Color(0x14FFFFFF) : const Color(0x4DFFFFFF),
    glassEdge: dark ? const Color(0x38FFFFFF) : const Color(0xF2FFFFFF),
    scrim: dark ? const Color(0x6614161A) : const Color(0x4714161A),
  );
}

/// Lifts a light-mode accent to a readable tint on the dark charcoal surface.
Color _liftForDark(Color seed) {
  AppLog.instance.trace("lib/common/theme.dart::_liftForDark");
  final hsl = HSLColor.fromColor(seed);
  return hsl
      .withLightness((hsl.lightness + .12).clamp(0, .78))
      .withSaturation((hsl.saturation + .10).clamp(0, 1))
      .toColor();
}

/// Maps [AppPalette] onto the Material roles the rest of the app reads.
///
/// `primary` is intentionally kept from [ColorScheme.fromSeed] so the accent
/// color chosen in settings still drives the whole UI.
ColorScheme _buildScheme({
  required ColorScheme seeded,
  required AppPalette palette,
}) {
  AppLog.instance.trace("lib/common/theme.dart::_buildScheme");
  return seeded.copyWith(
    primary: palette.accent,
    onPrimary: palette.onAccent,
    primaryContainer: palette.accentSoft,
    onPrimaryContainer: palette.accent,
    surface: palette.bg,
    surfaceDim: palette.bg,
    surfaceBright: palette.surface,
    surfaceContainerLowest: palette.surface,
    surfaceContainerLow: palette.sunken,
    surfaceContainer: palette.sunken,
    surfaceContainerHigh: palette.raised,
    surfaceContainerHighest: palette.raised,
    onSurface: palette.textPrimary,
    onSurfaceVariant: palette.textSecondary,
    outline: palette.hairlineStrong,
    outlineVariant: palette.hairline,
    secondaryContainer: palette.raised,
    onSecondaryContainer: palette.textPrimary,
    inversePrimary: palette.accent,
    surfaceTint: Colors.transparent,
  );
}

ThemeData getThemeData({
  required Color seedColor,
  required Brightness brightness,
  bool oledBlack = false,
}) {
  AppLog.instance.trace("lib/common/theme.dart::getThemeData");

  const fontFamily = 'HarmonyOS Sans SC';
  final dark = brightness == Brightness.dark;
  final seeded = ColorScheme.fromSeed(
    seedColor: seedColor,
    brightness: brightness,
  );
  final palette = _buildPalette(
    brightness: brightness,
    accentSeed: seedColor,
    oledBlack: oledBlack,
  );
  final colorScheme = _buildScheme(seeded: seeded, palette: palette);
  final buttonStyle = ButtonStyle(
    minimumSize: const WidgetStatePropertyAll(Size(48, 40)),
    padding: const WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: 16, vertical: 10),
    ),
    shape: WidgetStatePropertyAll(
      RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppMetric.radiusButton),
      ),
    ),
    shadowColor: const WidgetStatePropertyAll(Colors.transparent),
    animationDuration: const Duration(milliseconds: 160),
  );
  final softShadow = colorScheme.shadow.withValues(alpha: dark ? .24 : .09);
  return ThemeData(
    useMaterial3: true,
    colorScheme: colorScheme,
    fontFamily: fontFamily,
    extensions: <ThemeExtension<dynamic>>[palette],
    scaffoldBackgroundColor: palette.bg,
    canvasColor: palette.bg,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    splashFactory: NoSplash.splashFactory,
    hoverColor: colorScheme.onSurface.withValues(alpha: .04),
    focusColor: colorScheme.primary.withValues(alpha: .1),
    highlightColor: colorScheme.onSurface.withValues(alpha: .06),
    textTheme: const TextTheme(
      bodyLarge: TextStyle(fontSize: 15),
      bodyMedium: TextStyle(fontSize: 14),
      bodySmall: TextStyle(fontSize: 12),
      titleLarge: TextStyle(fontSize: 18, fontWeight: FontWeight.w500),
      titleMedium: TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
      titleSmall: TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
      headlineLarge: TextStyle(fontSize: 26),
      headlineMedium: TextStyle(fontSize: 24),
      headlineSmall: TextStyle(fontSize: 20),
      labelLarge: TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
      labelMedium: TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
      labelSmall: TextStyle(fontSize: 11, fontWeight: FontWeight.w500),
    ),
    pageTransitionsTheme: PageTransitionsTheme(
      builders: {
        ...const PageTransitionsTheme().builders,
        TargetPlatform.android: const _FadePageTransitionsBuilder(),
        TargetPlatform.windows: const _FadePageTransitionsBuilder(),
        TargetPlatform.linux: const _FadePageTransitionsBuilder(),
      },
    ),
    appBarTheme: AppBarTheme(
      elevation: 0,
      titleSpacing: AppMetric.pageHorizontal,
      centerTitle: false,
      scrolledUnderElevation: 0,
      backgroundColor: palette.bg,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: AppType.pageTitle(palette),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: palette.raised,
      surfaceTintColor: Colors.transparent,
      indicatorColor: palette.sunken,
      indicatorShape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppMetric.radiusChip),
      ),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        AppLog.instance.trace("lib/common/theme.dart::getThemeData.closure#1");

        return IconThemeData(
          size: 22,
          color: states.contains(WidgetState.selected)
              ? palette.accent
              : palette.textSecondary,
        );
      }),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: palette.sunken,
      indicatorColor: palette.sunken,
      indicatorShape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppMetric.radiusChip),
      ),
    ),
    tabBarTheme: TabBarThemeData(
      dividerHeight: 0,
      dividerColor: Colors.transparent,
      indicatorSize: TabBarIndicatorSize.label,
      indicatorAnimation: TabIndicatorAnimation.linear,
      indicator: UnderlineTabIndicator(
        borderSide: BorderSide(color: palette.accent, width: 2),
        borderRadius: BorderRadius.circular(2),
      ),
      labelColor: palette.accent,
      unselectedLabelColor: palette.textSecondary,
      labelStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      unselectedLabelStyle: const TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w500,
      ),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbVisibility: const WidgetStatePropertyAll(false),
      trackVisibility: const WidgetStatePropertyAll(false),
      thickness: WidgetStateProperty.resolveWith((states) {
        AppLog.instance.trace("lib/common/theme.dart::getThemeData.closure#2");

        return states.contains(WidgetState.hovered) ||
                states.contains(WidgetState.dragged)
            ? 4.0
            : 2.5;
      }),
      thumbColor: WidgetStateProperty.resolveWith((states) {
        AppLog.instance.trace("lib/common/theme.dart::getThemeData.closure#3");

        final opacity = states.contains(WidgetState.dragged)
            ? .48
            : states.contains(WidgetState.hovered)
            ? .32
            : .18;
        return colorScheme.onSurfaceVariant.withValues(alpha: opacity);
      }),
      radius: const Radius.circular(6),
      crossAxisMargin: 3,
      mainAxisMargin: 4,
      minThumbLength: 28,
      interactive: true,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
      actionTextColor: palette.accent,
      closeIconColor: Colors.white70,
      backgroundColor: const Color(0xFF232522),
      contentTextStyle: const TextStyle(
        fontFamily: fontFamily,
        fontSize: 13,
        height: 1.35,
        color: Color(0xFFF4F2EC),
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    popupMenuTheme: PopupMenuThemeData(
      position: PopupMenuPosition.under,
      surfaceTintColor: Colors.transparent,
      elevation: 8,
      shadowColor: colorScheme.shadow.withValues(alpha: dark ? .34 : .13),
      color: palette.raised,
      iconColor: palette.textSecondary,
      iconSize: 18,
      menuPadding: const EdgeInsets.symmetric(vertical: 5),
      textStyle: TextStyle(
        fontFamily: fontFamily,
        fontSize: 14.5,
        height: 1.3,
        color: palette.textPrimary,
      ),
      labelTextStyle: WidgetStatePropertyAll(
        TextStyle(
          fontFamily: fontFamily,
          fontSize: 14.5,
          height: 1.3,
          color: palette.textPrimary,
        ),
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: palette.hairline),
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: palette.surface,
      shadowColor: softShadow,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppMetric.radiusCard),
      ),
    ),
    dialogTheme: DialogThemeData(
      elevation: 0,
      shadowColor: softShadow,
      surfaceTintColor: Colors.transparent,
      barrierColor: palette.scrim,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppMetric.radiusDialog),
      ),
      titleTextStyle: TextStyle(
        fontFamily: fontFamily,
        fontSize: 17,
        fontWeight: FontWeight.w600,
        color: palette.textPrimary,
      ),
      backgroundColor: palette.raised,
      contentTextStyle: TextStyle(
        fontFamily: fontFamily,
        fontSize: 14,
        height: 1.55,
        color: palette.textSecondary,
      ),
      constraints: const BoxConstraints(minWidth: 280, maxWidth: 420),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: palette.raised,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      showDragHandle: true,
      dragHandleColor: palette.hairlineStrong,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppMetric.radiusSheet),
        ),
      ),
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 700),
      exitDuration: const Duration(milliseconds: 100),
      showDuration: const Duration(seconds: 2),
      preferBelow: false,
      verticalOffset: 20,
      constraints: const BoxConstraints(minHeight: 24, maxWidth: 240),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      margin: const EdgeInsets.symmetric(horizontal: 12),
      textStyle: TextStyle(
        fontFamily: fontFamily,
        fontSize: 12,
        height: 1.2,
        color: colorScheme.onInverseSurface,
      ),
      decoration: BoxDecoration(
        color: colorScheme.inverseSurface.withValues(alpha: .94),
        borderRadius: BorderRadius.circular(6),
        boxShadow: [
          BoxShadow(
            color: softShadow,
            blurRadius: 12,
            offset: const Offset(0, 2),
          ),
        ],
      ),
    ),
    expansionTileTheme: const ExpansionTileThemeData(
      shape: Border(),
      collapsedShape: Border(),
    ),
    listTileTheme: const ListTileThemeData(
      controlAffinity: ListTileControlAffinity.leading,
      minTileHeight: AppMetric.rowHeight,
      minVerticalPadding: 6,
      horizontalTitleGap: 12,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      isDense: true,
      fillColor: palette.sunken,
      hintStyle: TextStyle(
        fontFamily: fontFamily,
        fontSize: 14,
        color: palette.textFaint,
      ),
      constraints: const BoxConstraints(minHeight: AppMetric.fieldHeight),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppMetric.radiusField),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppMetric.radiusField),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppMetric.radiusField),
        borderSide: BorderSide.none,
      ),
      disabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppMetric.radiusField),
        borderSide: BorderSide.none,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(style: buttonStyle),
    outlinedButtonTheme: OutlinedButtonThemeData(style: buttonStyle),
    textButtonTheme: TextButtonThemeData(style: buttonStyle),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: buttonStyle.copyWith(elevation: const WidgetStatePropertyAll(0)),
    ),
  );
}

class _FadePageTransitionsBuilder extends PageTransitionsBuilder {
  const _FadePageTransitionsBuilder();

  @override
  Duration get transitionDuration {
    AppLog.instance.trace(
      "lib/common/theme.dart::_FadePageTransitionsBuilder.transitionDuration.get",
    );
    return const Duration(milliseconds: 180);
  }

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    AppLog.instance.trace(
      "lib/common/theme.dart::_FadePageTransitionsBuilder.buildTransitions",
    );
    if (Theme.of(context).platform != TargetPlatform.android) {
      if (MediaQuery.disableAnimationsOf(context)) return child;
      return FadeTransition(
        opacity: animation.drive(CurveTween(curve: Curves.easeOutCubic)),
        child: child,
      );
    }
    return _PredictiveBackFadeTransition(
      route: route,
      animation: animation,
      child: child,
    );
  }
}

class _PredictiveBackFadeTransition extends StatefulWidget {
  const _PredictiveBackFadeTransition({
    required this.route,
    required this.animation,
    required this.child,
  });

  final PageRoute<dynamic> route;
  final Animation<double> animation;
  final Widget child;

  @override
  State<_PredictiveBackFadeTransition> createState() {
    AppLog.instance.trace(
      "lib/common/theme.dart::_PredictiveBackFadeTransition.createState",
    );
    return _PredictiveBackFadeTransitionState();
  }
}

class _PredictiveBackFadeTransitionState
    extends State<_PredictiveBackFadeTransition>
    with WidgetsBindingObserver {
  Animation<double>? _committedOpacity;

  @override
  void initState() {
    AppLog.instance.trace(
      "lib/common/theme.dart::_PredictiveBackFadeTransitionState.initState",
    );

    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    AppLog.instance.trace(
      "lib/common/theme.dart::_PredictiveBackFadeTransitionState.handleStartBackGesture",
    );

    if (backEvent.isButtonEvent ||
        !widget.route.isCurrent ||
        !widget.route.popGestureEnabled) {
      return false;
    }
    _committedOpacity = null;
    widget.route.handleStartBackGesture(progress: 1 - backEvent.progress);
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) {
    AppLog.instance.trace(
      "lib/common/theme.dart::_PredictiveBackFadeTransitionState.handleUpdateBackGestureProgress",
    );
    widget.route.handleUpdateBackGestureProgress(
      progress: 1 - backEvent.progress,
    );
  }

  @override
  void handleCancelBackGesture() {
    AppLog.instance.trace(
      "lib/common/theme.dart::_PredictiveBackFadeTransitionState.handleCancelBackGesture",
    );
    widget.route.handleCancelBackGesture();
  }

  @override
  void handleCommitBackGesture() {
    AppLog.instance.trace(
      "lib/common/theme.dart::_PredictiveBackFadeTransitionState.handleCommitBackGesture",
    );
    final opacity = (_committedOpacity ?? widget.animation).value;
    widget.route.handleCommitBackGesture();
    final start = widget.animation.value;
    if (!mounted || start == 0 || start == opacity) return;
    setState(() {
      AppLog.instance.trace(
        'lib/common/theme.dart::_PredictiveBackFadeTransitionState.handleCommitBackGesture.closure#1',
      );
      // Keep the visible opacity when Flutter rebases its commit animation.
      _committedOpacity = Tween<double>(
        begin: 0,
        end: opacity / start,
      ).animate(widget.animation);
    });
  }

  @override
  void dispose() {
    AppLog.instance.trace(
      "lib/common/theme.dart::_PredictiveBackFadeTransitionState.dispose",
    );

    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppLog.instance.trace(
      "lib/common/theme.dart::_PredictiveBackFadeTransitionState.build",
    );
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    return FadeTransition(
      opacity: _committedOpacity ?? widget.animation,
      child: widget.child,
    );
  }
}
