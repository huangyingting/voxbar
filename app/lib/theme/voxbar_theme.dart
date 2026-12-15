import 'package:material_ui/material_ui.dart';

import '../data/app_catalogs.dart';
import '../models/domain_models.dart';

/// Warm parchment & oat-olive editorial palette for VoxBar's AI notepad.
class VoxbarColors extends ThemeExtension<VoxbarColors> {
  const VoxbarColors({
    required this.canvas,
    required this.surface,
    required this.elevated,
    required this.border,
    required this.accent,
    required this.accentSoft,
    required this.ink,
    required this.inkSecondary,
    required this.inkMuted,
    required this.taskRose,
    required this.followUpAmber,
    required this.questionBlue,
    required this.decisionGreen,
    required this.liveRed,
  });

  final Color canvas;
  final Color surface;
  final Color elevated;
  final Color border;
  final Color accent;
  final Color accentSoft;
  final Color ink;
  final Color inkSecondary;
  final Color inkMuted;
  final Color taskRose;
  final Color followUpAmber;
  final Color questionBlue;
  final Color decisionGreen;
  final Color liveRed;

  static const light = VoxbarColors(
    canvas: Color(0xFFF7F7F2),
    surface: Color(0xFFFFFFFF),
    elevated: Color(0xFFEFEFE8),
    border: Color(0xFFE6E4DC),
    accent: Color(0xFF5B6F00),
    accentSoft: Color(0xFFEEF2DF),
    ink: Color(0xFF1A1A17),
    inkSecondary: Color(0xFF5F5E57),
    inkMuted: Color(0xFF6B6961),
    taskRose: Color(0xFFD63B56),
    followUpAmber: Color(0xFFD98218),
    questionBlue: Color(0xFF2563EB),
    decisionGreen: Color(0xFF3E6B1E),
    liveRed: Color(0xFFD93838),
  );

  static const dark = VoxbarColors(
    canvas: Color(0xFF141412),
    surface: Color(0xFF1C1C19),
    elevated: Color(0xFF252521),
    border: Color(0xFF2F2F2A),
    accent: Color(0xFFA7BE3B),
    accentSoft: Color(0xFF242914),
    ink: Color(0xFFF3F2EC),
    inkSecondary: Color(0xFFA8A69E),
    inkMuted: Color(0xFF97948C),
    taskRose: Color(0xFFFB7185),
    followUpAmber: Color(0xFFF5B742),
    questionBlue: Color(0xFF60A5FA),
    decisionGreen: Color(0xFF84CC5C),
    liveRed: Color(0xFFEF5350),
  );

  bool get isDark => canvas.computeLuminance() < 0.2;

  Color get cardShadow => isDark
      ? Colors.black.withAlpha(80)
      : const Color(0xFF1A1A17).withAlpha(10);

  Color get pillSurface => isDark ? elevated : const Color(0xFFF1F1EA);

  // Paper-surface tokens
  Color get rail => isDark ? const Color(0xFF161613) : const Color(0xFFF2F2EC);
  Color get olive => isDark ? const Color(0xFFA7BE3B) : const Color(0xFF5B6F00);
  Color get oliveSoft =>
      isDark ? const Color(0xFF242914) : const Color(0xFFEEF2DF);
  Color get oliveBorder =>
      isDark ? const Color(0xFF47531E) : const Color(0xFFC5D383);
  Color get oatHighlight =>
      isDark ? const Color(0xFF5C4710) : const Color(0xFFFEBE29);

  /// Text and icons on an accent fill: white on a dark accent (the light
  /// theme's olive), near-black on a light one (the dark theme's, or a
  /// light custom accent), so they stay readable.
  Color get onAccent => accent.computeLuminance() > 0.3
      ? const Color(0xFF161907)
      : const Color(0xFFFFFFFF);

  /// Text and icons on a saturated fill: the live red, a colour swatch.
  Color get onColor => const Color(0xFFFFFFFF);

  // Semantic aliases

