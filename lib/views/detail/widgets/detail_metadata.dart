import 'package:flutter/material.dart';

import '../../../foundation/tag_translator.dart';
import '../../../theme/app_radius.dart';
import '../../../theme/app_spacing.dart';
import '../../../theme/app_theme_context.dart';
import '../../../theme/app_typography.dart';

class DetailMetadata extends StatelessWidget {
  const DetailMetadata({
    super.key,
    required this.authors,
    required this.categories,
    required this.labels,
    required this.viewCount,
    required this.likeCount,
    required this.commentCount,
    required this.chapterCount,
    required this.jmNumber,
    required this.onAuthorTap,
    required this.onCategoryTap,
    required this.onLabelTap,
    this.onJmNumberTap,
    this.showStats = true,
    this.showChips = true,
  });

  final List<String> authors;
  final List<String> categories;
  final List<String> labels;
  final int? viewCount;
  final int? likeCount;
  final int? commentCount;
  final int chapterCount;
  final String? jmNumber;
  final ValueChanged<String> onAuthorTap;
  final ValueChanged<String> onCategoryTap;
  final ValueChanged<String> onLabelTap;
  final VoidCallback? onJmNumberTap;
  final bool showStats;
  final bool showChips;

  @override
  Widget build(BuildContext context) {
    final metrics = <({IconData icon, String label, String value})>[
      if (viewCount != null)
        (
          icon: Icons.visibility_outlined,
          label: '阅读',
          value: _formatCount(viewCount),
        ),
      if (likeCount != null)
        (
          icon: Icons.favorite_border_rounded,
          label: '喜欢',
          value: _formatCount(likeCount),
        ),
      if (commentCount != null)
        (
          icon: Icons.chat_bubble_outline_rounded,
          label: '评论',
          value: _formatCount(commentCount),
        ),
      (
        icon: Icons.menu_book_outlined,
        label: '章节',
        value: chapterCount.toString(),
      ),
    ];

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showStats) ...[
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.xs,
                vertical: AppSpacing.sm,
              ),
              decoration: BoxDecoration(
                color: context.semanticColors.surfaceMuted,
                borderRadius: AppRadius.brCard,
                border: Border.all(color: context.hairlineBorderColor),
              ),
              child: Row(
                children: [
                  for (var i = 0; i < metrics.length; i++) ...[
                    Expanded(
                      child: _Metric(
                        icon: metrics[i].icon,
                        label: metrics[i].label,
                        value: metrics[i].value,
                      ),
                    ),
                    if (i != metrics.length - 1)
                      Container(
                        width: 1,
                        height: 24,
                        color: context.hairlineBorderColor,
                      ),
                  ],
                ],
              ),
            ),
            if (jmNumber != null && jmNumber!.trim().isNotEmpty) ...[
              const SizedBox(height: AppSpacing.sm),
              Align(
                alignment: Alignment.centerLeft,
                child: _MetadataChip(
                  key: ValueKey<String>('detail-metadata-jm-$jmNumber'),
                  semanticsLabel: '复制车号 JM$jmNumber',
                  label: 'JM$jmNumber',
                  icon: Icons.copy_rounded,
                  onTap: onJmNumberTap,
                ),
              ),
            ],
          ],
          if (showChips) ...[
            if (authors.isNotEmpty) ...[
              if (showStats) const SizedBox(height: AppSpacing.md),
              _MetadataGroup(
                title: '作者',
                values: authors,
                keyPrefix: 'author',
                semanticsPrefix: '搜索作者',
                onTap: onAuthorTap,
              ),
            ],
            if (categories.isNotEmpty) ...[
              if (showStats || authors.isNotEmpty)
                const SizedBox(height: AppSpacing.sm),
              _MetadataGroup(
                title: '分类',
                values: categories,
                keyPrefix: 'category',
                semanticsPrefix: '打开分类',
                translateValues: true,
                onTap: onCategoryTap,
              ),
            ],
            if (labels.isNotEmpty) ...[
              if (showStats || authors.isNotEmpty || categories.isNotEmpty)
                const SizedBox(height: AppSpacing.sm),
              _MetadataGroup(
                title: '标签',
                values: labels,
                keyPrefix: 'label',
                semanticsPrefix: '搜索标签',
                translateValues: true,
                onTap: onLabelTap,
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxs),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTypography.section(context).copyWith(
              fontSize: 14,
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 2),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13, color: context.secondaryTextColor),
              const SizedBox(width: 3),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.meta(context).copyWith(
                    fontSize: 11.5,
                    color: context.secondaryTextColor,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MetadataGroup extends StatelessWidget {
  const _MetadataGroup({
    required this.title,
    required this.values,
    required this.keyPrefix,
    required this.semanticsPrefix,
    required this.onTap,
    this.translateValues = false,
  });

  final String title;
  final List<String> values;
  final String keyPrefix;
  final String semanticsPrefix;
  final ValueChanged<String> onTap;
  final bool translateValues;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 42,
          child: Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(title, style: AppTypography.cardMeta(context)),
          ),
        ),
        Expanded(
          child: Wrap(
            spacing: AppSpacing.xs,
            runSpacing: AppSpacing.xs,
            children: [
              for (final value in values)
                Builder(
                  builder: (context) {
                    final display = translateValues
                        ? TagTranslator.instance.translateTag(value)
                        : value;
                    return _MetadataChip(
                      key: ValueKey<String>('detail-metadata-$keyPrefix-$value'),
                      semanticsLabel: '$semanticsPrefix $display',
                      label: display,
                      onTap: () => onTap(value),
                    );
                  },
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MetadataChip extends StatelessWidget {
  const _MetadataChip({
    super.key,
    required this.semanticsLabel,
    required this.label,
    required this.onTap,
    this.icon,
  });

  final String semanticsLabel;
  final String label;
  final VoidCallback? onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: onTap != null,
      label: semanticsLabel,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Material(
          color: context.semanticColors.surfaceMuted,
          shape: RoundedRectangleBorder(
            borderRadius: AppRadius.pill(44),
            side: BorderSide(color: context.hairlineBorderColor),
          ),
          child: InkWell(
            onTap: onTap,
            borderRadius: AppRadius.pill(44),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) ...[
                    Icon(icon, size: 16, color: context.secondaryTextColor),
                    const SizedBox(width: AppSpacing.xs),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.meta(context),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String _formatCount(int? value) {
  if (value == null) return '0';
  if (value >= 100000000) {
    return '${(value / 100000000).toStringAsFixed(1)}亿';
  }
  if (value >= 10000) return '${(value / 10000).toStringAsFixed(1)}万';
  return value.toString();
}
