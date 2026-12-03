/// Detail page navigation bar: glass icon pills at top, frosted bar when scrolled.
library;

import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:joycomic/theme/app_theme_context.dart';

import '../../../theme/app_gradients.dart';
import '../../../theme/app_motion.dart';
import '../../../theme/app_radius.dart';
import '../../../theme/app_typography.dart';
import '../../../theme/widgets/glass_surface.dart';

class DetailAppBar extends StatelessWidget {
  const DetailAppBar({
    super.key,
    this.title,
    this.scrolledUnder = false,
    this.onBack,
    this.onMore,
  });

  final String? title;
  final bool scrolledUnder;
  final VoidCallback? onBack;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    final foreground = scrolledUnder
        ? context.primaryTextColor
        : context.onImageColor;

    final barContent = SafeArea(
      bottom: false,
      child: SizedBox(
        height: 52,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              _IconBtn(
                icon: Icons.arrow_back_ios_new_rounded,
                tooltip: '返回',
                foreground: foreground,
                glassMode: !scrolledUnder,
                onTap: onBack,
              ),
              if (scrolledUnder)
                Expanded(
                  child: Text(
                    title ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: AppTypography.navTitle(
                      context,
                    ).copyWith(color: foreground),
                  ),
                )
              else
                const Spacer(),
              _IconBtn(
                icon: Icons.more_horiz_rounded,
                tooltip: '更多',
                foreground: foreground,
                glassMode: !scrolledUnder,
                onTap: onMore,
              ),
            ],
          ),
        ),
      ),
    );

    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: scrolledUnder
          ? ClipRect(
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                child: AnimatedContainer(
                  duration: AppMotion.quick,
                  decoration: BoxDecoration(
                    color: context.glassSurfaceColor,
                    border: Border(
                      bottom: BorderSide(color: context.hairlineBorderColor),
                    ),
                  ),
                  child: barContent,
                ),
              ),
            )
          : AnimatedContainer(
              duration: AppMotion.quick,
              decoration: BoxDecoration(
                gradient: AppGradients.imageScrimTop(context.semanticColors),
              ),
              child: barContent,
            ),
    );
  }
}

class _IconBtn extends StatelessWidget {
  const _IconBtn({
    required this.icon,
    required this.tooltip,
    required this.foreground,
    required this.glassMode,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final Color foreground;
  final bool glassMode;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    if (!glassMode) {
      return SizedBox(
        width: 44,
        height: 44,
        child: IconButton(
          tooltip: tooltip,
          onPressed: onTap,
          style: IconButton.styleFrom(
            backgroundColor: Colors.transparent,
            foregroundColor: foreground,
          ),
          icon: Icon(icon, size: 20),
        ),
      );
    }

    final pillRadius = AppRadius.pill(40);
    return SizedBox(
      width: 44,
      height: 44,
      child: Center(
        child: SizedBox.square(
          dimension: 40,
          child: GlassSurface(
            borderRadius: pillRadius,
            blurSigma: 14,
            backgroundColor: context.semanticColors.imageScrimSoft,
            borderColor: context.onImageColor.withValues(alpha: 0.22),
            shadows: const [],
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: onTap,
                borderRadius: pillRadius,
                child: Tooltip(
                  message: tooltip,
                  child: Center(
                    child: Icon(icon, size: 19, color: foreground),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
