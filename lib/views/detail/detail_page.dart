/// 漫画详情页主框架。
///
/// 结构：沉浸头图 + 元数据/简介/最近章节/内联操作/评论预览/推荐的单列信息流。
/// 数据由 [DetailViewModel] 驱动（Provider 注入）。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:joycomic/theme/app_theme_context.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../comic_source/comic_source.dart';
import '../../foundation/log.dart';
import '../../foundation/share_helper.dart';
import '../../theme/app_gradients.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_safe_area.dart';
import '../../theme/app_typography.dart';
import '../reader/utils/source_aware_image.dart';
import 'detail_navigation.dart';
import 'detail_view_model.dart';
import 'widgets/chapter_download_sheet.dart';
import 'widgets/chapter_thumbnail.dart';
import 'widgets/comment_preview.dart';
import 'widgets/detail_actions.dart';
import 'widgets/detail_app_bar.dart';
import 'widgets/detail_loading_skeleton.dart';
import 'widgets/detail_metadata.dart';
import 'widgets/hero_header.dart';
import 'widgets/recommendation_carousel.dart';
import 'widgets/synopsis_block.dart';

class DetailPage extends StatelessWidget {
  const DetailPage({super.key, required this.sourceKey, required this.comicId});

  final String sourceKey;
  final String comicId;

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) =>
          DetailViewModel(sourceKey: sourceKey, comicId: comicId)..load(),
      child: const _DetailScaffold(),
    );
  }
}

enum DetailMoreAction { share }

Future<void> handleDetailMoreAction(
  Future<DetailMoreAction?> sheetResult, {
  required Future<void> Function() waitForDismissal,
  required Future<void> Function() onShare,
}) async {
  final action = await sheetResult;
  await waitForDismissal();
  if (action == DetailMoreAction.share) await onShare();
}

Rect? detailShareOrigin(BuildContext context) => safeSharePositionOrigin(context);

class _DetailScaffold extends StatefulWidget {
  const _DetailScaffold();

  @override
  State<_DetailScaffold> createState() => _DetailScaffoldState();
}

