/// First-screen primary CTA strip (Read pill + circular Favorite + circular Download).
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
    this.onDownload,
  });

  final bool isFavorite;
  final bool favoriteLoading;
  final bool canRead;
  final String readLabel;
  final VoidCallback onFavorite;
  final VoidCallback onRead;
  final VoidCallback? onDownload;

  @override
  Widget build(BuildContext context) {
    final pillRadius = AppRadius.pill(48);
    final scheme = context.colorScheme;
    final favoriteLabel = favoriteLoading
        ? (isFavorite ? '取消收藏中…' : '收藏中…')
        : (isFavorite ? '已收藏' : '收藏');
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
      child: Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 48,
              child: FilledButton(
                key: const ValueKey('detail-read-button'),
                onPressed: canRead ? onRead : null,
                style: FilledButton.styleFrom(
                  backgroundColor: scheme.primary,
                  foregroundColor: scheme.onPrimary,
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                  shape: RoundedRectangleBorder(borderRadius: pillRadius),
                  elevation: 0,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Flexible(
                      child: Text(
                        readLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.buttonSecondary(context).copyWith(
                          color: canRead ? scheme.onPrimary : null,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        color: (canRead ? scheme.onPrimary : scheme.onSurface)
                            .withValues(alpha: 0.2),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.play_arrow_rounded, size: 15),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          SizedBox(
            width: 48,
            height: 48,
            child: Semantics(
              button: true,
              label: favoriteLabel,
              enabled: !favoriteLoading,
              child: Tooltip(
                message: favoriteLabel,
                child: Material(
                  key: const ValueKey('detail-favorite-button'),
                  color: isFavorite
                      ? scheme.primaryContainer
                      : context.elevatedSurfaceColor,
                  shape: CircleBorder(
                    side: BorderSide(
                      color: isFavorite
                          ? scheme.primary.withValues(alpha: 0.35)
                          : context.hairlineBorderColor,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: favoriteLoading ? null : onFavorite,
                    child: Center(
                      child: favoriteLoading
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: isFavorite
                                    ? scheme.primary
                                    : context.primaryTextColor,
                              ),
                            )
                          : Icon(
                              isFavorite
                                  ? Icons.bookmark_rounded
                                  : Icons.bookmark_border_rounded,
                              size: 20,
                              color: isFavorite
                                  ? scheme.primary
                                  : context.primaryTextColor,
                            ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (onDownload != null) ...[
            const SizedBox(width: AppSpacing.sm),
            SizedBox(
              width: 48,
              height: 48,
              child: Semantics(
                button: true,
                label: '离线缓存',
                child: Tooltip(
                  message: '离线缓存',
                  child: Material(
                    key: const ValueKey('detail-download-button'),
                    color: context.elevatedSurfaceColor,
                    shape: CircleBorder(
                      side: BorderSide(color: context.hairlineBorderColor),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: canRead ? onDownload : null,
                      child: Center(
                        child: Icon(
                          Icons.download_rounded,
                          size: 20,
                          color: canRead
                              ? context.primaryTextColor
                              : context.disabledTextColor,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
