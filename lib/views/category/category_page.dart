/// Dual-source category browser with independent source state.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:joycomic/theme/app_theme_context.dart';
import 'package:go_router/go_router.dart';

import '../../comic_source/comic_source.dart';
import '../../comic_source/source_speed_test.dart';
import '../../foundation/log.dart';
import '../../foundation/page_snapshot_cache.dart';
import '../../foundation/source_session_notifier.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_safe_area.dart';
import '../../theme/app_shadows.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../../theme/widgets/tactile_press.dart';
import '../common/source_content_models.dart';
import '../common/widgets/comic_cover.dart';
import '../common/widgets/empty_state.dart';
import '../common/widgets/loading_grid.dart';

String buildCategoryContentLocation({
  required String sourceKey,
  required SourceCategory category,
}) {
  final sort = category.sortOptions.isEmpty
      ? null
      : category.sortOptions.first.key;
  return Uri(
    pathSegments: ['', 'content', sourceKey],
    queryParameters: {
      'kind': 'category',
      'category': category.key,
      if (category.param != null) 'param': category.param,
      if (sort != null) 'sort': sort,
    },
  ).toString();
}

class CategoryPage extends StatefulWidget {
  const CategoryPage({super.key});

  @override
  State<CategoryPage> createState() => _CategoryPageState();
}

