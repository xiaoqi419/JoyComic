/// Featured home carousel powered by `carousel_slider`.
library;

import 'package:carousel_slider/carousel_slider.dart';
import 'package:flutter/material.dart';
import 'package:joycomic/theme/app_theme_context.dart';
import 'package:smooth_page_indicator/smooth_page_indicator.dart';

import '../../../theme/app_gradients.dart';
import '../../../theme/app_radius.dart';
import '../../../theme/app_shadows.dart';
import '../../../theme/app_spacing.dart';
import '../../../theme/app_typography.dart';
import '../../common/widgets/comic_cover.dart';

class FeaturedCarousel extends StatefulWidget {
  const FeaturedCarousel({
    super.key,
    required this.items,
    this.onTap,
    this.autoPlay = true,
  });

  final List<FeaturedItem> items;
  final void Function(FeaturedItem item)? onTap;
  final bool autoPlay;

  @override
  State<FeaturedCarousel> createState() => _FeaturedCarouselState();
}

class _FeaturedCarouselState extends State<FeaturedCarousel> {
  final CarouselSliderController _controller = CarouselSliderController();
  int _currentPage = 0;

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();
    final disableMotion = MediaQuery.disableAnimationsOf(context);
    final dotCount = widget.items.length.clamp(0, 8);
    final activeDot = _currentPage.clamp(0, dotCount > 0 ? dotCount - 1 : 0);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        CarouselSlider.builder(
          carouselController: _controller,
          itemCount: widget.items.length,
          options: CarouselOptions(
            height: 220,
            viewportFraction: 0.90,
            enlargeCenterPage: true,
            enlargeFactor: 0.12,
            enableInfiniteScroll: widget.items.length > 1,
            autoPlay: widget.autoPlay && widget.items.length > 1 && !disableMotion,
            autoPlayInterval: const Duration(seconds: 5),
            onPageChanged: (index, _) {
              if (mounted) setState(() => _currentPage = index);
            },
          ),
          itemBuilder: (_, index, _) {
            final item = widget.items[index];
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: _FeaturedCard(
                item: item,
                onTap: widget.onTap == null ? null : () => widget.onTap!(item),
              ),
            );
          },
        ),
        if (dotCount > 1) ...[
          const SizedBox(height: AppSpacing.sm),
          AnimatedSmoothIndicator(
            activeIndex: activeDot,
            count: dotCount,
            effect: ExpandingDotsEffect(
              dotHeight: 6,
              dotWidth: 6,
              expansionFactor: 2.8,
              spacing: 6,
              activeDotColor: context.colorScheme.primary,
              dotColor: context.borderColor,
            ),
            onDotClicked: (index) => _controller.animateToPage(index),
          ),
        ],
      ],
    );
  }
}

class FeaturedItem {
  const FeaturedItem({
    required this.id,
    required this.title,
    required this.coverUrl,
    this.tag,
    this.badge,
    this.sourceKey,
    this.headers,
  });

  final String id;
  final String title;
  final String coverUrl;
  final String? tag;
  final String? badge;
  final String? sourceKey;
  final Map<String, dynamic>? headers;
}

class _FeaturedCard extends StatelessWidget {
  const _FeaturedCard({required this.item, required this.onTap});

  final FeaturedItem item;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        borderRadius: AppRadius.brXl,
        boxShadow: AppShadows.coverElevation,
      ),
      child: Material(
        color: context.elevatedSurfaceColor,
        borderRadius: AppRadius.brXl,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: AppRadius.brXl,
              border: Border.all(color: context.hairlineBorderColor),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (item.coverUrl.isNotEmpty)
                  Image(
                    image: ResizeImage.resizeIfNeeded(
                      480,
                      null,
                      resolveCoverImageProvider(
                        url: item.coverUrl,
                        configOrHeaders: item.headers,
                      ),
                    ),
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    frameBuilder: (context, child, frame, sync) {
                      if (sync || frame != null) return child;
                      return ColoredBox(color: context.elevatedSurfaceColor);
                    },
                    errorBuilder: (_, __, ___) => _fallback(context),
                  )
                else
                  _fallback(context),
                Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: AppGradients.imageScrimBottom(
                          context.semanticColors,
                        ),
                      ),
                    ),
                  ),
                ),
                if (item.badge != null || item.sourceKey != null)
                  Positioned(
                    top: AppSpacing.sm,
                    left: AppSpacing.sm,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: context.semanticColors.imageScrimSoft,
                        borderRadius: AppRadius.pill(20),
                      ),
                      child: Text(
                        item.badge ?? _sourceLabel(item.sourceKey!),
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: context.onImageColor,
                          letterSpacing: 0.3,
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  left: AppSpacing.md,
                  right: AppSpacing.md,
                  bottom: AppSpacing.md,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (item.tag?.isNotEmpty == true)
                        Text(
                          item.tag!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            color: context.onImageColor.withValues(alpha: 0.86),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      const SizedBox(height: 4),
                      Text(
                        item.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.hero(
                          context,
                        ).copyWith(color: context.onImageColor),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _fallback(BuildContext context) {
    return Container(
      color: context.elevatedSurfaceColor,
      alignment: Alignment.center,
      child: Icon(
        Icons.image_not_supported_outlined,
        color: context.secondaryTextColor,
      ),
    );
  }

  String _sourceLabel(String sourceKey) => switch (sourceKey) {
    'jm' => 'JM',
    'picacg' => 'Pica',
    _ => sourceKey,
  };
}
