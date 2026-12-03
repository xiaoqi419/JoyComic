/// 通用骨架加载网格。
///
/// 使用 `skeletonizer` 为列表/首页/搜索结果等加载态提供统一微光骨架效果。
library;

import 'package:flutter/material.dart';
import 'package:joycomic/theme/app_theme_context.dart';
import 'package:skeletonizer/skeletonizer.dart';

import '../../../theme/app_radius.dart';
import '../../../theme/app_spacing.dart';
import '../../../theme/app_typography.dart';

class LoadingGrid extends StatelessWidget {
  const LoadingGrid({
    super.key,
    this.crossAxisCount = 3,
    this.itemCount = 9,
    this.childAspectRatio = 0.55,
  });

  final int crossAxisCount;
  final int itemCount;
  final double childAspectRatio;

  @override
  Widget build(BuildContext context) {
    final colors = context.semanticColors;
    return Skeletonizer(
      enabled: true,
      effect: ShimmerEffect(
        baseColor: colors.shimmerBase,
        highlightColor: colors.shimmerHighlight,
      ),
      child: GridView.builder(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: crossAxisCount,
          mainAxisSpacing: AppSpacing.md,
          crossAxisSpacing: AppSpacing.sm,
          childAspectRatio: childAspectRatio,
        ),
        itemCount: itemCount,
        itemBuilder: (_, __) => const _SkeletonCard(),
      ),
    );
  }
}

class _SkeletonCard extends StatelessWidget {
  const _SkeletonCard();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: AppRadius.brCover,
            child: Container(color: context.elevatedSurfaceColor),
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          'Loading comic title',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTypography.cardTitle(context),
        ),
        const SizedBox(height: 2),
        Text(
          'Author',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTypography.cardMeta(context),
        ),
      ],
    );
  }
}
