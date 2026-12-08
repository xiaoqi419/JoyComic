/// Reader top control overlay — translucent frosted glass bar.
library;

import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:joycomic/theme/app_theme_context.dart';

import '../../../database/image_favorites_helper.dart';
import '../../../theme/app_gradients.dart';
import '../../../theme/app_spacing.dart';
import '../providers/reader_provider.dart' hide ReaderImage;
import '../utils/reader_utils.dart';

class ReaderAppBar extends StatelessWidget {
  const ReaderAppBar({super.key, this.imageFavoritesHelper});

  final ImageFavoritesHelper? imageFavoritesHelper;

  @override
  Widget build(BuildContext context) {
    final showToolbar = context.selector((p) => p.showToolbar);
    final pageNo = context.selector((p) => p.pageNo);
    final pageCount = context.selector((p) => p.pageCount);
    final foreground = context.semanticColors.readerControlForeground;
    final scrim = context.semanticColors.readerScrimStrong;

    // 沉浸式：工具栏收起时不占位；点屏幕中间可再打开。
    if (!showToolbar) {
      return const SizedBox.shrink();
    }

    return AnimatedPositioned(
      duration: const Duration(milliseconds: 220),
      top: 0,
      left: 0,
      right: 0,
      child: ClipRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Container(
            key: const Key('reader-top-scrim'),
            padding: EdgeInsets.fromLTRB(
              AppSpacing.xs,
              context.top + 4,
              AppSpacing.xs,
              6,
            ),
            decoration: BoxDecoration(
              gradient: AppGradients.readerScrimTop(context.semanticColors),
              color: scrim.withValues(alpha: 0.48),
              border: Border(
                bottom: BorderSide(
                  color: foreground.withValues(alpha: 0.12),
                  width: 0.5,
                ),
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: foreground.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: IconButton(
                    padding: EdgeInsets.zero,
                    icon: Icon(
                      Icons.arrow_back_ios_new_rounded,
                      key: const Key('reader-back-icon'),
                      color: foreground,
                      size: 18,
                    ),
                    onPressed: () {
                      context.reader.stopPageTurn();
                      context.pop();
                    },
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        context.reader.title,
                        style: TextStyle(
                          color: foreground,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 1),
                      Text(
                        '${getTextBeforeNewLine(context.reader.chapter.name)} · '
                        '${pageNo + 1} / $pageCount 页',
                        style: TextStyle(
                          color: foreground.withValues(alpha: 0.74),
                          fontSize: 11.5,
                          fontFeatures: const <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                _BookmarkCurrentPageButton(
                  foreground: foreground,
                  helper: imageFavoritesHelper,
                ),
                IconButton(
                  key: const Key('reader-logs-expanded'),
                  tooltip: '查看诊断日志',
                  icon: Icon(
                    Icons.bug_report_outlined,
                    color: foreground,
                    size: 20,
                  ),
                  onPressed: () {
                    try {
                      context.push('/logs');
                    } catch (_) {
                      // Keep reading if log route is unavailable.
                    }
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BookmarkCurrentPageButton extends StatefulWidget {
  const _BookmarkCurrentPageButton({required this.foreground, this.helper});

  final Color foreground;
  final ImageFavoritesHelper? helper;

  @override
  State<_BookmarkCurrentPageButton> createState() =>
      _BookmarkCurrentPageButtonState();
}

class _BookmarkCurrentPageButtonState
    extends State<_BookmarkCurrentPageButton> {
  void _toggle(BuildContext context) {
    final reader = context.reader;
    if (reader.images.isEmpty) return;
    final pageIdx = reader.singlePageNo.clamp(0, reader.images.length - 1);
    final imageUrl = reader.images[pageIdx].url;
    final helper = widget.helper ?? ImageFavoritesHelper();
    try {
      final saved = helper.isFavorited(
        sourceKey: reader.sourceKey,
        comicId: reader.id,
        epId: reader.chapter.id,
        pageIndex: pageIdx,
      );
      if (saved) {
        helper.remove(
          sourceKey: reader.sourceKey,
          comicId: reader.id,
          epId: reader.chapter.id,
          pageIndex: pageIdx,
        );
      } else {
        helper.add(
          sourceKey: reader.sourceKey,
          comicId: reader.id,
          comicTitle: reader.title,
          epId: reader.chapter.id,
          pageIndex: pageIdx,
          imageUrl: imageUrl,
        );
      }
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(saved ? '已取消单图收藏' : '已收藏第 ${pageIdx + 1} 页到单图收藏'),
        ),
      );
    } catch (_) {
      // Skip quietly if database is uninitialized in isolated widget tests.
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.selector(
      (p) => (p.singlePageNo, p.chapter.id, p.images),
    );
    final images = state.$3;
    if (images.isEmpty) return const SizedBox.shrink();
    final pageIdx = state.$1.clamp(0, images.length - 1);
    final reader = context.reader;
    var isSaved = false;
    try {
      isSaved = (widget.helper ?? ImageFavoritesHelper()).isFavorited(
        sourceKey: reader.sourceKey,
        comicId: reader.id,
        epId: state.$2,
        pageIndex: pageIdx,
      );
    } catch (_) {
      isSaved = false;
    }
    return IconButton(
      key: const Key('reader-bookmark-page-button'),
      tooltip: isSaved ? '取消单图收藏' : '收藏本页',
      icon: Icon(
        isSaved ? Icons.bookmark_added_rounded : Icons.bookmark_add_outlined,
        color: widget.foreground,
      ),
      onPressed: () => _toggle(context),
    );
  }
}
