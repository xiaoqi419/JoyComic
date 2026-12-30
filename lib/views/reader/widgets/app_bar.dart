/// Reader top control overlay — translucent frosted glass bar.
library;

import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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

    // 沉浸式：工具栏收起时平滑滑出顶部并禁用命中，与底部控制栏动效同步。
    final hiddenOffset = -(context.top + 88);

    return AnimatedPositioned(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      top: showToolbar ? 0 : hiddenOffset,
      left: 0,
      right: 0,
      child: IgnorePointer(
        ignoring: !showToolbar,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 180),
          opacity: showToolbar ? 1 : 0,
          child: ClipRect(
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
              child: Container(
                key: const Key('reader-top-scrim'),
                padding: EdgeInsets.fromLTRB(
                  AppSpacing.sm,
                  context.top + 6,
                  AppSpacing.sm,
                  8,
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
                    SizedBox(
                      width: 44,
                      height: 44,
                      child: Center(
                        child: Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: foreground.withValues(alpha: 0.12),
                            shape: BoxShape.circle,
                          ),
                          child: IconButton(
                            padding: EdgeInsets.zero,
                            tooltip: '返回',
                            icon: Icon(
                              Icons.arrow_back_ios_new_rounded,
                              key: const Key('reader-back-icon'),
                              color: foreground,
                              size: 18,
                            ),
                            onPressed: () {
                              HapticFeedback.selectionClick();
                              context.reader.stopPageTurn();
                              context.pop();
                            },
                          ),
                        ),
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
                    const SizedBox(width: AppSpacing.xs),
                    _BookmarkCurrentPageButton(
                      foreground: foreground,
                      helper: imageFavoritesHelper,
                    ),
                    SizedBox(
                      width: 44,
                      height: 44,
                      child: Center(
                        child: Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: foreground.withValues(alpha: 0.12),
                            shape: BoxShape.circle,
                          ),
                          child: PopupMenuButton<String>(
                            key: const Key('reader-more-menu'),
                            tooltip: '更多操作',
                            padding: EdgeInsets.zero,
                            icon: Icon(
                              Icons.more_horiz_rounded,
                              color: foreground,
                              size: 20,
                            ),
                            onSelected: (value) {
                              HapticFeedback.selectionClick();
                              if (value == 'logs') {
                                try {
                                  context.push('/logs');
                                } catch (_) {
                                  // Keep reading if log route is unavailable.
                                }
                              }
                            },
                            itemBuilder: (_) => const <PopupMenuEntry<String>>[
                              PopupMenuItem<String>(
                                value: 'logs',
                                child: Row(
                                  children: [
                                    Icon(Icons.article_outlined, size: 18),
                                    SizedBox(width: 8),
                                    Text('查看诊断日志'),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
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
    if (images.isEmpty) return const SizedBox(width: 44, height: 44);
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
    return SizedBox(
      width: 44,
      height: 44,
      child: Center(
        child: Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: widget.foreground.withValues(alpha: isSaved ? 0.22 : 0.12),
            shape: BoxShape.circle,
          ),
          child: IconButton(
            key: const Key('reader-bookmark-page-button'),
            padding: EdgeInsets.zero,
            tooltip: isSaved ? '取消单图收藏' : '收藏本页',
            icon: Icon(
              isSaved
                  ? Icons.bookmark_added_rounded
                  : Icons.bookmark_add_outlined,
              color: widget.foreground,
              size: 20,
            ),
            onPressed: () {
              HapticFeedback.selectionClick();
              _toggle(context);
            },
          ),
        ),
      ),
    );
  }
}