  @override
  VoxbarColors copyWith({
    Color? canvas,
    Color? surface,
    Color? elevated,
    Color? border,
    Color? accent,
    Color? accentSoft,
    Color? ink,
    Color? inkSecondary,
    Color? inkMuted,
    Color? taskRose,
    Color? followUpAmber,
    Color? questionBlue,
    Color? decisionGreen,
    Color? liveRed,
  }) => VoxbarColors(
    canvas: canvas ?? this.canvas,
    surface: surface ?? this.surface,
    elevated: elevated ?? this.elevated,
    border: border ?? this.border,
    accent: accent ?? this.accent,
    accentSoft: accentSoft ?? this.accentSoft,
    ink: ink ?? this.ink,
    inkSecondary: inkSecondary ?? this.inkSecondary,
    inkMuted: inkMuted ?? this.inkMuted,
    taskRose: taskRose ?? this.taskRose,
    followUpAmber: followUpAmber ?? this.followUpAmber,
    questionBlue: questionBlue ?? this.questionBlue,
    decisionGreen: decisionGreen ?? this.decisionGreen,
    liveRed: liveRed ?? this.liveRed,
  );

  @override
  VoxbarColors lerp(ThemeExtension<VoxbarColors>? other, double t) {
    if (other is! VoxbarColors) return this;
    return VoxbarColors(
      canvas: Color.lerp(canvas, other.canvas, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      elevated: Color.lerp(elevated, other.elevated, t)!,
      border: Color.lerp(border, other.border, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      ink: Color.lerp(ink, other.ink, t)!,
      inkSecondary: Color.lerp(inkSecondary, other.inkSecondary, t)!,
      inkMuted: Color.lerp(inkMuted, other.inkMuted, t)!,
      taskRose: Color.lerp(taskRose, other.taskRose, t)!,
      followUpAmber: Color.lerp(followUpAmber, other.followUpAmber, t)!,
      questionBlue: Color.lerp(questionBlue, other.questionBlue, t)!,
      decisionGreen: Color.lerp(decisionGreen, other.decisionGreen, t)!,
      liveRed: Color.lerp(liveRed, other.liveRed, t)!,
    );
  }
}

extension VoxbarThemeContext on BuildContext {
  VoxbarColors get vox {
    final theme = Theme.of(this);
    return theme.extension<VoxbarColors>() ??
        (theme.brightness == Brightness.dark
            ? VoxbarColors.dark
            : VoxbarColors.light);
  }
}

/// Bundled cross-platform typography tokens (SIL OFL 1.1).
///
/// Primary Latin UI uses static [Inter] weights (400/500/600/700) with bundled
/// [NotoSansSC] (400/500/700) first in the fallback chain so Chinese and
/// English copy share balanced metrics, stroke weight, and crisp rendering
/// across Windows, Linux, macOS, Android, and iOS. Monospace timers,
/// transcript timestamps, and technical telemetry use [JetBrainsMono].
class VoxbarTypography {
  const VoxbarTypography._();

  static const String sansFamily = 'Inter';
  static const String cjkFamily = 'NotoSansSC';
  static const String monoFamily = 'JetBrainsMono';

  static const List<String> sansFallback = <String>[
    cjkFamily,
    'PingFang SC',
    'Hiragino Sans GB',
    'Microsoft YaHei UI',
    'Noto Sans CJK SC',
    'sans-serif',
  ];

  static const List<String> monoFallback = <String>[
    cjkFamily,
    'SF Mono',
    'Cascadia Mono',
    'Consolas',
    'monospace',
  ];

  /// Monospace tabular-figure style for recording timers, transcript offsets,
  /// and diagnostic values.
  static TextStyle mono({
    double fontSize = 12,
    FontWeight fontWeight = FontWeight.w500,
    Color? color,
    double? height,
    double? letterSpacing,
  }) {
    return TextStyle(
      fontFamily: monoFamily,
      fontFamilyFallback: monoFallback,
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      height: height,
      letterSpacing: letterSpacing,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
  }
}

class VoxbarTheme {
  static TextStyle _uiTextStyle({
    double? fontSize,
    FontWeight? fontWeight,
    Color? color,
    double? height,
    double? letterSpacing,
  }) {
    return TextStyle(
      fontFamily: VoxbarTypography.sansFamily,
      fontFamilyFallback: VoxbarTypography.sansFallback,
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      height: height,
      letterSpacing: letterSpacing,
    );
  }

  static ThemeData build(
    Brightness brightness, {
    AccentPreset accent = AccentPreset.amber,
  }) {
    final base = brightness == Brightness.dark
        ? VoxbarColors.dark
        : VoxbarColors.light;
    final Color accentColor;
    final Color accentSoft;
    if (accent == AccentPreset.amber) {
      // Signature oat-olive accent for the default palette.
      accentColor = base.accent;
      accentSoft = base.accentSoft;
    } else {
      final palette = AppCatalogs.accentPaletteFor(accent);
      accentColor = Color(
        brightness == Brightness.dark ? palette.darkHex : palette.lightHex,
      );
      accentSoft = Color(
        brightness == Brightness.dark
            ? palette.softDarkHex
            : palette.softLightHex,
      );
    }
    final c = base.copyWith(accent: accentColor, accentSoft: accentSoft);
    final onPrimary = accentColor.computeLuminance() > 0.42
        ? const Color(0xFF161907)
        : Colors.white;

    final colorScheme = ColorScheme(
      brightness: brightness,
      primary: c.accent,
      onPrimary: onPrimary,
      secondary: c.ink,
      onSecondary: c.surface,
      error: c.taskRose,
      onError: Colors.white,
      surface: c.surface,
      onSurface: c.ink,
      outline: c.border,
      surfaceContainerHighest: c.elevated,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      fontFamily: VoxbarTypography.sansFamily,
      fontFamilyFallback: VoxbarTypography.sansFallback,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: c.canvas,
      canvasColor: c.canvas,
      dividerColor: c.border,
      extensions: [c],
      appBarTheme: AppBarTheme(
        backgroundColor: c.canvas,
        foregroundColor: c.ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
      ),
      cardTheme: CardThemeData(
        color: c.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: c.border),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: c.elevated,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
        hintStyle: _uiTextStyle(color: c.inkMuted, fontSize: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: c.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: c.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: c.accent, width: 1.6),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: c.ink,
          foregroundColor: c.surface,
          elevation: 0,
          minimumSize: const Size(0, 42),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: _uiTextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 13.5,
            letterSpacing: -0.1,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: c.ink,
          side: BorderSide(color: c.border),
          backgroundColor: c.surface,
          minimumSize: const Size(0, 42),
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: _uiTextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 13.2,
            letterSpacing: -0.1,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: c.accent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          textStyle: _uiTextStyle(fontWeight: FontWeight.w600, fontSize: 13),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) return c.accentSoft;
            return c.surface;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) return c.accent;
            return c.inkSecondary;
          }),
          side: WidgetStatePropertyAll(BorderSide(color: c.border)),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
          ),
          textStyle: WidgetStatePropertyAll(
            _uiTextStyle(fontWeight: FontWeight.w600, fontSize: 12.5),
          ),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: c.surface,
        selectedColor: c.accentSoft,
        side: BorderSide(color: c.border),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
        labelStyle: _uiTextStyle(
          color: c.ink,
          fontSize: 12.5,
          fontWeight: FontWeight.w500,
        ),
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: c.ink,
        unselectedLabelColor: c.inkSecondary,
        labelStyle: _uiTextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
        unselectedLabelStyle: _uiTextStyle(
          fontWeight: FontWeight.w500,
          fontSize: 13.5,
        ),
        indicatorColor: c.accent,
        indicatorSize: TabBarIndicatorSize.label,
        dividerColor: c.border,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: c.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 16,
        shadowColor: Colors.black.withAlpha(c.isDark ? 140 : 34),
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        alignment: Alignment.center,
        titleTextStyle: _uiTextStyle(
          color: c.ink,
          fontSize: 16.5,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.25,
        ),
        contentTextStyle: _uiTextStyle(
          color: c.inkSecondary,
          fontSize: 13.5,
          height: 1.5,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: c.border),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: c.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 8,
        shadowColor: Colors.black.withAlpha(c.isDark ? 120 : 32),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: c.border),
        ),
        textStyle: _uiTextStyle(
          color: c.ink,
          fontSize: 13,
          fontWeight: FontWeight.w500,
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return onPrimary;
          return c.surface;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return c.accent;
          return c.elevated;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return c.accent;
          return c.border;
        }),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: c.ink,
          borderRadius: BorderRadius.circular(8),
        ),
        textStyle: _uiTextStyle(color: c.surface, fontSize: 12),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: c.ink,
        contentTextStyle: _uiTextStyle(color: c.surface, fontSize: 13),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: c.surface,
        indicatorColor: c.accentSoft,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        height: 66,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return _uiTextStyle(
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? c.accent : c.inkSecondary,
          );
        }),
      ),
      textTheme: TextTheme(
        headlineMedium: _uiTextStyle(
          color: c.ink,
          fontSize: 26,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.45,
          height: 1.28,
        ),
        headlineSmall: _uiTextStyle(
          color: c.ink,
          fontSize: 21,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
          height: 1.32,
        ),
        titleLarge: _uiTextStyle(
          color: c.ink,
          fontSize: 18,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.25,
          height: 1.35,
        ),
        titleMedium: _uiTextStyle(
          color: c.ink,
          fontSize: 15,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.1,
          height: 1.4,
        ),
        titleSmall: _uiTextStyle(
          color: c.ink,
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
          height: 1.4,
        ),
        bodyLarge: _uiTextStyle(
          color: c.ink,
          fontSize: 15.5,
          fontWeight: FontWeight.w400,
          height: 1.65,
        ),
        bodyMedium: _uiTextStyle(
          color: c.ink,
          fontSize: 14,
          fontWeight: FontWeight.w400,
          height: 1.58,
        ),
        bodySmall: _uiTextStyle(
          color: c.inkSecondary,
          fontSize: 12.5,
          fontWeight: FontWeight.w400,
          height: 1.48,
        ),
        labelLarge: _uiTextStyle(
          color: c.ink,
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
          height: 1.3,
        ),
        labelMedium: _uiTextStyle(
          color: c.inkSecondary,
          fontSize: 12,
          fontWeight: FontWeight.w500,
          height: 1.3,
        ),
        labelSmall: _uiTextStyle(
          color: c.inkMuted,
          fontSize: 11,
          fontWeight: FontWeight.w500,
          height: 1.3,
        ),
      ),
    );
  }
}

