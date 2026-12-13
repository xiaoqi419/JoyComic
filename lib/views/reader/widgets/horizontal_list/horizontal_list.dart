/// 横向翻页模式（PhotoViewGallery 单页/双页）。
///
/// 使用 [PhotoViewGallery] 实现单页或双页翻页阅读模式。
/// 双页模式将图片两两分组（经 [ReaderProvider.multiPageImages]）后
/// 以 [Row] 并排渲染，RTL 模式自动反转图片顺序。
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:joycomic/theme/app_theme_context.dart';
import 'package:flutter/services.dart';
import 'package:photo_view/photo_view.dart';
import 'package:photo_view/photo_view_gallery.dart';

import '../../../../foundation/reader_config.dart';
import '../../providers/list_state_provider.dart';
import '../../providers/reader_provider.dart';
import '../../state/read_mode.dart';
import '../../utils/reader_utils.dart';
import '../reader_image.dart' as img_widget;

/// 横向翻页模式。
class HorizontalList extends StatefulWidget {
  const HorizontalList({super.key});

  @override
  State<HorizontalList> createState() => _HorizontalListState();
}

class _HorizontalListState extends State<HorizontalList> {
  /// 当前章节 ID，用于图片缓存清理。
  String get cid => context.reader.id;

  void jumpToPage() {
    final initialIndex = context.reader.pageNo;
    context.reader.pageController.jumpToPage(initialIndex);
    _onPageChanged(initialIndex);
  }

  late TapDownDetails _tapDetails;

  // ============================ 点击翻页 ============================

  void _handleTap() {
    final conf = ReaderConf.instance;

    if (!conf.enableGesture) {
      context.reader.openOrCloseToolbar();
      return;
    }

    final width = context.width;
    final centerFraction = conf.horizontalCenterFraction;
    final leftFraction = (1 - centerFraction) / 2;
    final leftWidth = width * leftFraction;
    final centerWidth = width * centerFraction;
    final dx = _tapDetails.localPosition.dx;
    final isReverse = context.reader.readMode.isReverse;

    if (dx < leftWidth) {
      context.reader.pageTurnForHorizontal(isReverse);
    } else if (dx < (leftWidth + centerWidth)) {
      context.reader.openOrCloseToolbar();
    } else {
      context.reader.pageTurnForHorizontal(!isReverse);
    }
  }

  void _handleLockTap() {
    final conf = ReaderConf.instance;
    if (!conf.enableGesture) return;

    final width = context.width;
    final halfWidth = width / 2;
    final dx = _tapDetails.localPosition.dx;
    final isReverse = context.reader.readMode.isReverse;

    if (dx < halfWidth) {
      context.reader.pageTurnForHorizontal(isReverse);
    } else {
      context.reader.pageTurnForHorizontal(!isReverse);
    }
  }

  // ============================ 鼠标滚轮 ============================

  bool _scrollLock = false;

  void _handleScroll(PointerScrollEvent event) {
    if (_scrollLock) return;
    _scrollLock = true;

    if (event.scrollDelta.dy > 0) {
      context.reader.pageTurnForHorizontal();
    } else if (event.scrollDelta.dy < 0) {
      context.reader.pageTurnForHorizontal(false);
    }

    Future.delayed(const Duration(milliseconds: 200), () {
      _scrollLock = false;
    });
  }

  // ============================ 模式切换页码跳转 ============================

  bool? _lastIsDoublePage;

  // ============================ 构建 ============================

