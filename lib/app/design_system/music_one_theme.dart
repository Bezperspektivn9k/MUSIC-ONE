import 'package:material_ui/material_ui.dart';

/// The visual foundation for the rebuilt MUSIC ONE experience.
/// Feature screens consume these shared tokens through Theme.of(context).
abstract final class MusicOneTheme {
  static const Color canvas = Color(0xFF101114);
  static const Color surface = Color(0xFF191B20);
  static const Color elevated = Color(0xFF22252B);
  static const Color accent = Color(0xFFFF6B35);
  static const Color accentSoft = Color(0xFFFFB18F);
  static const Color text = Color(0xFFF5F3EF);
  static const Color muted = Color(0xFF9A9DA5);
  static const Color stroke = Color(0xFF30343C);

  static ThemeData get dark {
    final scheme = ColorScheme.fromSeed(
      seedColor: accent,
      brightness: Brightness.dark,
      surface: surface,
    ).copyWith(
      primary: accent,
      onPrimary: const Color(0xFF21120C),
      secondary: accentSoft,
      onSecondary: const Color(0xFF21120C),
      surface: surface,
      onSurface: text,
      surfaceContainerLowest: canvas,
      surfaceContainerLow: surface,
      surfaceContainer: elevated,
      surfaceContainerHigh: const Color(0xFF2B2F37),
      outline: stroke,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: canvas,
      dividerColor: stroke,
      splashFactory: InkSparkle.splashFactory,
      appBarTheme: const AppBarTheme(
        backgroundColor: canvas,
        foregroundColor: text,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
      ),
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: stroke, width: .7),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: canvas,
        indicatorColor: accent.withValues(alpha: .16),
        labelTextStyle: WidgetStateProperty.resolveWith((states) =>
          TextStyle(
            color: states.contains(WidgetState.selected) ? accent : muted,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: accent,
          foregroundColor: const Color(0xFF21120C),
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: elevated,
        hintStyle: const TextStyle(color: muted),
        contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: stroke),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: accent, width: 1.4),
        ),
      ),
      snackBarTheme: const SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: elevated,
        contentTextStyle: TextStyle(color: text),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: accent,
        inactiveTrackColor: stroke,
        thumbColor: text,
        overlayColor: accent.withValues(alpha: .14),
      ),
      iconTheme: const IconThemeData(color: muted),
      textTheme: Typography.whiteMountainView.apply(
        bodyColor: text,
        displayColor: text,
      ),
    );
  }
}
