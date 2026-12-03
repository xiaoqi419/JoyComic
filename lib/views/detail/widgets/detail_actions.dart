/// Single inline favorite/read action row for the detail page.
library;

import 'package:flutter/material.dart';
import 'package:joycomic/theme/app_theme_context.dart';

import '../../../theme/app_radius.dart';
import '../../../theme/app_spacing.dart';
import '../../../theme/app_typography.dart';

class DetailActions extends StatelessWidget {
  const DetailActions({
    super.key,
    required this.isFavorite,
    this.favoriteLoading = false,
    required this.canRead,
    required this.readLabel,
    required this.onFavorite,
    required this.onRead,
  });

  final bool isFavorite;
  final bool favoriteLoading;
  final bool canRead;
  final String readLabel;
  final VoidCallback onFavorite;
  final VoidCallback onRead;

  @override
  Widget build(BuildContext context) {
    final pillRadius = AppRadius.pill(52);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
      child: Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 52,
              child: OutlinedButton.icon(
                key: const ValueKey('detail-favorite-button'),
                onPressed: favoriteLoading ? null : onFavorite,
                style: OutlinedButton.styleFrom(
                  foregroundColor: isFavorite
                      ? context.colorScheme.primary
                      : context.secondaryTextColor,
                  backgroundColor: isFavorite
                      ? context.colorScheme.primaryContainer
                      : context.surfaceColor,
                  side: BorderSide(
                    color: isFavorite
                        ? context.colorScheme.primary.withValues(alpha: 0.35)
                        : context.hairlineBorderColor,
                  ),
                  shape: RoundedRectangleBorder(borderRadius: pillRadius),
                ),
                icon: favoriteLoading
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: isFavorite
                              ? context.colorScheme.primary
                              : context.secondaryTextColor,
                        ),
                      )
                    : Icon(
                        isFavorite
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        size: 20,
                      ),
                label: Text(
                  favoriteLoading
                      ? (isFavorite ? '取消中…' : '收藏中…')
                      : (isFavorite ? '已收藏' : '收藏'),
                  style: AppTypography.buttonSecondary(context),
                ),
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            flex: 2,
            child: SizedBox(
              height: 52,
              child: FilledButton.icon(
                key: const ValueKey('detail-read-button'),
                onPressed: canRead ? onRead : null,
                style: FilledButton.styleFrom(
                  shape: RoundedRectangleBorder(borderRadius: pillRadius),
                ),
                icon: const Icon(Icons.menu_book_rounded, size: 20),
                label: Text(readLabel),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
