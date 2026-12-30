import 'package:flutter/material.dart';

import 'app_semantic_colors.dart';

class AppGradients {
  AppGradients._();

  static LinearGradient imageScrimBottom(AppSemanticColors colors) =>
      LinearGradient(
        begin: Alignment.bottomCenter,
        end: Alignment.topCenter,
        colors: [
          colors.imageScrimStrong,
          colors.imageScrimSoft,
          colors.imageScrimClear,
        ],
      );

  static LinearGradient imageScrimTop(AppSemanticColors colors) =>
      LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          colors.imageScrimStrong.withValues(alpha: 0.72),
          colors.imageScrimSoft.withValues(alpha: 0.45),
          colors.imageScrimClear,
        ],
        stops: const [0.0, 0.56, 1.0],
      );

  static LinearGradient readerScrimTop(AppSemanticColors colors) =>
      LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [colors.readerScrimStrong, colors.imageScrimClear],
      );

  static LinearGradient readerScrimBottom(AppSemanticColors colors) =>
      LinearGradient(
        begin: Alignment.bottomCenter,
        end: Alignment.topCenter,
        colors: [colors.readerScrimStrong, colors.imageScrimClear],
      );

  static LinearGradient shimmer(
    AppSemanticColors colors, {
    AlignmentGeometry begin = Alignment.centerLeft,
    AlignmentGeometry end = Alignment.centerRight,
  }) => LinearGradient(
    begin: begin,
    end: end,
    colors: [colors.shimmerBase, colors.shimmerHighlight, colors.shimmerBase],
    stops: const [0.1, 0.5, 0.9],
  );

  static LinearGradient horizontalFade(Color surface) => LinearGradient(
    begin: Alignment.centerLeft,
    end: Alignment.centerRight,
    colors: <Color>[
      surface.withValues(alpha: 0),
      surface.withValues(alpha: 0.92),
      surface,
    ],
    stops: const <double>[0, 0.35, 0.55],
  );

  /// Full-bleed Home Hero poster gradient merging smoothly into [canvas].
  static LinearGradient heroCanvasFade(AppSemanticColors colors, Color canvas) =>
      LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[
          colors.imageScrimClear,
          colors.imageScrimSoft,
          canvas,
        ],
        stops: const <double>[0.0, 0.52, 1.0],
      );

  /// Full-bleed Detail blurred backdrop fade into [canvas].
  static LinearGradient detailBackdropFade(
    AppSemanticColors colors,
    Color canvas,
  ) => LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: <Color>[colors.imageScrimSoft, canvas],
    stops: const <double>[0.0, 0.96],
  );
}
