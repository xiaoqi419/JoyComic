/// 通用骨架加载组件。
///
/// 使用 `skeletonizer` 为列表/首页/分类/收藏/搜索等加载态提供统一微光骨架效果。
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
    this.shrinkWrap = false,
    this.padding,
  });

  final int crossAxisCount;
  final int itemCount;
  final double childAspectRatio;
  final bool shrinkWrap;
  final EdgeInsetsGeometry? padding;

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
        shrinkWrap: shrinkWrap,
        padding:
            padding ??
            const EdgeInsets.symmetric(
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

class LoadingListSkeleton extends StatelessWidget {
  const LoadingListSkeleton({
    super.key,
    this.itemCount = 6,
    this.shrinkWrap = false,
    this.padding,
  });

  final int itemCount;
  final bool shrinkWrap;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final colors = context.semanticColors;
    return Skeletonizer(
      enabled: true,
      effect: ShimmerEffect(
        baseColor: colors.shimmerBase,
        highlightColor: colors.shimmerHighlight,
      ),
      child: ListView.separated(
        shrinkWrap: shrinkWrap,
        physics: const NeverScrollableScrollPhysics(),
        padding:
            padding ??
            const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm,
            ),
        itemCount: itemCount,
        separatorBuilder: (_, __) => Divider(
          height: 1,
          thickness: 0.6,
          color: context.hairlineBorderColor,
        ),
        itemBuilder: (_, __) => const _SkeletonListRow(),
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

class _SkeletonListRow extends StatelessWidget {
  const _SkeletonListRow();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: AppRadius.brMd,
            child: Container(
              width: 56,
              height: 76,
              color: context.elevatedSurfaceColor,
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Loading favorite comic title line',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.cardTitle(context),
                ),
                const SizedBox(height: 6),
                Text(
                  'Source · Author name',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.cardMeta(context),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
