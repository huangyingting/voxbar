import 'package:material_ui/material_ui.dart';

import '../data/app_catalogs.dart';
import '../models/domain_models.dart';

/// Warm editorial palette inspired by TalkBar's light and dark workspaces.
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
    canvas: Color(0xFFF6F5F1),
    surface: Color(0xFFFFFFFF),
    elevated: Color(0xFFF1EFE9),
    border: Color(0xFFE5E2D9),
    accent: Color(0xFFD98218),
    accentSoft: Color(0xFFFDF2E3),
    ink: Color(0xFF171614),
    inkSecondary: Color(0xFF646057),
    inkMuted: Color(0xFF918C80),
    taskRose: Color(0xFFE11D48),
    followUpAmber: Color(0xFFD97706),
    questionBlue: Color(0xFF2563EB),
    decisionGreen: Color(0xFF15803D),
    liveRed: Color(0xFFDC2626),
  );

  static const dark = VoxbarColors(
    canvas: Color(0xFF101114),
    surface: Color(0xFF181A1F),
    elevated: Color(0xFF21242B),
    border: Color(0xFF2B2F38),
    accent: Color(0xFFF0A832),
    accentSoft: Color(0xFF2B2316),
    ink: Color(0xFFF4F3EE),
    inkSecondary: Color(0xFFA6A39B),
    inkMuted: Color(0xFF79766F),
    taskRose: Color(0xFFFB7185),
    followUpAmber: Color(0xFFFBBF24),
    questionBlue: Color(0xFF60A5FA),
    decisionGreen: Color(0xFF4ADE80),
    liveRed: Color(0xFFEF4444),
  );

  bool get isDark => canvas.computeLuminance() < 0.2;

  Color get cardShadow =>
      isDark ? Colors.black.withAlpha(72) : const Color(0xFF171614).withAlpha(11);

  Color get heroStart =>
      isDark ? Color.alphaBlend(accent.withAlpha(24), surface) : surface;

  Color get heroEnd => isDark
      ? Color.alphaBlend(accent.withAlpha(10), elevated)
      : Color.alphaBlend(accent.withAlpha(14), elevated);

  Color get pillSurface => isDark ? elevated : const Color(0xFFF5F3EC);

  // Semantic aliases used across v8 minimalist screens
  Color get textPrimary => ink;
  Color get textSecondary => inkSecondary;
  Color get textMuted => inkMuted;
  Color get surfaceMuted => elevated;
  Color get success => decisionGreen;
  Color get privateGreen => decisionGreen;
  Color get warning => followUpAmber;
  Color get warningAmber => followUpAmber;
  Color get danger => liveRed;
  Color get accentHover => Color.alphaBlend(ink.withAlpha(18), accent);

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
  }) =>
      VoxbarColors(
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

class VoxbarTheme {
  static ThemeData build(
    Brightness brightness, {
    AccentPreset accent = AccentPreset.amber,
  }) {
    final palette = AppCatalogs.accentPaletteFor(accent);
    final base = brightness == Brightness.dark
        ? VoxbarColors.dark
        : VoxbarColors.light;
    final accentColor = Color(
      brightness == Brightness.dark ? palette.darkHex : palette.lightHex,
    );
    final accentSoft = Color(
      brightness == Brightness.dark
          ? palette.softDarkHex
          : palette.softLightHex,
    );
    final c = base.copyWith(accent: accentColor, accentSoft: accentSoft);
    final onPrimary = accentColor.computeLuminance() > 0.42
        ? const Color(0xFF1A140B)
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
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        hintStyle: TextStyle(color: c.inkMuted, fontSize: 14),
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
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: const TextStyle(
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
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: const TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 13.2,
            letterSpacing: -0.1,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: c.accent,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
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
          textStyle: const WidgetStatePropertyAll(
            TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5),
          ),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: c.surface,
        selectedColor: c.accentSoft,
        side: BorderSide(color: c.border),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
        labelStyle: TextStyle(
          color: c.ink,
          fontSize: 12.5,
          fontWeight: FontWeight.w500,
        ),
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: c.ink,
        unselectedLabelColor: c.inkSecondary,
        labelStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
        unselectedLabelStyle:
            const TextStyle(fontWeight: FontWeight.w500, fontSize: 13.5),
        indicatorColor: c.accent,
        indicatorSize: TabBarIndicatorSize.label,
        dividerColor: c.border,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: c.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: c.border),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: c.ink,
          borderRadius: BorderRadius.circular(8),
        ),
        textStyle: TextStyle(color: c.surface, fontSize: 12),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: c.ink,
        contentTextStyle: TextStyle(color: c.surface, fontSize: 13),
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
          return TextStyle(
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? c.accent : c.inkSecondary,
          );
        }),
      ),
      textTheme: TextTheme(
        headlineMedium: TextStyle(
          color: c.ink,
          fontSize: 27,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.65,
          height: 1.2,
        ),
        titleLarge: TextStyle(
          color: c.ink,
          fontSize: 18.5,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.35,
        ),
        titleMedium: TextStyle(
          color: c.ink,
          fontSize: 15,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.15,
        ),
        bodyMedium: TextStyle(
          color: c.ink,
          fontSize: 14,
          height: 1.5,
        ),
        bodySmall: TextStyle(
          color: c.inkSecondary,
          fontSize: 12.5,
          height: 1.45,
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
