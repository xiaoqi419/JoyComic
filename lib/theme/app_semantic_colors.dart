import 'package:flutter/material.dart';

@immutable
class AppSemanticColors extends ThemeExtension<AppSemanticColors> {
  const AppSemanticColors({
    required this.pageBackground,
    required this.surfaceMuted,
    required this.surfaceRaised,
    required this.glassSurface,
    required this.glassBorder,
    required this.glassHighlight,
    required this.hairlineBorder,
    required this.success,
    required this.onSuccess,
    required this.warning,
    required this.onWarning,
    required this.info,
    required this.onInfo,
    required this.rating,
    required this.onImage,
    required this.imageScrimStrong,
    required this.imageScrimSoft,
    required this.imageScrimClear,
    required this.readerScrimStrong,
    required this.readerControlForeground,
    required this.readerCanvas,
    required this.shimmerBase,
    required this.shimmerHighlight,
  });

  final Color pageBackground;
  final Color surfaceMuted;
  final Color surfaceRaised;
  final Color glassSurface;
  final Color glassBorder;
  final Color glassHighlight;
  final Color hairlineBorder;
  final Color success;
  final Color onSuccess;
  final Color warning;
  final Color onWarning;
  final Color info;
  final Color onInfo;
  final Color rating;
  final Color onImage;
  final Color imageScrimStrong;
  final Color imageScrimSoft;
  final Color imageScrimClear;
  final Color readerScrimStrong;
  final Color readerControlForeground;
  final Color readerCanvas;
  final Color shimmerBase;
  final Color shimmerHighlight;

  static const light = AppSemanticColors(
    pageBackground: Color(0xFFF9F9FB),
    surfaceMuted: Color(0xFFF1F2F6),
    surfaceRaised: Color(0xFFE9EBF0),
    glassSurface: Color(0xCCFFFFFF),
    glassBorder: Color(0xC7FFFFFF),
    glassHighlight: Color(0x73FFFFFF),
    hairlineBorder: Color(0x14111318),
    success: Color(0xFF1F6F4A),
    onSuccess: Color(0xFFFFFFFF),
    warning: Color(0xFF8A5A00),
    onWarning: Color(0xFFFFFFFF),
    info: Color(0xFF3B5D8C),
    onInfo: Color(0xFFFFFFFF),
    rating: Color(0xFF8A5A00),
    onImage: Color(0xFFFFFFFF),
    imageScrimStrong: Color(0xD9000000),
    imageScrimSoft: Color(0x7A000000),
    imageScrimClear: Color(0x00000000),
    readerScrimStrong: Color(0xB3000000),
    readerControlForeground: Color(0xFFFFFFFF),
    readerCanvas: Color(0xFF000000),
    shimmerBase: Color(0xFFECEEF3),
    shimmerHighlight: Color(0xFFF7F8FA),
  );

  static const dark = AppSemanticColors(
    pageBackground: Color(0xFF090A0C),
    surfaceMuted: Color(0xFF1B1E26),
    surfaceRaised: Color(0xFF232732),
    glassSurface: Color(0xCC181A20),
    glassBorder: Color(0x29FFFFFF),
    glassHighlight: Color(0x1EFFFFFF),
    hairlineBorder: Color(0x18F4F5F7),
    success: Color(0xFF6FE3A8),
    onSuccess: Color(0xFF0A2E1C),
    warning: Color(0xFFF5C86B),
    onWarning: Color(0xFF3A2900),
    info: Color(0xFFA7C6F2),
    onInfo: Color(0xFF142E4C),
    rating: Color(0xFFF5C86B),
    onImage: Color(0xFFFFFFFF),
    imageScrimStrong: Color(0xD9000000),
    imageScrimSoft: Color(0x7A000000),
    imageScrimClear: Color(0x00000000),
    readerScrimStrong: Color(0xB3000000),
    readerControlForeground: Color(0xFFFFFFFF),
    readerCanvas: Color(0xFF000000),
    shimmerBase: Color(0xFF1B1E26),
    shimmerHighlight: Color(0xFF262B36),
  );

