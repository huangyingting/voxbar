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
    canvas: Color(0xFFF5F4F0),
    surface: Color(0xFFFFFFFF),
    elevated: Color(0xFFFAF9F5),
    border: Color(0xFFEAE8E1),
    accent: Color(0xFFD98A1C),
    accentSoft: Color(0xFFFDF4E7),
    ink: Color(0xFF1C1B18),
    inkSecondary: Color(0xFF6B675E),
    inkMuted: Color(0xFF948F84),
    taskRose: Color(0xFFE11D48),
    followUpAmber: Color(0xFFD98A1C),
    questionBlue: Color(0xFF2563EB),
    decisionGreen: Color(0xFF16A34A),
    liveRed: Color(0xFFDC2626),
  );

  static const dark = VoxbarColors(
    canvas: Color(0xFF151412),
    surface: Color(0xFF1F1E1A),
    elevated: Color(0xFF282621),
    border: Color(0xFF2E2C27),
    accent: Color(0xFFE8A029),
    accentSoft: Color(0xFF2A2216),
    ink: Color(0xFFF2F0EA),
    inkSecondary: Color(0xFFA39E93),
    inkMuted: Color(0xFF7B766B),
    taskRose: Color(0xFFFB7185),
    followUpAmber: Color(0xFFF59E0B),
    questionBlue: Color(0xFF60A5FA),
    decisionGreen: Color(0xFF4ADE80),
    liveRed: Color(0xFFEF4444),
  );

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
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: c.border),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: c.surface,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        hintStyle: TextStyle(color: c.inkMuted, fontSize: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: c.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: c.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: c.accent, width: 1.5),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: c.ink,
          foregroundColor: c.surface,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: c.ink,
          side: BorderSide(color: c.border),
          backgroundColor: c.surface,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          textStyle: const TextStyle(fontWeight: FontWeight.w500, fontSize: 13.5),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: c.surface,
        selectedColor: c.accentSoft,
        side: BorderSide(color: c.border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        labelStyle: TextStyle(color: c.ink, fontSize: 12.5),
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: c.ink,
        unselectedLabelColor: c.inkSecondary,
        indicatorColor: c.accent,
        dividerColor: c.border,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: c.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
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
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: c.surface,
        indicatorColor: c.accentSoft,
        surfaceTintColor: Colors.transparent,
      ),
      textTheme: TextTheme(
        headlineMedium: TextStyle(
          color: c.ink,
          fontSize: 26,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.5,
        ),
        titleLarge: TextStyle(
          color: c.ink,
          fontSize: 18,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.3,
        ),
        titleMedium: TextStyle(
          color: c.ink,
          fontSize: 15,
          fontWeight: FontWeight.w600,
        ),
        bodyMedium: TextStyle(
          color: c.ink,
          fontSize: 14,
          height: 1.45,
        ),
        bodySmall: TextStyle(
          color: c.inkSecondary,
          fontSize: 12.5,
          height: 1.4,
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