Color parseHexColor(String hex, {Color fallback = const Color(0xFFD98A1C)}) {
  var clean = hex.trim();
  if (clean.startsWith('#')) {
    clean = clean.substring(1);
  } else if (clean.toLowerCase().startsWith('0x')) {
    clean = clean.substring(2);
  }
  if (clean.length == 3) {
    clean = clean.split('').map((ch) => '$ch$ch').join();
  }
  if (clean.length == 6) {
    final v = int.tryParse('FF$clean', radix: 16);
    if (v != null) return Color(v);
  } else if (clean.length == 8) {
    final v = int.tryParse(clean, radix: 16);
    if (v != null) return Color(v);
  }
  return fallback;
}

/// The type scale: text sizes come from here (or the theme's text styles),
/// not one-off numbers. Each has a role.
abstract final class VbFont {
  /// Eyebrows and the smallest metadata.
  static const double micro = 10.5;

  /// Badges, timestamps, helper text.
  static const double caption = 11.5;

  /// Secondary lines in rows and cards.
  static const double small = 12;

  /// Control labels and card text.
  static const double label = 12.5;

  /// UI text.
  static const double body = 13;

  /// Emphasised UI text, list titles.
  static const double bodyStrong = 13.5;

  /// Inputs and longer text in cards.
  static const double reading = 14;

  /// Card and section titles.
  static const double title = 15;

  /// Section headings.
  static const double heading = 18;

  /// Page titles.
  static const double display = 22;
}

/// Corner radii: from here, not one-off numbers.
abstract final class VbRadius {
  /// Small marks and chips inside rows.
  static const double xs = 6;

  /// Buttons and inputs.
  static const double sm = 8;

  /// Rows, list items, small cards.
  static const double md = 10;

  /// Cards and banners.
  static const double lg = 12;

  /// Surfaces and sheets.
  static const double xl = 14;

  /// Pills and round badges.
  static const double pill = 999;
}