class _DetailScaffoldState extends State<_DetailScaffold> {
  bool _scrolledUnder = false;

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<DetailViewModel>();
    final ready = vm.state == DetailLoadState.success && vm.data != null;
    return Scaffold(
      backgroundColor: context.pageBackground,
      extendBodyBehindAppBar: true,
      body: Stack(
        children: [
          NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              final next = notification.metrics.pixels > 260;
              if (next != _scrolledUnder) {
                setState(() => _scrolledUnder = next);
              }
              return false;
            },
            child: switch (vm.state) {
              DetailLoadState.loading => const DetailLoadingSkeleton(),
              DetailLoadState.error => _Error(
                message: vm.error ?? '加载失败',
                onRetry: vm.reload,
              ),
              DetailLoadState.idle => const SizedBox.shrink(),
              DetailLoadState.success => const _Content(),
            },
          ),
          DetailAppBar(
            title: ready ? vm.data!.info.title : null,
            scrolledUnder: _scrolledUnder,
            onBack: () => Navigator.of(context).maybePop(),
            onMore: ready ? () => _showMore(context, vm) : null,
          ),
        ],
      ),
    );
  }

  Future<void> _share(DetailViewModel vm, {Rect? sharePositionOrigin}) async {
    final info = vm.data!.info;
    final source = ComicSource.find(vm.sourceKey);
    final shareText = buildComicShareText(
      sourceKey: vm.sourceKey,
      sourceName: source?.name ?? vm.sourceKey,
      comicId: info.comicId,
      title: info.title,
      author: vm.author,
    );
    final origin = sharePositionOrigin ?? safeSharePositionOrigin(context);
    try {
      await Share.share(
        shareText,
        subject: info.title,
        sharePositionOrigin: origin,
      );
    } on PlatformException catch (error, stackTrace) {
      Log.e(
        'Detail system share failed',
        error: 'PlatformException code=${error.code}, msg=${error.message}',
        stackTrace: stackTrace,
      );
      _showShareError();
    } catch (error, stackTrace) {
      Log.e(
        'Detail system share failed',
        error: error.toString(),
        stackTrace: stackTrace,
      );
      _showShareError();
    }
  }

  Future<void> _showMore(BuildContext context, DetailViewModel vm) async {
    final info = vm.data!.info;
    final source = ComicSource.find(vm.sourceKey);
    final shareOrigin = detailShareOrigin(context);
    final transitionController = BottomSheet.createAnimationController(
      Navigator.of(context),
    );
    try {
      await handleDetailMoreAction(
        showModalBottomSheet<DetailMoreAction>(
          context: context,
          backgroundColor: context.surfaceColor,
          transitionAnimationController: transitionController,
          builder: (sheetContext) => SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  leading: const Icon(Icons.ios_share_rounded),
                  title: const Text('分享'),
                  onTap: () =>
                      Navigator.of(sheetContext).pop(DetailMoreAction.share),
                ),
                ListTile(
                  leading: const Icon(Icons.title_rounded),
                  title: const Text('复制标题'),
                  onTap: () => _copyAndClose(sheetContext, info.title, '已复制标题'),
                ),
                ListTile(
                  leading: const Icon(Icons.copy_rounded),
                  title: Text(vm.sourceKey == 'jm' ? '复制车号' : '复制 ID'),
                  onTap: () => _copyAndClose(
                    sheetContext,
                    info.comicId,
                    vm.sourceKey == 'jm' ? '已复制车号 JM${info.comicId}' : '已复制 ID',
                  ),
                ),
                if (info.authors.isNotEmpty)
                  ListTile(
                    leading: const Icon(Icons.person_search_rounded),
                    title: const Text('搜索作者'),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      openDetailKeywordSearch(
                        context,
                        sourceKey: vm.sourceKey,
                        keyword: info.authors.first,
                      );
                    },
                  ),
                ListTile(
                  leading: const Icon(Icons.folder_outlined),
                  title: const Text('下载管理'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    context.push('/download');
                  },
                ),
                if (source != null &&
                    Uri.tryParse(source.url)?.hasScheme == true)
                  ListTile(
                    leading: const Icon(Icons.open_in_new_rounded),
                    title: const Text('打开源主页'),
                    onTap: () async {
                      Navigator.pop(sheetContext);
                      await launchUrl(
                        Uri.parse(source.url),
                        mode: LaunchMode.externalApplication,
                      );
                    },
                  ),
              ],
            ),
          ),
        ),
        waitForDismissal: () async {
          if (transitionController.value > 0) {
            await transitionController.reverse();
          }
          await Future<void>.delayed(const Duration(milliseconds: 50));
        },
        onShare: () => _share(vm, sharePositionOrigin: shareOrigin),
      );
    } finally {
      transitionController.dispose();
    }
  }

  void _showShareError() {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('无法打开系统分享面板')));
  }

  Future<void> _copyAndClose(
    BuildContext context,
    String value,
    String message,
  ) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    Navigator.pop(context);
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }
}

class _Error extends StatelessWidget {
  const _Error({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: context.pageBackground,
      padding: const EdgeInsets.all(AppSpacing.xl),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.error_outline_rounded,
              size: 48,
              color: context.tertiaryTextColor,
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(color: context.secondaryTextColor),
            ),
            const SizedBox(height: AppSpacing.md),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('重试'),
            ),
          ],
        ),
      ),
    );
  }
}

List<T> rotateRecommendationItems<T>(
  List<T> items,
  int offset, {
  int batchSize = 4,
}) {
  if (items.isEmpty || batchSize <= 0) return <T>[];
  final start = offset % items.length;
  final count = batchSize.clamp(0, items.length);
  return List<T>.generate(
    count,
    (index) => items[(start + index) % items.length],
  );
}

class _Content extends StatefulWidget {
  const _Content();

  @override
  State<_Content> createState() => _ContentState();
}

