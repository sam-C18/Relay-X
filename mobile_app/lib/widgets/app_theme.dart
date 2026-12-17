import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum RelayxThemeMode { system, dark, light }

enum RelayxCardDensity { compact, comfortable }

/// Centralized design tokens for RelayX.
/// Update here to propagate changes across the entire app.
class AppTheme {
  AppTheme._();

  static final ValueNotifier<RelayxThemeMode> displayTheme =
      ValueNotifier(RelayxThemeMode.dark);
  static final ValueNotifier<bool> showGrid = ValueNotifier(true);
  static final ValueNotifier<RelayxCardDensity> cardDensity =
      ValueNotifier(RelayxCardDensity.comfortable);

  static bool get isLightForView => _isLight;

  static bool get _isLight {
    if (displayTheme.value == RelayxThemeMode.light) return true;
    if (displayTheme.value == RelayxThemeMode.dark) return false;
    return WidgetsBinding.instance.platformDispatcher.platformBrightness ==
        Brightness.light;
  }

  static Future<void> loadPreferences() async {
    final preferences = await SharedPreferences.getInstance();
    final themeName = preferences.getString('relayx.ui.theme');
    showGrid.value = preferences.getBool('relayx.ui.grid') ?? true;
    final densityName = preferences.getString('relayx.ui.density');
    cardDensity.value = RelayxCardDensity.values.firstWhere(
      (density) => density.name == densityName,
      orElse: () => RelayxCardDensity.comfortable,
    );
    displayTheme.value = RelayxThemeMode.values.firstWhere(
      (mode) => mode.name == themeName,
      orElse: () => RelayxThemeMode.dark,
    );
  }

  static Future<void> setDisplayTheme(RelayxThemeMode value) async {
    displayTheme.value = value;
    try {
      await (await SharedPreferences.getInstance())
          .setString('relayx.ui.theme', value.name);
    } catch (_) {
      // Theme selection remains usable when persistent preferences are absent.
    }
  }

  static Future<void> setGridVisible(bool value) async {
    showGrid.value = value;
    try {
      await (await SharedPreferences.getInstance())
          .setBool('relayx.ui.grid', value);
    } catch (_) {}
  }

  static Future<void> setCardDensity(RelayxCardDensity value) async {
    cardDensity.value = value;
    try {
      await (await SharedPreferences.getInstance())
          .setString('relayx.ui.density', value.name);
    } catch (_) {}
  }

  // ─── Brand Colors ──────────────────────────────────────────────────────────
  static const Color sosRed = Color(0xFFC92A2A);
  static const Color sosRedDim = Color(0xFF7A1A15);
  static Color get backgroundDark =>
      _isLight ? const Color(0xFFF7F7F3) : const Color(0xFF0A0A0C);
  static Color get surfaceDark =>
      _isLight ? const Color(0xFFF0F0EC) : const Color(0xFF141418);
  static Color get surfaceCard =>
      _isLight ? const Color(0xFFFFFEFA) : const Color(0xFF1C1C22);
  static Color get borderColor =>
      _isLight ? const Color(0xFFD8D8D1) : const Color(0xFF2A2A32);
  static Color get textPrimary =>
      _isLight ? const Color(0xFF202124) : const Color(0xFFFFFFFF);
  static Color get textSecondary =>
      _isLight ? const Color(0xFF55585B) : const Color(0xFF8E8E9A);
  static Color get textMuted =>
      _isLight ? const Color(0xFF777A7C) : const Color(0xFF777783);
  static Color get successGreen =>
      _isLight ? const Color(0xFF39764F) : const Color(0xFF55C878);
  static Color get nearbyGreen => successGreen;
  static Color get activePeer =>
      _isLight ? const Color(0xFF15803D) : const Color(0xFF34D399);
  static Color get pendingAmber =>
      _isLight ? const Color(0xFFB45309) : const Color(0xFFFBBF24);
  static Color get warningOrange =>
      _isLight ? const Color(0xFF995A12) : const Color(0xFFFFB547);
  static Color get disabledGrey =>
      _isLight ? const Color(0xFF9A9B97) : const Color(0xFF3A3A42);

  // ─── Typography ────────────────────────────────────────────────────────────
  static const String fontFamily = 'Courier'; // Monospace = tactical feel

  // ─── Theme Data ────────────────────────────────────────────────────────────
  static ThemeData get darkTheme => _buildTheme(Brightness.dark);
  static ThemeData get lightTheme => _buildTheme(Brightness.light);

  static ThemeData _buildTheme(Brightness brightness) {
    final isLight = brightness == Brightness.light;
    const primary = sosRed;
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      scaffoldBackgroundColor: backgroundDark,
      colorScheme: ColorScheme(
        brightness: brightness,
        primary: primary,
        onPrimary: Colors.white,
        secondary: primary,
        onSecondary: Colors.white,
        error: sosRed,
        onError: Colors.white,
        surface: surfaceDark,
        onSurface: textPrimary,
        outline: borderColor,
      ),
      appBarTheme: const AppBarTheme(
        elevation: 0,
        centerTitle: true,
      ).copyWith(backgroundColor: backgroundDark),
      textTheme: TextTheme(
        displayLarge: TextStyle(
          color: textPrimary,
          fontSize: 32,
          fontWeight: FontWeight.w800,
          letterSpacing: 8,
        ),
        titleLarge: TextStyle(
          color: textPrimary,
          fontSize: 18,
          fontWeight: FontWeight.w700,
          letterSpacing: 2,
        ),
        bodyMedium: TextStyle(
          color: textSecondary,
          fontSize: 13,
          letterSpacing: 0.5,
        ),
        labelSmall: TextStyle(
          color: textMuted,
          fontSize: 11,
          letterSpacing: 1.5,
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: const WidgetStatePropertyAll(primary),
        trackColor: WidgetStatePropertyAll(
          isLight ? const Color(0xFFD5D8D1) : const Color(0xFF34343A),
        ),
      ),
    );
  }
}