  @override
  Widget build(BuildContext context) {
    final pageCount = context.selector((p) => p.pageCount);
    final images = context.selector((p) => p.images);
    final multiPageImages = context.selector((p) => p.multiPageImages);
    final readMode = context.selector((p) => p.readMode);

    // 仅在单页 / 双页模式切换时做一次页码跳转
    if (_lastIsDoublePage != readMode.isDoublePage) {
      _lastIsDoublePage = readMode.isDoublePage;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        jumpToPage();
      });
    }

    return GestureDetector(
      onTapDown: (details) => _tapDetails = details,
      onTap: () {
        context.stateReader.lockMenu ? _handleLockTap() : _handleTap();
      },
      child: Listener(
        onPointerSignal: (event) {
          if (HardwareKeyboard.instance.isControlPressed) return;
          if (event is PointerScrollEvent) _handleScroll(event);
        },
        child: LayoutBuilder(
          builder: (context, constraints) {
            final dpr = MediaQuery.devicePixelRatioOf(context);
            final singleCacheWidth = computeImageCacheWidth(
              layoutWidth: constraints.maxWidth,
              devicePixelRatio: dpr,
            );
            final doubleCacheWidth = computeImageCacheWidth(
              layoutWidth: constraints.maxWidth / 2,
              devicePixelRatio: dpr,
            );
            final cacheWidth = readMode.isDoublePage
                ? doubleCacheWidth
                : singleCacheWidth;
            context.reader.updatePreloadCacheWidth(cacheWidth);

            final traceId = context.reader.traceId;
            // 构建 PhotoViewGallery 页面选项列表
            final pageOptions = List.generate(pageCount, (index) {
              if (!readMode.isDoublePage) {
                return _buildSinglePageOptions(
                  images[index],
                  singleCacheWidth,
                  imageIndex: index,
                  traceId: traceId,
                );
              }
              // Double-page gallery index maps to absolute image base index.
              final baseIndex = toCorrectSinglePageNo(index, 2);
              return _buildDoublePageOptions(
                multiPageImages[index],
                readMode,
                doubleCacheWidth,
                constraints,
                baseIndex: baseIndex,
                traceId: traceId,
              );
            });

            return PhotoViewGallery(
              backgroundDecoration: BoxDecoration(
                color: context.semanticColors.readerCanvas,
              ),
              scrollPhysics: const BouncingScrollPhysics(),
              pageController: context.reader.pageController,
              onPageChanged: _onPageChanged,
              reverse: readMode.isReverse,
              pageOptions: pageOptions,
              loadingBuilder: (context, event) {
                final bytes = event?.cumulativeBytesLoaded ?? 0;
                double? value;
                final total = event?.expectedTotalBytes;
                if (total != null && total > 0) {
                  value = (bytes / total).clamp(0.0, 1.0);
                }
                // High-contrast spinner on black canvas.
                return ColoredBox(
                  color: context.semanticColors.readerCanvas,
                  child: Center(
                    child: SizedBox(
                      width: 28,
                      height: 28,
                      child: CircularProgressIndicator(
                        value: value,
                        strokeWidth: 3,
                        color: context.semanticColors.readerControlForeground,
                        strokeCap: StrokeCap.round,
                      ),
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }

  // ============================ 单页选项 ============================

  PhotoViewGalleryPageOptions _buildSinglePageOptions(
    ReaderImage item,
    int cacheWidth, {
    required int imageIndex,
    String? traceId,
  }) {
    return PhotoViewGalleryPageOptions.customChild(
      minScale: PhotoViewComputedScale.contained * 1.0,
      maxScale: PhotoViewComputedScale.covered * 4.0,
      child: img_widget.ReaderImage(
        key: ValueKey(item.cacheKey),
        url: item.url,
        cacheKey: item.cacheKey,
        headers: item.headers,
        fallbackUrls: item.fallbackUrls,
        bytesTransformer: item.bytesTransformer,
        cacheWidth: cacheWidth,
        traceId: traceId,
        imageIndex: imageIndex,
        fit: BoxFit.contain,
      ),
    );
  }

  // ============================ 双页选项 ============================
  PhotoViewGalleryPageOptions _buildDoublePageOptions(
    List<ReaderImage> items,
    ReadMode readMode,
    int cacheWidth,
    BoxConstraints constraints, {
    required int baseIndex,
    String? traceId,
  }) {
    return PhotoViewGalleryPageOptions.customChild(
      childSize: Size(constraints.maxWidth, constraints.maxHeight) * 2,
      minScale: PhotoViewComputedScale.contained * 1.0,
      maxScale: PhotoViewComputedScale.covered * 10.0,
      child: _buildPageImagesRow(
        items,
        readMode.isReverse,
        cacheWidth,
        baseIndex: baseIndex,
        traceId: traceId,
      ),
    );
  }

  Widget _buildPageImagesRow(
    List<ReaderImage> items,
    bool isReverse,
    int cacheWidth, {
    required int baseIndex,
    String? traceId,
  }) {
    // Keep absolute gallery indexes even when RTL reverses visual order.
    final indexed = <(int, ReaderImage)>[
      for (var i = 0; i < items.length; i++) (baseIndex + i, items[i]),
    ];
    final ordered = isReverse ? indexed.reversed.toList() : indexed;
    return Row(
      children: [
        for (var visualSlot = 0; visualSlot < ordered.length; visualSlot++)
          Expanded(
            child: img_widget.ReaderImage(
              key: ValueKey(ordered[visualSlot].$2.cacheKey),
              url: ordered[visualSlot].$2.url,
              cacheKey: ordered[visualSlot].$2.cacheKey,
              headers: ordered[visualSlot].$2.headers,
              fallbackUrls: ordered[visualSlot].$2.fallbackUrls,
              bytesTransformer: ordered[visualSlot].$2.bytesTransformer,
              cacheWidth: cacheWidth,
              traceId: traceId,
              imageIndex: ordered[visualSlot].$1,
              alignment: ordered.length == 1
                  ? Alignment.center
                  : (visualSlot == 0
                        ? Alignment.centerRight
                        : Alignment.centerLeft),
            ),
          ),
      ],
    );
  }

  // ============================ 缓存清理 ============================

  // ============================ 页面变化 ============================

  void _onPageChanged(int index) {
    final isDoublePage = context.reader.readMode.isDoublePage;
    final i = isDoublePage ? toCorrectSinglePageNo(index, 2) : index;

    context.reader.onPageNoChanged(i);
  }
}
