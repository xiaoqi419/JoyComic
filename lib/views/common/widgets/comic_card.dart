/// 通用漫画卡片组件，三形态复用：
/// - [ComicCard.poster]：竖版海报 3:4，列表页网格 + 详情页相关推荐横滑用
/// - [ComicCard.horizontal]：横向卡片（封面 + 标题 + 元数据），首页/探索横滑用
/// - [ComicCard.grid]：带角标的网格卡（章节卡 / 收藏卡等扩展用）
///
/// 文字统一用 [AppTypography]，遵循 iOS 26 原生画廊的极细发丝边框与中性浮影。
library;

import 'package:flutter/material.dart';
import 'package:joycomic/theme/app_theme_context.dart';

import '../../../theme/app_radius.dart';
import '../../../theme/app_shadows.dart';
import '../../../theme/app_spacing.dart';
import '../../../theme/app_typography.dart';
import '../../../theme/widgets/tactile_press.dart';
import 'comic_cover.dart';

class ComicCard extends StatelessWidget {
  const ComicCard.poster({
    super.key,
    required this.title,
    required this.coverUrl,
    this.subtitle,
    this.rating,
    this.width = _kPosterWidth,
    this.headers,
    this.onTap,
    this.sourceKey,
    this.titleMaxLines = 1,
  }) : _layout = _Layout.poster,
       badge = null,
       tags = null;

  const ComicCard.horizontal({
    super.key,
    required this.title,
    required this.coverUrl,
    this.subtitle,
    this.tags,
    this.rating,
    this.width = _kHorzWidth,
    this.headers,
    this.onTap,
    this.sourceKey,
  }) : _layout = _Layout.horizontal,
       badge = null,
       titleMaxLines = 1;

  /// 带角标的网格卡（章节卡 / 收藏卡等扩展用）。
  const ComicCard.grid({
    super.key,
    required this.title,
    required this.coverUrl,
    this.subtitle,
    this.rating,
    this.badge,
    this.width = _kPosterWidth,
    this.headers,
    this.onTap,
    this.sourceKey,
  }) : _layout = _Layout.grid,
       tags = null,
       titleMaxLines = 1;

  final String title;
  final String? coverUrl;
  final String? subtitle;
  final List<String>? tags;
  final double? rating;
  final Widget? badge; // 右上角角标（NEW / 收藏星 等）
  final double width;
  final Map<String, dynamic>? headers;
  final VoidCallback? onTap;
  final String? sourceKey;

  /// Poster-only title line count. Detail recommendations use 2.
  final int titleMaxLines;
  final _Layout _layout;

  static const double _kPosterWidth = 132;
  static const double _kHorzWidth = 260;

  @override
  Widget build(BuildContext context) {
    switch (_layout) {
      case _Layout.poster:
        return _Poster(
          title: title,
          coverUrl: coverUrl,
          subtitle: subtitle,
          rating: rating,
          width: width,
          headers: headers,
          onTap: onTap,
          sourceKey: sourceKey,
          titleMaxLines: titleMaxLines,
        );
      case _Layout.horizontal:
        return _Horizontal(
          title: title,
          coverUrl: coverUrl,
          subtitle: subtitle,
          tags: tags,
          rating: rating,
          width: width,
          headers: headers,
          onTap: onTap,
          sourceKey: sourceKey,
        );
      case _Layout.grid:
        return _Grid(
          title: title,
          coverUrl: coverUrl,
          subtitle: subtitle,
          rating: rating,
          badge: badge,
          width: width,
          headers: headers,
          onTap: onTap,
          sourceKey: sourceKey,
        );
    }
  }
}

enum _Layout { poster, horizontal, grid }

// ============================ 竖版海报 ============================

class _Poster extends StatelessWidget {
  const _Poster({
    required this.title,
    required this.coverUrl,
    required this.subtitle,
    required this.rating,
    required this.width,
    required this.headers,
    required this.onTap,
    required this.sourceKey,
    required this.titleMaxLines,
  });

  final String title;
  final String? coverUrl;
  final String? subtitle;
  final double? rating;
  final double width;
  final Map<String, dynamic>? headers;
  final VoidCallback? onTap;
  final String? sourceKey;
  final int titleMaxLines;