  static AppSemanticColors fallback(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;

  @override
  AppSemanticColors copyWith({
    Color? pageBackground,
    Color? surfaceMuted,
    Color? surfaceRaised,
    Color? glassSurface,
    Color? glassBorder,
    Color? glassHighlight,
    Color? hairlineBorder,
    Color? success,
    Color? onSuccess,
    Color? warning,
    Color? onWarning,
    Color? info,
    Color? onInfo,
    Color? rating,
    Color? onImage,
    Color? imageScrimStrong,
    Color? imageScrimSoft,
    Color? imageScrimClear,
    Color? readerScrimStrong,
    Color? readerControlForeground,
    Color? readerCanvas,
    Color? shimmerBase,
    Color? shimmerHighlight,
  }) => AppSemanticColors(
    pageBackground: pageBackground ?? this.pageBackground,
    surfaceMuted: surfaceMuted ?? this.surfaceMuted,
    surfaceRaised: surfaceRaised ?? this.surfaceRaised,
    glassSurface: glassSurface ?? this.glassSurface,
    glassBorder: glassBorder ?? this.glassBorder,
    glassHighlight: glassHighlight ?? this.glassHighlight,
    hairlineBorder: hairlineBorder ?? this.hairlineBorder,
    success: success ?? this.success,
    onSuccess: onSuccess ?? this.onSuccess,
    warning: warning ?? this.warning,
    onWarning: onWarning ?? this.onWarning,
    info: info ?? this.info,
    onInfo: onInfo ?? this.onInfo,
    rating: rating ?? this.rating,
    onImage: onImage ?? this.onImage,
    imageScrimStrong: imageScrimStrong ?? this.imageScrimStrong,
    imageScrimSoft: imageScrimSoft ?? this.imageScrimSoft,
    imageScrimClear: imageScrimClear ?? this.imageScrimClear,
    readerScrimStrong: readerScrimStrong ?? this.readerScrimStrong,
    readerControlForeground:
        readerControlForeground ?? this.readerControlForeground,
    readerCanvas: readerCanvas ?? this.readerCanvas,
    shimmerBase: shimmerBase ?? this.shimmerBase,
    shimmerHighlight: shimmerHighlight ?? this.shimmerHighlight,
  );

  @override
  AppSemanticColors lerp(covariant AppSemanticColors? other, double t) {
    if (other == null) return this;
    return AppSemanticColors(
      pageBackground: Color.lerp(pageBackground, other.pageBackground, t)!,
      surfaceMuted: Color.lerp(surfaceMuted, other.surfaceMuted, t)!,
      surfaceRaised: Color.lerp(surfaceRaised, other.surfaceRaised, t)!,
      glassSurface: Color.lerp(glassSurface, other.glassSurface, t)!,
      glassBorder: Color.lerp(glassBorder, other.glassBorder, t)!,
      glassHighlight: Color.lerp(glassHighlight, other.glassHighlight, t)!,
      hairlineBorder: Color.lerp(hairlineBorder, other.hairlineBorder, t)!,
      success: Color.lerp(success, other.success, t)!,
      onSuccess: Color.lerp(onSuccess, other.onSuccess, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      onWarning: Color.lerp(onWarning, other.onWarning, t)!,
      info: Color.lerp(info, other.info, t)!,
      onInfo: Color.lerp(onInfo, other.onInfo, t)!,
      rating: Color.lerp(rating, other.rating, t)!,
      onImage: Color.lerp(onImage, other.onImage, t)!,
      imageScrimStrong: Color.lerp(
        imageScrimStrong,
        other.imageScrimStrong,
        t,
      )!,
      imageScrimSoft: Color.lerp(imageScrimSoft, other.imageScrimSoft, t)!,
      imageScrimClear: Color.lerp(imageScrimClear, other.imageScrimClear, t)!,
      readerScrimStrong: Color.lerp(
        readerScrimStrong,
        other.readerScrimStrong,
        t,
      )!,
      readerControlForeground: Color.lerp(
        readerControlForeground,
        other.readerControlForeground,
        t,
      )!,
      readerCanvas: Color.lerp(readerCanvas, other.readerCanvas, t)!,
      shimmerBase: Color.lerp(shimmerBase, other.shimmerBase, t)!,
      shimmerHighlight: Color.lerp(
        shimmerHighlight,
        other.shimmerHighlight,
        t,
      )!,
    );
  }
}
