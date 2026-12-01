import 'package:flutter/material.dart';

abstract final class OrientirColors {
  static const canvas = Color(0xFFF3F7FA);
  static const ink = Color(0xFF051428);
  static const muted = Color(0xFF24394E);
  static const primary = Color(0xFF082341);
  static const deep = Color(0xFF06162B);
  static const camera = Color(0xFF0B2038);
  static const mint = Color(0xFFDDF5FA);
  static const outline = Color(0xFF496682);
  static const yellow = Color(0xFFFFD559);
  static const cyan = Color(0xFF02DAEE);
}

abstract final class OrientirMotion {
  static const quick = Duration(milliseconds: 220);
  static const medium = Duration(milliseconds: 360);
  static const spatial = Duration(milliseconds: 600);
  static const curve = Curves.easeInOutCubicEmphasized;

  static Duration duration(BuildContext context, Duration normal) =>
      MediaQuery.disableAnimationsOf(context) ? Duration.zero : normal;

  static Widget resize(Duration duration, {required Widget child}) =>
      duration == Duration.zero
      ? child
      : AnimatedSize(
          duration: duration,
          curve: curve,
          alignment: Alignment.topCenter,
          child: child,
        );
}

ThemeData orientirTheme() {
  final colors =
      ColorScheme.fromSeed(
        seedColor: OrientirColors.primary,
        brightness: Brightness.light,
      ).copyWith(
        primary: OrientirColors.primary,
        onPrimary: Colors.white,
        primaryContainer: OrientirColors.mint,
        onPrimaryContainer: OrientirColors.deep,
        surface: OrientirColors.canvas,
        onSurface: OrientirColors.ink,
        onSurfaceVariant: OrientirColors.muted,
        outline: OrientirColors.outline,
        outlineVariant: OrientirColors.outline,
        surfaceContainerHighest: OrientirColors.mint,
      );
  final base = ThemeData(useMaterial3: true, colorScheme: colors);
  return base.copyWith(
    scaffoldBackgroundColor: OrientirColors.canvas,
    textTheme: base.textTheme
        .copyWith(
          headlineLarge: const TextStyle(
            fontSize: 32,
            height: 1.15,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.8,
            color: OrientirColors.ink,
          ),
          titleMedium: const TextStyle(
            fontSize: 23,
            height: 1.3,
            fontWeight: FontWeight.w600,
            color: OrientirColors.ink,
          ),
          bodyLarge: const TextStyle(
            fontSize: 20,
            height: 1.4,
            color: OrientirColors.ink,
          ),
          bodyMedium: const TextStyle(
            fontSize: 19,
            height: 1.4,
            color: OrientirColors.ink,
          ),
          bodySmall: const TextStyle(
            fontSize: 16,
            height: 1.4,
            color: OrientirColors.muted,
          ),
          labelLarge: const TextStyle(
            fontSize: 20,
            height: 1.3,
            fontWeight: FontWeight.w600,
          ),
        )
        .apply(fontFamily: 'Roboto'),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(56),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        animationDuration: OrientirMotion.quick,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 52),
        foregroundColor: OrientirColors.muted,
        textStyle: const TextStyle(
          fontFamily: 'Roboto',
          fontSize: 18,
          fontWeight: FontWeight.w600,
        ),
        animationDuration: OrientirMotion.quick,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: Colors.white,
      floatingLabelBehavior: FloatingLabelBehavior.always,
      contentPadding: const EdgeInsets.symmetric(horizontal: 17, vertical: 17),
      labelStyle: const TextStyle(fontSize: 16, color: OrientirColors.muted),
      hintStyle: const TextStyle(
        fontSize: 19,
        fontWeight: FontWeight.w500,
        color: OrientirColors.muted,
      ),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(18)),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: const BorderSide(color: OrientirColors.outline),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(18),
        borderSide: const BorderSide(color: OrientirColors.primary, width: 2),
      ),
    ),
  );
}