class _ContentState extends State<_Content> {
  int _recommendationOffset = 0;
  bool _requestedCommentPreview = false;
  bool _chapterSortAscending = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_requestedCommentPreview) {
      _requestedCommentPreview = true;
      unawaited(context.read<DetailViewModel>().activateComments());
    }
  }

  @override
  Widget build(BuildContext context) {
    final vm = context.watch<DetailViewModel>();
    final info = vm.data!.info;

    final recommends =
        info.suggestions
            ?.map(
              (comic) => RecommendItem(
                id: comic.id,
                title: comic.title,
                cover: comic.cover,
                author: comic.subTitle,
                sourceKey: vm.sourceKey,
              ),
            )
            .toList() ??
        const <RecommendItem>[];
    final visibleRecommends = rotateRecommendationItems(
      recommends,
      _recommendationOffset,
      batchSize: 3,
    );
    String? activeChapterId;
    try {
      activeChapterId = vm.readRecord?.chapterId;
    } catch (_) {
      activeChapterId = null;
    }

    return CustomScrollView(
      key: PageStorageKey<String>('detail-${vm.sourceKey}-${info.comicId}'),
      slivers: <Widget>[
        HeroHeader(
          title: info.title,
          subTitle: vm.author,
          backgroundCover: info.cover,
          frontCover: info.cover,
          rating: vm.rating,
          tags: const <String>[],
          coverHeaders: vm.coverHeaders,
          sourceBadge: ComicSource.find(vm.sourceKey)?.name ?? vm.sourceKey,
        ),
        SliverToBoxAdapter(
          child: _constrainedDetailContent(
            context,
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 4-metric stats strip + copyable JM number pill right under header.
                const SizedBox(height: AppSpacing.md),
                DetailMetadata(
                  authors: info.authors,
                  categories: info.categories,
                  labels: info.labels,
                  viewCount: info.viewCount,
                  likeCount: info.likeCount,
                  commentCount: info.commentCount,
                  chapterCount: vm.chapters.length,
                  jmNumber: vm.sourceKey == 'jm' ? info.comicId : null,
                  showStats: true,
                  showChips: false,
                  onAuthorTap: (value) => openDetailKeywordSearch(
                    context,
                    sourceKey: vm.sourceKey,
                    keyword: value,
                  ),
                  onCategoryTap: (value) => openDetailCategory(
                    context,
                    sourceKey: vm.sourceKey,
                    category: value,
                  ),
                  onLabelTap: (value) => openDetailKeywordSearch(
                    context,
                    sourceKey: vm.sourceKey,
                    keyword: value,
                  ),
                  onJmNumberTap: vm.sourceKey == 'jm'
                      ? () => _copyJmNumber(context, info.comicId)
                      : null,
                ),
                const SizedBox(height: AppSpacing.md),
                // First-screen primary CTA strip: vermilion Read pill + Favorite + Download.
                DetailActions(
                  isFavorite: vm.isFavorite,
                  favoriteLoading: vm.favoriteLoading,
                  canRead: vm.chapters.isNotEmpty,
                  readLabel: vm.readActionLabel,
                  onFavorite: () => _handleFavoriteTap(context, vm),
                  onRead: () => openDetailReader(context, vm, null),
                  onDownload: vm.chapters.isEmpty
                      ? null
                      : () => showChapterDownloadSheet(
                          context,
                          viewModel: vm,
                          chapters: vm.chapters,
                        ),
                ),
                const SizedBox(height: AppSpacing.sectionGap),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                  child: Divider(
                    height: 1,
                    color: context.hairlineBorderColor,
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                if (info.authors.isNotEmpty ||
                    info.categories.isNotEmpty ||
                    info.labels.isNotEmpty) ...[
                  DetailMetadata(
                    authors: info.authors,
                    categories: info.categories,
                    labels: info.labels,
                    viewCount: info.viewCount,
                    likeCount: info.likeCount,
                    commentCount: info.commentCount,
                    chapterCount: vm.chapters.length,
                    jmNumber: null,
                    showStats: false,
                    showChips: true,
                    onAuthorTap: (value) => openDetailKeywordSearch(
                      context,
                      sourceKey: vm.sourceKey,
                      keyword: value,
                    ),
                    onCategoryTap: (value) => openDetailCategory(
                      context,
                      sourceKey: vm.sourceKey,
                      category: value,
                    ),
                    onLabelTap: (value) => openDetailKeywordSearch(
                      context,
                      sourceKey: vm.sourceKey,
                      keyword: value,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                ],
                SynopsisBlock(
                  text: info.description,
                  maxLinesWhenCollapsed: 2,
                ),
                const SizedBox(height: AppSpacing.sectionGap),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                  child: Divider(
                    height: 1,
                    color: context.hairlineBorderColor,
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                _DetailChapterGrid(
                  chapters: vm.chapters,
                  ascending: _chapterSortAscending,
                  activeChapterId: activeChapterId,
                  loadThumbnail: vm.loadChapterThumbnailDescriptor,
                  onToggleSort: () => setState(
                    () => _chapterSortAscending = !_chapterSortAscending,
                  ),
                  onSelect: (chapter) => openDetailReader(context, vm, chapter),
                  onShowAll: () => openDetailChapters(
                    context,
                    sourceKey: vm.sourceKey,
                    comicId: info.comicId,
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                  child: Divider(
                    height: 1,
                    color: context.hairlineBorderColor,
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                CommentPreview(
                  comments: vm.comments,
                  loading: vm.commentsLoading,
                  canOpenAll: vm.canLoadComments,
                  onOpenAll: () => openDetailComments(
                    context,
                    sourceKey: vm.sourceKey,
                    comicId: info.comicId,
                  ),
                ),
                if (visibleRecommends.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.sm),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                    ),
                    child: Divider(
                      height: 1,
                      color: context.hairlineBorderColor,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  RecommendationCarousel(
                    items: visibleRecommends,
                    coverHeaders: vm.coverHeaders,
                    coverHeadersBuilder: vm.coverHeadersFor,
                    gridLayout: true,
                    onRefresh: recommends.length > 1
                        ? () => setState(() {
                            _recommendationOffset =
                                (_recommendationOffset + 3) % recommends.length;
                          })
                        : null,
                    onSelect: (item) => context.push(
                      detailComicRoute(
                        sourceKey: item.sourceKey ?? vm.sourceKey,
                        comicId: item.id,
                      ),
                    ),
                  ),
                ],
                // System bottom inset + design spacing; no fixed action bar.
                SizedBox(
                  key: const ValueKey('detail-bottom-safe-padding'),
                  height: bottomContentInset(context),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _handleFavoriteTap(
    BuildContext context,
    DetailViewModel vm,
  ) async {
    if (vm.favoriteLoading) return;
    if (vm.isFavorite) {
      await _runFavoriteToggle(
        context,
        vm,
        localOnly: !vm.isSourceLoggedIn,
        successMessage: vm.isSourceLoggedIn ? '已取消收藏' : '已取消本地收藏',
      );
      return;
    }

    if (vm.isSourceLoggedIn) {
      await _runFavoriteToggle(
        context,
        vm,
        localOnly: false,
        successMessage: '已加入收藏',
      );
      return;
    }

    final sourceName = ComicSource.find(vm.sourceKey)?.name ?? vm.sourceKey;
    final choice = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        final scheme = dialogContext.colorScheme;
        return AlertDialog(
          backgroundColor: dialogContext.surfaceColor,
          title: Text(
            '$sourceName 尚未登录',
            style: TextStyle(color: scheme.onSurface),
          ),
          content: Text(
            '登录后可将收藏同步到云端账号；你也可以先保存到本地收藏。',
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop('local'),
              child: const Text('保存到本地'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop('login'),
              child: const Text('去登录'),
            ),
          ],
        );
      },
    );

    if (!context.mounted || choice == null) return;
    if (choice == 'local') {
      await _runFavoriteToggle(
        context,
        vm,
        localOnly: true,
        successMessage: '已保存到本地收藏',
      );
      return;
    }

    if (choice == 'login') {
      final loggedIn = await context.push<bool>(
        '/login?source=${Uri.encodeQueryComponent(vm.sourceKey)}',
      );
      if (!context.mounted || loggedIn != true) return;
      await _runFavoriteToggle(
        context,
        vm,
        localOnly: false,
        successMessage: '登录成功，已加入收藏',
      );
    }
  }

  Future<void> _runFavoriteToggle(
    BuildContext context,
    DetailViewModel vm, {
    required bool localOnly,
    required String successMessage,
  }) async {
    try {
      await vm.toggleFavorite(localOnly: localOnly);
      if (!context.mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(successMessage)));
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('操作失败：$error')));
    }
  }

  Future<void> _copyJmNumber(BuildContext context, String comicId) async {
    await Clipboard.setData(ClipboardData(text: comicId));
    if (!context.mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('已复制车号 JM$comicId')));
  }
}

Widget _constrainedDetailContent(BuildContext context, Widget child) {
  return LayoutBuilder(
    builder: (context, constraints) => Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: constraints.maxWidth >= 1100 ? 1040 : double.infinity,
        ),
        child: child,
      ),
    ),
  );
}

class _DetailChapterGrid extends StatelessWidget {
  const _DetailChapterGrid({
    required this.chapters,
    required this.ascending,
    required this.activeChapterId,
    required this.loadThumbnail,
    required this.onToggleSort,
    required this.onSelect,
    required this.onShowAll,
  });

  final List<ComicChapter> chapters;
  final bool ascending;
  final String? activeChapterId;
  final Future<SourceAwareImageDescriptor?> Function(ComicChapter chapter)
  loadThumbnail;
  final VoidCallback onToggleSort;
  final ValueChanged<ComicChapter> onSelect;
  final VoidCallback onShowAll;

  @override
  Widget build(BuildContext context) {
    final sorted = List<ComicChapter>.of(chapters)
      ..sort(
        (a, b) =>
            ascending ? a.order.compareTo(b.order) : b.order.compareTo(a.order),
      );
    final preview = sorted.take(6).toList(growable: false);
    final latestId = chapters.isEmpty ? null : chapters.last.id;
    final scheme = context.colorScheme;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('章节目录', style: AppTypography.section(context)),
              const SizedBox(width: 6),
              Text(
                '(${chapters.length} 话)',
                style: AppTypography.meta(context).copyWith(
                  color: context.secondaryTextColor,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
              const Spacer(),
              if (chapters.length > 1)
                InkWell(
                  key: const ValueKey('detail-chapter-sort-toggle'),
                  onTap: onToggleSort,
                  borderRadius: BorderRadius.circular(20),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: context.elevatedSurfaceColor,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: context.hairlineBorderColor),
                    ),
                    child: Text(
                      ascending ? '正序 1→N' : '倒序 N→1',
                      style: AppTypography.meta(context).copyWith(
                        color: context.secondaryTextColor,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              if (chapters.length > 6) ...[
                const SizedBox(width: 6),
                TextButton(
                  key: const ValueKey('detail-chapters-all'),
                  onPressed: onShowAll,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.xs,
                    ),
                    minimumSize: const Size(44, 36),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('全部'),
                      Icon(Icons.chevron_right_rounded, size: 16),
                    ],
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          if (preview.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
              child: Text(
                '暂无章节',
                style: TextStyle(color: context.tertiaryTextColor),
              ),
            )
          else
            GridView.builder(
              key: const ValueKey('detail-chapter-grid'),
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              padding: EdgeInsets.zero,
              itemCount: preview.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                crossAxisSpacing: AppSpacing.sm,
                mainAxisSpacing: AppSpacing.sm,
                childAspectRatio: 1.24,
              ),
              itemBuilder: (context, index) {
                final chapter = preview[index];
                final active = chapter.id == activeChapterId;
                final isLatest = chapter.id == latestId;
                final label = chapter.title.trim().isEmpty
                    ? '第 ${chapter.order} 话'
                    : chapter.title;
                return Material(
                  color: context.surfaceColor,
                  shape: RoundedRectangleBorder(
                    borderRadius: AppRadius.brCard,
                    side: BorderSide(
                      color: active
                          ? scheme.primary
                          : context.hairlineBorderColor,
                      width: active ? 1.2 : 0.75,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => onSelect(chapter),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              ChapterThumbnail(
                                load: () => loadThumbnail(chapter),
                              ),
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: 0,
                                height: 34,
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
                              if (active || isLatest)
                                Positioned(
                                  top: 6,
                                  right: 6,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: active
                                          ? scheme.primary
                                          : scheme.primaryContainer,
                                      borderRadius: AppRadius.brSm,
                                    ),
                                    child: Text(
                                      active ? '在读' : '最新',
                                      style: TextStyle(
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w800,
                                        color: active
                                            ? scheme.onPrimary
                                            : scheme.onPrimaryContainer,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm,
                            vertical: 8,
                          ),
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.cardTitle(context).copyWith(
                              fontSize: 12.5,
                              color: active
                                  ? scheme.primary
                                  : context.primaryTextColor,
                              fontFeatures: const <FontFeature>[
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}
