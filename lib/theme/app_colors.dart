/// JoyComic Gallery Alabaster & OLED Obsidian + Vermilion color schemes.
library;

import 'package:flutter/material.dart';

class AppColors {
  AppColors._();

  static const Color lightBackground = Color(0xFFF9F9FB);
  static const Color darkBackground = Color(0xFF090A0C);

  static const ColorScheme lightScheme = ColorScheme.light(
    primary: Color(0xFFC93033),
    onPrimary: Color(0xFFFFFFFF),
    primaryContainer: Color(0xFFFCE8E8),
    onPrimaryContainer: Color(0xFF5C1113),
    secondary: Color(0xFF5C616E),
    onSecondary: Color(0xFFFFFFFF),
    secondaryContainer: Color(0xFFECEDF2),
    onSecondaryContainer: Color(0xFF1F222A),
    tertiary: Color(0xFFC93033),
    onTertiary: Color(0xFFFFFFFF),
    tertiaryContainer: Color(0xFFFCE8E8),
    onTertiaryContainer: Color(0xFF5C1113),
    error: Color(0xFFB3261E),
    onError: Color(0xFFFFFFFF),
    surface: Color(0xFFFFFFFF),
    surfaceDim: Color(0xFFE6E8EE),
    surfaceBright: Color(0xFFFFFFFF),
    surfaceContainerLowest: Color(0xFFFFFFFF),
    surfaceContainerLow: Color(0xFFF9F9FB),
    surfaceContainer: Color(0xFFF1F2F6),
    surfaceContainerHigh: Color(0xFFE9EBF0),
    surfaceContainerHighest: Color(0xFFE9EBF0),
    onSurface: Color(0xFF111318),
    onSurfaceVariant: Color(0xFF5C616E),
    outline: Color(0xFFC5C9D3),
    outlineVariant: Color(0xFFE4E6EC),
    inverseSurface: Color(0xFF1B1E26),
    onInverseSurface: Color(0xFFF4F5F7),
    inversePrimary: Color(0xFFFF6B6D),
    surfaceTint: Color(0xFFC93033),
  );

  static const ColorScheme darkScheme = ColorScheme.dark(
    primary: Color(0xFFFF6B6D),
    onPrimary: Color(0xFF2B0607),
    primaryContainer: Color(0xFF331112),
    onPrimaryContainer: Color(0xFFFFDADA),
    secondary: Color(0xFFC0C5D2),
    onSecondary: Color(0xFF232732),
    secondaryContainer: Color(0xFF2A2F3C),
    onSecondaryContainer: Color(0xFFE8EBF2),
    tertiary: Color(0xFFFF6B6D),
    onTertiary: Color(0xFF2B0607),
    tertiaryContainer: Color(0xFF331112),
    onTertiaryContainer: Color(0xFFFFDADA),
    error: Color(0xFFFFB4AB),
    onError: Color(0xFF690005),
    surface: Color(0xFF13151A),
    surfaceDim: Color(0xFF090A0C),
    surfaceBright: Color(0xFF2A2E38),
    surfaceContainerLowest: Color(0xFF060709),
    surfaceContainerLow: Color(0xFF101216),
    surfaceContainer: Color(0xFF1B1E26),
    surfaceContainerHigh: Color(0xFF232732),
    surfaceContainerHighest: Color(0xFF232732),
    onSurface: Color(0xFFF4F5F7),
    onSurfaceVariant: Color(0xFF9AA0AD),
    outline: Color(0xFF555B69),
    outlineVariant: Color(0xFF262A34),
    inverseSurface: Color(0xFFE4E6EC),
    onInverseSurface: Color(0xFF13151A),
    inversePrimary: Color(0xFFC93033),
    surfaceTint: Color(0xFFFF6B6D),
  );
}