class _CategoryPageState extends State<CategoryPage>
    with SingleTickerProviderStateMixin, AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  late final List<ComicSource> _sources;
  TabController? _tabController;
  int _activeIndex = 0;

  @override
  void initState() {
    super.initState();
    final capable = ComicSource.sources
        .where((source) => source.loadSourceCategories != null)
        .toList(growable: false);
    _sources = <ComicSource>[
      for (final source in capable)
        if (source.key == 'jm') source,
      for (final source in capable)
        if (source.key != 'jm') source,
    ];
    if (_sources.isNotEmpty) {
      _tabController = TabController(length: _sources.length, vsync: this)
        ..addListener(_handleTabChange);
    }
  }

  void _handleTabChange() {
    final controller = _tabController;
    if (controller == null) return;
    if (controller.index != _activeIndex && mounted) {
      setState(() => _activeIndex = controller.index);
    }
  }

  @override
  void dispose() {
    _tabController?.removeListener(_handleTabChange);
    _tabController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_sources.isEmpty) {
      return Scaffold(
        backgroundColor: context.pageBackground,
        body: const SafeArea(
          child: EmptyState(
            icon: Icons.category_outlined,
            title: '暂无可用分类源',
            subtitle: '请先在设置中启用支持分类的漫画源',
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: context.pageBackground,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.md,
                AppSpacing.sm,
                AppSpacing.md,
                AppSpacing.sm,
              ),
              child: Text('分类', style: AppTypography.largeTitle(context)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.md,
                0,
                AppSpacing.md,
                AppSpacing.xs,
              ),
              child: _SegmentedSourceControl(
                sources: _sources,
                selectedIndex: _activeIndex,
                onSelected: (index) {
                  setState(() => _activeIndex = index);
                  _tabController?.animateTo(index);
                },
              ),
            ),
            Expanded(
              child: TabBarView(
                controller: _tabController,
                children: [
                  for (final source in _sources)
                    _SourceCategoryView(
                      key: PageStorageKey('category-source-${source.key}'),
                      source: source,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SegmentedSourceControl extends StatelessWidget {
  const _SegmentedSourceControl({
    required this.sources,
    required this.selectedIndex,
    required this.onSelected,
  });

  final List<ComicSource> sources;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    if (sources.length > 3) {
      final pillRadius = AppRadius.pill(36);
      return SizedBox(
        height: 44,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(vertical: 2),
          itemCount: sources.length,
          separatorBuilder: (_, __) => const SizedBox(width: AppSpacing.xs),
          itemBuilder: (context, i) {
            final selected = i == selectedIndex;
            return InkWell(
              key: ValueKey('category-source-tab-${sources[i].key}'),
              onTap: () {
                HapticFeedback.selectionClick();
                onSelected(i);
              },
              borderRadius: pillRadius,
              child: AnimatedContainer(
                duration: AppMotion.quick,
                curve: AppMotion.easeOut,
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                decoration: BoxDecoration(
                  color: selected
                      ? context.colorScheme.primary
                      : context.semanticColors.surfaceMuted,
                  borderRadius: pillRadius,
                  border: Border.all(
                    color: selected
                        ? context.colorScheme.primary
                        : context.hairlineBorderColor,
                  ),
                ),
                child: Text(
                  sources[i].name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected
                        ? context.colorScheme.onPrimary
                        : context.secondaryTextColor,
                  ),
                ),
              ),
            );
          },
        ),
      );
    }

    final outerRadius = AppRadius.pill(42);
    final innerRadius = AppRadius.pill(34);
    return Container(
      height: 42,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: context.semanticColors.surfaceMuted,
        borderRadius: outerRadius,
        border: Border.all(color: context.hairlineBorderColor),
      ),
      child: Row(
        children: [
          for (var i = 0; i < sources.length; i++)
            Expanded(
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  key: ValueKey('category-source-tab-${sources[i].key}'),
                  onTap: () => onSelected(i),
                  borderRadius: innerRadius,
                  child: AnimatedContainer(
                    duration: AppMotion.quick,
                    curve: AppMotion.easeOut,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: i == selectedIndex
                          ? context.surfaceColor
                          : Colors.transparent,
                      borderRadius: innerRadius,
                      boxShadow: i == selectedIndex ? AppShadows.card : null,
                    ),
                    child: Text(
                      sources[i].name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: i == selectedIndex
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: i == selectedIndex
                            ? context.primaryTextColor
                            : context.secondaryTextColor,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SourceCategoryView extends StatefulWidget {
  const _SourceCategoryView({super.key, required this.source});

  final ComicSource source;

  @override
  State<_SourceCategoryView> createState() => _SourceCategoryViewState();
}

class _SourceCategoryViewState extends State<_SourceCategoryView>
    with AutomaticKeepAliveClientMixin {
  final ScrollController _scrollController = ScrollController();
  List<SourceCategory> _categories = const [];
  final Map<String, String> _resolvedCovers = <String, String>{};
  bool _loading = true;
  bool _refreshing = false;
  String? _error;
  int _loadGeneration = 0;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    SourceSessionNotifier.instance.addListener(_onSourceSessionChanged);
    SourceSpeedTester.instance.endpointUpdates.addListener(
      _onEndpointUpdated,
    );
    _load();
  }

  void _onSourceSessionChanged() {
    final sourceKey = SourceSessionNotifier.instance.lastChangedSourceKey;
    if (sourceKey != widget.source.key) return;
    Log.i('Category refresh after source session change', sourceKey);
    unawaited(_load());
  }

  void _onEndpointUpdated() {
    if (!mounted) return;
    if (!SourceSpeedTester.instance.lastUpdatedSourceKeys.contains(
      widget.source.key,
    )) {
      return;
    }
    if (_categories.isEmpty || _error != null) {
      unawaited(_load());
    }
  }

  @override
  void dispose() {
    SourceSessionNotifier.instance.removeListener(_onSourceSessionChanged);
    SourceSpeedTester.instance.endpointUpdates.removeListener(
      _onEndpointUpdated,
    );
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _load({bool refreshing = false}) async {
    if (refreshing && (_loading || _refreshing)) return;
    final generation = ++_loadGeneration;
    setState(() {
      _loading = !refreshing;
      _refreshing = refreshing;
      _error = null;
    });
    try {
      final cachedCovers = await PageSnapshotCache.instance.getAllCategoryCovers(
        widget.source.key,
      );
      if (mounted && cachedCovers.isNotEmpty) {
        _resolvedCovers.addAll(cachedCovers);
      }
      final response = await widget.source.loadSourceCategories!();
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        if (response.error) {
          _error = response.errorMessageWithoutNull;
        } else {
          _categories = response.data;
        }
      });
      if (!response.error && response.data.isNotEmpty) {
        unawaited(_resolveMissingCovers(generation));
      }
    } catch (error) {
      if (mounted && generation == _loadGeneration) {
        setState(() => _error = error.toString());
      }
    } finally {
      if (mounted && generation == _loadGeneration) {
        setState(() {
          _loading = false;
          _refreshing = false;
        });
      }
    }
  }

  Future<void> _resolveMissingCovers(int generation) async {
    final loader = widget.source.loadSourceContent;
    if (loader == null) return;
    if (widget.source.requiresLoginForBrowsing && !widget.source.isLogin) {
      return;
    }
    final pending = _categories
        .where(
          (cat) =>
              (cat.cover == null || cat.cover!.trim().isEmpty) &&
              (_resolvedCovers[cat.key]?.isEmpty ?? true),
        )
        .take(48)
        .toList(growable: false);
    if (pending.isEmpty) return;

    const concurrency = 3;
    for (var start = 0; start < pending.length; start += concurrency) {
      if (!mounted || generation != _loadGeneration) return;
      final end = (start + concurrency).clamp(0, pending.length);
      final batch = pending.sublist(start, end);
      var anyUpdated = false;
      await Future.wait([
        for (final cat in batch)
          () async {
            try {
              final res = await loader(
                SourceContentQuery(
                  categoryKey: cat.key,
                  param: cat.param,
                  page: 1,
                ),
              );
              if (!mounted || generation != _loadGeneration) return;
              if (res.error) return;
              final candidates = <String>[
                for (final comic in res.data.comics)
                  if (comic.cover.trim().isNotEmpty) comic.cover.trim(),
              ];
              if (candidates.isEmpty) return;
              final used = _resolvedCovers.values.toSet();
              final distinct = candidates
                  .where((c) => !used.contains(c))
                  .toList(growable: false);
              final pool = distinct.isNotEmpty ? distinct : candidates;
              final cover = pool[math.Random().nextInt(pool.length)];
              _resolvedCovers[cat.key] = cover;
              anyUpdated = true;
              unawaited(
                PageSnapshotCache.instance.saveCategoryCover(
                  widget.source.key,
                  cat.key,
                  cover,
                ),
              );
            } catch (_) {
              // Keep editorial monogram placeholder if cover lookup fails.
            }
          }(),
      ]);
      if (anyUpdated && mounted && generation == _loadGeneration) {
        setState(() {});
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_loading && _categories.isEmpty) {
      return const LoadingGrid(childAspectRatio: 0.78, itemCount: 9);
    }
    if (_error != null && _categories.isEmpty) {
      return EmptyState(
        icon: Icons.error_outline_rounded,
        title: '${widget.source.name}分类加载失败',
        subtitle: _error,
        actionLabel: '重试',
        onAction: _load,
      );
    }
    if (_categories.isEmpty) {
      return EmptyState(
        icon: Icons.category_outlined,
        title: '${widget.source.name}暂无分类',
        subtitle: '下拉或点击刷新重新加载',
        actionLabel: '刷新',
        onAction: () => _load(refreshing: true),
      );
    }

    final bottomPadding = floatingTabBarBottomInset(context);
    final parentTitles = <String, String>{
      for (final cat in _categories)
        if (cat.parentKey == null || cat.parentKey!.isEmpty) cat.key: cat.title,
    };
    final titleCounts = <String, int>{};
    for (final cat in _categories) {
      titleCounts[cat.title] = (titleCounts[cat.title] ?? 0) + 1;
    }
    return RefreshIndicator(
      color: context.colorScheme.primary,
      onRefresh: () => _load(refreshing: true),
      child: GridView.builder(
        key: PageStorageKey('category-scroll-${widget.source.key}'),
        controller: _scrollController,
        physics: const AlwaysScrollableScrollPhysics(),
        scrollCacheExtent: ScrollCacheExtent.pixels(
          MediaQuery.sizeOf(context).height * 1.5,
        ),
        padding: EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.sm,
          AppSpacing.md,
          bottomPadding,
        ),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 140,
          mainAxisSpacing: 14,
          crossAxisSpacing: 12,
          childAspectRatio: 0.78,
        ),
        itemCount: _categories.length,
        itemBuilder: (context, index) {
          final category = _categories[index];
          final parentKey = category.parentKey;
          final hasDuplicateTitle = (titleCounts[category.title] ?? 0) > 1;
          final parentTitle =
              (hasDuplicateTitle && parentKey != null && parentKey.isNotEmpty)
              ? parentTitles[parentKey]
              : null;
          return _CategoryGridItem(
            source: widget.source,
            category: category,
            parentTitle: parentTitle,
            resolvedCover: _resolvedCovers[category.key],
            onTap: () => context.push(
              buildCategoryContentLocation(
                sourceKey: widget.source.key,
                category: category,
              ),
            ),
          );
        },
      ),
    );
  }
}

class _CategoryGridItem extends StatelessWidget {
  const _CategoryGridItem({
    required this.source,
    required this.category,
    this.parentTitle,
    this.resolvedCover,
    required this.onTap,
  });

  final ComicSource source;
  final SourceCategory category;
  final String? parentTitle;
  final String? resolvedCover;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final rawCover = category.cover?.trim();
    final cover = (rawCover != null && rawCover.isNotEmpty)
        ? rawCover
        : resolvedCover?.trim();
    final config = cover == null || cover.isEmpty
        ? null
        : source.getThumbnailLoadingConfig?.call(cover);
    final requestUrl = config?['url'] is String
        ? config!['url'] as String
        : cover;

    return TactilePress(
      child: InkWell(
        key: ValueKey('category-${source.key}-${category.key}'),
        onTap: onTap,
        borderRadius: AppRadius.brCard,
        child: Column(
          children: <Widget>[
            AspectRatio(
              aspectRatio: 1,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: AppRadius.brCard,
                  border: Border.all(color: context.hairlineBorderColor),
                  boxShadow: AppShadows.card,
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (requestUrl == null || requestUrl.isEmpty)
                      _CategoryPlaceholder(title: category.title)
                    else
                      LayoutBuilder(
                        builder: (context, constraints) => ComicCover(
                          url: requestUrl,
                          width: constraints.maxWidth,
                          aspectRatio: 1,
                          radius: 0,
                          elevation: false,
                          border: false,
                          headers: config,
                          placeholder: _CategoryPlaceholder(
                            title: category.title,
                          ),
                        ),
                      ),
                    if (parentTitle != null && parentTitle!.isNotEmpty)
                      Positioned(
                        left: 6,
                        top: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: context.semanticColors.imageScrimSoft,
                            borderRadius: AppRadius.pill(16),
                          ),
                          child: Text(
                            parentTitle!,
                            style: TextStyle(
                              color: context.onImageColor,
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Flexible(
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (category.parentKey?.isNotEmpty ?? false)
                    Icon(
                      Icons.subdirectory_arrow_right,
                      size: 16,
                      color: context.secondaryTextColor,
                    ),
                  Flexible(
                    child: Text(
                      category.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: AppTypography.cardTitle(context),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CategoryPlaceholder extends StatelessWidget {
  const _CategoryPlaceholder({required this.title});

  final String title;

  String _monogram(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return '#';
    final chars = trimmed.runes.take(2).toList();
    return String.fromCharCodes(chars).toUpperCase();
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: context.semanticColors.surfaceMuted,
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: context.colorScheme.primaryContainer,
              borderRadius: AppRadius.brMd,
            ),
            child: Text(
              _monogram(title),
              style: AppTypography.section(context).copyWith(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: context.colorScheme.onPrimaryContainer,
              ),
              semanticsLabel: '$title 分类图片',
            ),
          ),
        ],
      ),
    ),
  );
}