  @override
  Widget build(BuildContext context) {
    final lines = titleMaxLines.clamp(1, 3);
    // Fixed title slot so mixed one/two-line titles keep a stable card height.
    final titleSlotHeight = lines == 1 ? 18.0 : 36.0;
    return TactilePress(
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.brMd,
        child: SizedBox(
          width: width,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Stack(
                children: [
                  ComicCover(url: coverUrl, width: width, headers: headers),
                  if (sourceKey != null)
                    Positioned(
                      left: 6,
                      top: 6,
                      child: _SourceBadge(sourceKey: sourceKey!),
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              SizedBox(
                height: titleSlotHeight,
                child: Text(
                  title,
                  maxLines: lines,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.cardTitle(context),
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.cardMeta(context),
                ),
              ] else if (rating != null) ...[
                const SizedBox(height: 2),
                Row(
                  children: [
                    Icon(
                      Icons.star_rounded,
                      size: 13,
                      color: context.ratingColor,
                    ),
                    const SizedBox(width: 2),
                    Text(
                      rating!.toStringAsFixed(1),
                      style: AppTypography.cardMeta(context).copyWith(
                        color: context.ratingColor,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ============================ 横向卡 ============================

class _Horizontal extends StatelessWidget {
  const _Horizontal({
    required this.title,
    required this.coverUrl,
    required this.subtitle,
    required this.tags,
    required this.rating,
    required this.width,
    required this.headers,
    required this.onTap,
    required this.sourceKey,
  });

  final String title;
  final String? coverUrl;
  final String? subtitle;
  final List<String>? tags;
  final double? rating;
  final double width;
  final Map<String, dynamic>? headers;
  final VoidCallback? onTap;
  final String? sourceKey;

  @override
  Widget build(BuildContext context) {
    return TactilePress(
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.brCard,
        child: Container(
          width: width,
          decoration: BoxDecoration(
            color: context.surfaceColor,
            borderRadius: AppRadius.brCard,
            border: Border.all(color: context.hairlineBorderColor),
            boxShadow: AppShadows.card,
          ),
          clipBehavior: Clip.antiAlias,
          child: Row(
            children: [
              Stack(
                children: [
                  ComicCover(
                    url: coverUrl,
                    width: 92,
                    aspectRatio: 3 / 4,
                    radius: 0,
                    elevation: false,
                    border: false,
                    headers: headers,
                  ),
                  if (sourceKey != null)
                    Positioned(
                      left: 6,
                      top: 6,
                      child: _SourceBadge(sourceKey: sourceKey!),
                    ),
                ],
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.sm),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.cardTitle(context),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.cardMeta(context),
                        ),
                      ],
                      if (tags?.isNotEmpty == true) ...[
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 4,
                          runSpacing: 4,
                          children: tags!
                              .take(3)
                              .map((tag) => _miniTag(context, tag))
                              .toList(),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _miniTag(BuildContext context, String t) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: context.colorScheme.primary.withValues(alpha: 0.12),
      borderRadius: AppRadius.brSm,
    ),
    child: Text(
      t,
      style: TextStyle(
        fontSize: 10,
        color: context.colorScheme.primary,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

// ============================ 网格卡（带角标） ============================

class _Grid extends StatelessWidget {
  const _Grid({
    required this.title,
    required this.coverUrl,
    required this.subtitle,
    required this.rating,
    required this.badge,
    required this.width,
    required this.headers,
    required this.onTap,
    required this.sourceKey,
  });

  final String title;
  final String? coverUrl;
  final String? subtitle;
  final double? rating;
  final Widget? badge;
  final double width;
  final Map<String, dynamic>? headers;
  final VoidCallback? onTap;
  final String? sourceKey;

  @override
  Widget build(BuildContext context) {
    return TactilePress(
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.brMd,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                ComicCover(url: coverUrl, width: width, headers: headers),
                if (sourceKey != null)
                  Positioned(
                    left: 6,
                    top: 6,
                    child: _SourceBadge(sourceKey: sourceKey!),
                  ),
                if (badge != null) Positioned(top: 8, right: 8, child: badge!),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTypography.chapterName(context),
            ),
          ],
        ),
      ),
    );
  }
}

/// 源标识徽标（左上角半透明微胶囊）。
class _SourceBadge extends StatelessWidget {
  const _SourceBadge({required this.sourceKey});
  final String sourceKey;

  @override
  Widget build(BuildContext context) {
    final label = sourceKey == 'jm'
        ? 'JM'
        : (sourceKey == 'picacg' ? 'Pica' : sourceKey.toUpperCase());
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: context.semanticColors.imageScrimSoft,
        borderRadius: AppRadius.pill(16),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: context.onImageColor,
          fontSize: 9,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.4,
        ),
      ),
    );
  }
}
