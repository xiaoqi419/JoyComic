/// 相关推荐组件（Recommendation Carousel）。
///
/// - 顶部栏："相关推荐" + 右"换一换"
/// - 下方横向滑动卡片流；无数据时整块隐藏
library;

import 'package:flutter/material.dart';
import 'package:joycomic/theme/app_theme_context.dart';

import '../../../theme/app_spacing.dart';
import '../../../theme/app_typography.dart';
import '../../common/widgets/comic_card.dart';
import '../../common/widgets/comic_cover.dart';

class RecommendationCarousel extends StatelessWidget {
  const RecommendationCarousel({
    super.key,
    required this.items,
    this.onRefresh,
    this.onSelect,
    this.coverHeaders,
    this.coverHeadersBuilder,
    this.gridLayout = false,
  });

  final List<RecommendItem> items;
  final VoidCallback? onRefresh;
  final void Function(RecommendItem item)? onSelect;
  final Map<String, dynamic>? coverHeaders;
  final Map<String, dynamic>? Function(String coverUrl)? coverHeadersBuilder;
  final bool gridLayout;

  Map<String, dynamic>? _headersForItem(String? coverUrl) {
    if (coverHeadersBuilder != null) {
      final clean = coverUrl?.trim() ?? '';
      if (clean.isEmpty) return null;
      return coverHeadersBuilder!(clean);
    }
    return extractCoverHttpHeaders(coverHeaders);
  }

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();

    final accent = context.colorScheme.primary;
    final motionDisabled = MediaQuery.disableAnimationsOf(context);
    final batchKey = ValueKey<String>(items.map((item) => item.id).join('|'));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
          child: Row(
            children: [
              Text('相关推荐', style: AppTypography.section(context)),
              const Spacer(),
              if (onRefresh != null)
                InkWell(
                  onTap: onRefresh,
                  borderRadius: BorderRadius.circular(20),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: context.semanticColors.surfaceMuted,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: context.hairlineBorderColor),
                    ),
                    child: Row(
                      children: [
                        Text(
                          '换一换',
                          style: AppTypography.sectionAction(
                            context,
                          ).copyWith(color: accent, fontSize: 12.5),
                        ),
                        const SizedBox(width: 3),
                        Icon(Icons.refresh_rounded, size: 15, color: accent),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        AnimatedSwitcher(
          duration: motionDisabled
              ? Duration.zero
              : const Duration(milliseconds: 220),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0.04, 0),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          ),
          child: gridLayout
              ? Padding(
                  key: batchKey,
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      const columns = 3;
                      final cardWidth =
                          ((constraints.maxWidth -
                                      AppSpacing.sm * (columns - 1)) /
                                  columns)
                              .floorToDouble();
                      return Wrap(
                        spacing: AppSpacing.sm,
                        runSpacing: AppSpacing.md,
                        children: [
                          for (final item in items)
                            ComicCard.poster(
                              title: item.title,
                              coverUrl: item.cover,
                              subtitle: item.author,
                              rating: item.rating,
                              width: cardWidth,
                              headers: _headersForItem(item.cover),
                              titleMaxLines: 2,
                              onTap: onSelect == null
                                  ? null
                                  : () => onSelect!(item),
                            ),
                        ],
                      );
                    },
                  ),
                )
              : SizedBox(
                  key: batchKey,
                  // Cover (176) + gap + two-line title slot + optional subtitle.
                  height: 250,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                    ),
                    itemCount: items.length,
                    separatorBuilder: (_, __) =>
                        const SizedBox(width: AppSpacing.sm),
                    itemBuilder: (context, index) {
                      final item = items[index];
                      return ComicCard.poster(
                        title: item.title,
                        coverUrl: item.cover,
                        subtitle: item.author,
                        rating: item.rating,
                        width: 132,
                        headers: _headersForItem(item.cover),
                        titleMaxLines: 2,
                        onTap: onSelect == null ? null : () => onSelect!(item),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }
}

class RecommendItem {
  const RecommendItem({
    required this.id,
    required this.title,
    required this.cover,
    this.author,
    this.rating,
    this.sourceKey,
  });
  final String id;
  final String title;
  final String? cover;
  final String? author;
  final double? rating;
  final String? sourceKey;
}
