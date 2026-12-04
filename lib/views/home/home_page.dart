/// Home page populated from each source's real discovery sections.
library;

import 'dart:async';

import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter/material.dart';
import 'package:joycomic/theme/app_theme_context.dart';
import 'package:go_router/go_router.dart';

import '../../comic_source/comic_source.dart';
import '../../foundation/app_data.dart';
import '../../foundation/log.dart';
import '../../foundation/source_session_notifier.dart';
import '../../network/res.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_safe_area.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../common/source_content_models.dart';
import '../common/widgets/comic_grid.dart';
import '../common/widgets/empty_state.dart';
import '../common/widgets/section_header.dart';
import '../common/widgets/source_login_prompt.dart';
import 'widgets/featured_carousel.dart';
import 'widgets/home_tool_bar.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  List<HomeSourceResult> _sourceResults = const [];
  final Set<String> _retryingSources = <String>{};
  final RequestGenerationGate _requestGeneration = RequestGenerationGate();
  bool _loading = true;
  late String _selectedSourceKey;

  HomeContent get _content => mergeHomeSections(_sourceResults);

  List<ComicSource> get _availableSources => ComicSource.sources
      .where((source) => source.loadHomeSections != null)
      .toList(growable: false);

  String? _resolveSelectedSourceKey(List<ComicSource> available) {
    if (available.isEmpty) return null;
    if (_selectedSourceKey == 'all') return 'all';
    if (available.any((source) => source.key == _selectedSourceKey)) {
      return _selectedSourceKey;
    }
    if (available.any((source) => source.key == 'jm')) return 'jm';
    return available.first.key;
  }

  String _activeSourceLabel(List<ComicSource> available) {
    final resolved = _resolveSelectedSourceKey(available);
    if (resolved == 'all') return '全部源';
    for (final source in available) {
      if (source.key == resolved) return source.name;
    }
    return '全部源';
  }

  @override
  void initState() {
    super.initState();
    _selectedSourceKey = AppData.instance.homeDefaultSource;
    SourceSessionNotifier.instance.addListener(_handleSourceSessionChanged);
    AppData.instance.homeSourceNotifier.addListener(_handleDefaultSourceChanged);
    _loadHome();
  }

  @override
  void dispose() {
    SourceSessionNotifier.instance.removeListener(_handleSourceSessionChanged);
    AppData.instance.homeSourceNotifier.removeListener(
      _handleDefaultSourceChanged,
    );
    super.dispose();
  }

  void _handleSourceSessionChanged() {
    final sourceKey = SourceSessionNotifier.instance.lastChangedSourceKey;
    Log.i('Home refresh after source session change', sourceKey);
    unawaited(_loadHome());
  }

  void _handleDefaultSourceChanged() {
    final nextKey = AppData.instance.homeSourceNotifier.value;
    if (!mounted || nextKey == _selectedSourceKey) return;
    _selectSource(nextKey);
  }

  void _selectSource(String sourceKey) {
    if (_selectedSourceKey == sourceKey) return;
    setState(() {
      _selectedSourceKey = sourceKey;
      _sourceResults = const [];
    });
    unawaited(_loadHome());
  }

  Future<void> _openSourcePickerSheet(List<ComicSource> available) async {
    if (available.isEmpty) return;
    final currentKey = _resolveSelectedSourceKey(available) ?? 'all';
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: context.surfaceColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.sm,
              AppSpacing.md,
              AppSpacing.md,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('选择首页展示漫画源', style: AppTypography.section(sheetContext)),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  '切换后仅加载所选源内容',
                  style: AppTypography.meta(sheetContext).copyWith(
                    color: sheetContext.secondaryTextColor,
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                for (final source in available)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm,
                    ),
                    shape: const RoundedRectangleBorder(
                      borderRadius: AppRadius.brMd,
                    ),
                    title: Text(
                      source.key == 'jm' ? '${source.name}（默认）' : source.name,
                    ),
                    trailing: currentKey == source.key
                        ? Icon(
                            Icons.check_rounded,
                            color: sheetContext.colorScheme.primary,
                          )
                        : null,
                    onTap: () => Navigator.of(sheetContext).pop(source.key),
                  ),
                if (available.length > 1)
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm,
                    ),
                    shape: const RoundedRectangleBorder(
                      borderRadius: AppRadius.brMd,
                    ),
                    title: const Text('全部源（多源混排）'),
                    trailing: currentKey == 'all'
                        ? Icon(
                            Icons.check_rounded,
                            color: sheetContext.colorScheme.primary,
                          )
                        : null,
                    onTap: () => Navigator.of(sheetContext).pop('all'),
                  ),
              ],
            ),
          ),
        );
      },
    );
    if (picked != null && mounted) {
      _selectSource(picked);
    }
  }

  Future<HomeSourceResult> _loadSource(ComicSource source) async {
    if (source.requiresLoginForBrowsing && !source.isLogin) {
      return HomeSourceResult.loginRequired(
        sourceKey: source.key,
        sourceName: source.name,
      );
    }
    final loader = source.loadHomeSections;
    if (loader == null) {
      return HomeSourceResult(
        sourceKey: source.key,
        sourceName: source.name,
        result: const Res.error('该源暂不支持首页内容'),
      );
    }
    try {
      return HomeSourceResult(
        sourceKey: source.key,
        sourceName: source.name,
        result: await loader(),
      );
    } catch (error, stackTrace) {
      Log.e(
        'Failed to load ${source.key} home sections',
        error: error,
        stackTrace: stackTrace,
      );
      return HomeSourceResult(
        sourceKey: source.key,
        sourceName: source.name,
        result: Res.error(error.toString()),
      );
    }
  }

  Future<void> _loadHome() async {
    final generation = _requestGeneration.begin();
    final available = _availableSources;
    final resolvedKey = _resolveSelectedSourceKey(available);
    final sources = resolvedKey == null
        ? const <ComicSource>[]
        : resolvedKey == 'all'
        ? available
        : available
              .where((source) => source.key == resolvedKey)
              .toList(growable: false);
    if (sources.isEmpty) {
      if (mounted && _requestGeneration.accepts(generation)) {
        setState(() {
          _sourceResults = const [];
          _retryingSources.clear();
          _loading = false;
        });
      }
      return;
    }

    if (mounted) {
      setState(() {
        _loading = true;
        _retryingSources.clear();
      });
    }

    final slotOrder = <String, int>{
      for (var i = 0; i < sources.length; i++) sources[i].key: i,
    };
    final completedByKey = <String, HomeSourceResult>{};

    await Future.wait([
      for (final source in sources)
        _loadSource(source).then((result) {
          if (!mounted || !_requestGeneration.accepts(generation)) return;
          completedByKey[source.key] = result;
          final ordered = <HomeSourceResult>[
            for (final s in sources)
              if (completedByKey.containsKey(s.key)) completedByKey[s.key]!,
          ]..sort(
              (a, b) =>
                  (slotOrder[a.sourceKey] ?? 0).compareTo(
                    slotOrder[b.sourceKey] ?? 0,
                  ),
            );
          setState(() {
            _sourceResults = ordered;
            _loading = false;
          });
        }),
    ]);
  }

  Future<void> _retrySource(String sourceKey) async {
    if (_loading || !_retryingSources.add(sourceKey)) return;
    final generation = _requestGeneration.current;
    if (mounted) setState(() {});
    final source = ComicSource.find(sourceKey);
    if (source == null) {
      if (mounted && _requestGeneration.accepts(generation)) {
        setState(() => _retryingSources.remove(sourceKey));
      }
      return;
    }
    final replacement = await _loadSource(source);
    if (!mounted || !_requestGeneration.accepts(generation)) return;
    setState(() {
      final index = _sourceResults.indexWhere(
        (result) => result.sourceKey == sourceKey,
      );
      if (index < 0) {
        _sourceResults = [..._sourceResults, replacement];
      } else {
        final updated = [..._sourceResults];
        updated[index] = replacement;
        _sourceResults = updated;
      }
      _retryingSources.remove(sourceKey);
    });
  }

  HomeContentSection? _featuredSection(List<HomeContentSection> sections) {
    for (final section in sections) {
      final identity = '${section.key} ${section.title}'.toLowerCase();
      if (identity.contains('推荐') || identity.contains('recommend')) {
        return section;
      }
    }
    return sections.isEmpty ? null : sections.first;
  }

  Map<String, dynamic>? _coverHeaders(ComicGridItem item) {
    final cover = item.coverUrl;
    if (cover == null || cover.isEmpty || item.sourceKey == null) return null;
    return ComicSource.find(
      item.sourceKey!,
    )?.getThumbnailLoadingConfig?.call(cover);
  }

  @override
  Widget build(BuildContext context) {
    final content = _content;
    final featured = _featuredSection(content.sections);
    final available = _availableSources;
    final resolvedKey = _resolveSelectedSourceKey(available);
    return Scaffold(
      backgroundColor: context.pageBackground,
      body: SafeArea(
        bottom: false,
        child: EasyRefresh(
          header: const CupertinoHeader(),
          onRefresh: _loadHome,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(
                child: _TopBar(
                  sourceLabel: _activeSourceLabel(available),
                  hasMultipleSources: available.length > 1,
                  onSelectSource: available.isEmpty
                      ? null
                      : () => _openSourcePickerSheet(available),
                ),
              ),
              if (available.length > 1 && resolvedKey != null)
                SliverToBoxAdapter(
                  child: _HomeSourceStrip(
                    sources: available,
                    selectedKey: resolvedKey,
                    onSelect: _selectSource,
                  ),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.xs)),
              SliverToBoxAdapter(
                child: HomeToolBar(entries: HomeToolBar.defaults(context)),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.lg)),
              if (_loading && content.sections.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: CircularProgressIndicator(
                      color: context.colorScheme.primary,
                      strokeWidth: 2.5,
                    ),
                  ),
                )
              else ...[
                for (final requirement in content.loginRequired)
                  SliverToBoxAdapter(
                    child: SourceLoginPrompt(requirement: requirement),
                  ),
                if (content.errors.isNotEmpty)
                  SliverToBoxAdapter(
                    child: _SourceErrors(
                      errors: content.errors,
                      retryingSources: _retryingSources,
                      loading: _loading,
                      onRetry: _retrySource,
                    ),
                  ),
                if (featured != null) ...[
                  SliverToBoxAdapter(child: _sectionHeader(featured)),
                  SliverToBoxAdapter(
                    child: FeaturedCarousel(
                      items: [
                        for (final comic in featured.comics)
                          FeaturedItem(
                            id: comic.id,
                            title: comic.title,
                            coverUrl: comic.cover,
                            tag: comic.subTitle,
                            badge: featured.sourceName,
                            sourceKey: featured.sourceKey,
                            headers: ComicSource.find(
                              featured.sourceKey,
                            )?.getThumbnailLoadingConfig?.call(comic.cover),
                          ),
                      ],
                      onTap: (item) => context.push(
                        _detailLocation(item.sourceKey, item.id),
                      ),
                    ),
                  ),
                  const SliverToBoxAdapter(
                    child: SizedBox(height: AppSpacing.lg),
                  ),
                ],
                for (final section in content.sections)
                  if (!identical(section, featured)) ...[
                    SliverToBoxAdapter(child: _sectionHeader(section)),
                    SliverToBoxAdapter(
                      child: ComicGrid(
                        items: [
                          for (final comic in section.comics)
                            ComicGridItem(
                              id: comic.id,
                              title: comic.title,
                              coverUrl: comic.cover,
                              subtitle: comic.subTitle,
                              sourceKey: section.sourceKey,
                            ),
                        ],
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        coverHeadersBuilder: _coverHeaders,
                        onItemTap: (item) => context.push(
                          _detailLocation(item.sourceKey, item.id),
                        ),
                      ),
                    ),
                    const SliverToBoxAdapter(
                      child: SizedBox(height: AppSpacing.lg),
                    ),
                  ],
                if (content.sections.isEmpty && content.loginRequired.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyState(
                      title: content.errors.isEmpty ? '暂无首页内容' : '内容加载失败',
                      subtitle: content.errors.isEmpty
                          ? '下拉刷新，稍后再看看'
                          : '请检查网络后重试',
                      actionLabel: '重试',
                      onAction: _loadHome,
                    ),
                  ),
                SliverToBoxAdapter(
                  child: SizedBox(height: floatingTabBarBottomInset(context)),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _sectionHeader(HomeContentSection section) {
    return SectionHeader(
      title: '${section.sourceName} · ${section.title}',
      actionLabel: section.moreQuery == null ? null : '更多',
      onAction: section.moreQuery == null
          ? null
          : () => context.push(_contentLocation(section)),
    );
  }

  String _contentLocation(HomeContentSection section) {
    final query = section.moreQuery!;
    return Uri(
      pathSegments: ['', 'content', section.sourceKey],
      queryParameters: {
        'kind': 'home',
        'category': query.categoryKey,
        if (query.param != null) 'param': query.param!,
        if (query.sort != null) 'sort': query.sort!,
      },
    ).toString();
  }

  String _detailLocation(String? sourceKey, String comicId) =>
      Uri(pathSegments: ['', 'detail', sourceKey ?? 'jm', comicId]).toString();
}

class _SourceErrors extends StatelessWidget {
  const _SourceErrors({
    required this.errors,
    required this.retryingSources,
    required this.loading,
    required this.onRetry,
  });

  final List<HomeSourceError> errors;
  final Set<String> retryingSources;
  final bool loading;
  final ValueChanged<String> onRetry;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
      child: Column(
        children: [
          for (final error in errors)
            Container(
              margin: const EdgeInsets.only(bottom: AppSpacing.xs),
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm,
                vertical: AppSpacing.xs,
              ),
              decoration: BoxDecoration(
                color: context.surfaceColor,
                borderRadius: AppRadius.brCard,
                border: Border.all(color: context.hairlineBorderColor),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.error_outline_rounded,
                    size: 18,
                    color: context.colorScheme.error,
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: Text(
                      '${error.sourceName}：${error.message}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: context.secondaryTextColor,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed:
                        loading || retryingSources.contains(error.sourceKey)
                        ? null
                        : () => onRetry(error.sourceKey),
                    child: Text(
                      loading
                          ? '刷新中'
                          : retryingSources.contains(error.sourceKey)
                          ? '重试中'
                          : '重试',
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.sourceLabel,
    required this.hasMultipleSources,
    required this.onSelectSource,
  });

  final String sourceLabel;
  final bool hasMultipleSources;
  final VoidCallback? onSelectSource;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.md,
        AppSpacing.xs,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Text(
            'JoyComic',
            style: AppTypography.largeTitle(
              context,
            ).copyWith(color: context.colorScheme.primary),
          ),
          const Spacer(),
          if (onSelectSource != null)
            InkWell(
              key: const Key('home-source-picker-button'),
              onTap: onSelectSource,
              borderRadius: AppRadius.pill(32),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: context.semanticColors.surfaceMuted,
                  borderRadius: AppRadius.pill(32),
                  border: Border.all(color: context.hairlineBorderColor),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      sourceLabel,
                      style: AppTypography.meta(context).copyWith(
                        color: context.primaryTextColor,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (hasMultipleSources) ...[
                      const SizedBox(width: 2),
                      Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 16,
                        color: context.secondaryTextColor,
                      ),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _HomeSourceStrip extends StatelessWidget {
  const _HomeSourceStrip({
    required this.sources,
    required this.selectedKey,
    required this.onSelect,
  });

  final List<ComicSource> sources;
  final String selectedKey;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 36,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        children: [
          for (final source in sources)
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.xs),
              child: _SourceFilterChip(
                label: source.name,
                selected: selectedKey == source.key,
                onTap: () => onSelect(source.key),
              ),
            ),
          _SourceFilterChip(
            label: '全部',
            selected: selectedKey == 'all',
            onTap: () => onSelect('all'),
          ),
        ],
      ),
    );
  }
}

class _SourceFilterChip extends StatelessWidget {
  const _SourceFilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: AppRadius.pill(36),
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: selected
              ? context.colorScheme.primary
              : context.semanticColors.surfaceMuted,
          borderRadius: AppRadius.pill(36),
        ),
        child: Text(
          label,
          style: AppTypography.meta(context).copyWith(
            color: selected
                ? context.colorScheme.onPrimary
                : context.secondaryTextColor,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}
