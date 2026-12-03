/// Reusable frosted glass container following the iOS 26 gallery tokens.
library;

import 'dart:ui';

import 'package:flutter/material.dart';

import '../app_radius.dart';
import '../app_shadows.dart';
import '../app_theme_context.dart';

class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.borderRadius = AppRadius.brLg,
    this.padding,
    this.blurSigma = 22,
    this.shadows,
    this.backgroundColor,
    this.borderColor,
    this.borderWidth = 0.8,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final double blurSigma;
  final List<BoxShadow>? shadows;
  final Color? backgroundColor;
  final Color? borderColor;
  final double borderWidth;

  @override
  Widget build(BuildContext context) {
    final content = padding == null
        ? child
        : Padding(padding: padding!, child: child);

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: shadows ?? AppShadows.glassPill,
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: backgroundColor ?? context.glassSurfaceColor,
              borderRadius: borderRadius,
              border: Border.all(
                color: borderColor ?? context.glassBorderColor,
                width: borderWidth,
              ),
            ),
            child: content,
          ),
        ),
      ),
    );
  }
}
