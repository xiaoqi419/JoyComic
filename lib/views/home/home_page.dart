/// Home page populated from each source's real discovery sections.
library;

import 'dart:async';

import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter/material.dart';
import 'package:joycomic/theme/app_theme_context.dart';
import 'package:go_router/go_router.dart';

import '../../comic_source/comic_source.dart';
import '../../comic_source/source_speed_test.dart';
import '../../database/read_record_helper.dart';
import '../../foundation/app_data.dart';
import '../../foundation/log.dart';
import '../../foundation/page_snapshot_cache.dart';
import '../../foundation/source_session_notifier.dart';
import '../../network/base_comic.dart';
import '../../network/res.dart';
import '../../theme/app_gradients.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_safe_area.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../../theme/widgets/glass_surface.dart';
import '../common/source_content_models.dart';
import '../common/widgets/comic_cover.dart';
import '../common/widgets/comic_grid.dart';
import '../common/widgets/empty_state.dart';
import '../common/widgets/section_header.dart';
import '../common/widgets/source_login_prompt.dart';
import 'widgets/home_tool_bar.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  List<HomeSourceResult> _sourceResults = const [];
  final Map<String, List<HomeSourceResult>> _memoryCache =
      <String, List<HomeSourceResult>>{};
  final Map<String, DateTime> _lastFetchedAt = <String, DateTime>{};
  final Set<String> _retryingSources = <String>{};
  final RequestGenerationGate _requestGeneration = RequestGenerationGate();
  final PageController _heroController = PageController();
  int _heroIndex = 0;
  List<ReadRecord> _continueReading = const <ReadRecord>[];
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
    ReadRecordNotifier.instance.addListener(_refreshContinueReading);
    _refreshContinueReading();
    unawaited(_initLoadWithSnapshot());
  }

  void _refreshContinueReading() {
    try {
      final records = ReadRecordHelper().list(limit: 10);
      if (!mounted) {
        _continueReading = records;
      } else {
        setState(() => _continueReading = records);
      }
    } catch (_) {
      // Database may be uninitialized in isolated widget tests.
    }
  }

  Future<void> _initLoadWithSnapshot() async {
    await _hydrateSnapshotForKey(_resolveSelectedSourceKey(_availableSources));
    if (!mounted) return;
    await _loadHome();
  }

  Future<bool> _hydrateSnapshotForKey(String? resolvedKey) async {
    if (resolvedKey == null || resolvedKey == 'all') return false;
    final snap = await PageSnapshotCache.instance.loadHomeSections(resolvedKey);
    if (snap == null || snap.sections.isEmpty || !mounted) return false;
    final sourceName =
        ComicSource.find(resolvedKey)?.name ?? resolvedKey;
    final cachedResult = <HomeSourceResult>[
      HomeSourceResult(
        sourceKey: resolvedKey,
        sourceName: sourceName,
        result: resFromCachedSections(snap.sections),
      ),
    ];
    _memoryCache[resolvedKey] = cachedResult;
    if (_sourceResults.isEmpty) {
      setState(() {
        _sourceResults = cachedResult;
        _loading = false;
      });
    }
    return true;
  }

  @override
  void dispose() {
    _heroController.dispose();
    SourceSessionNotifier.instance.removeListener(_handleSourceSessionChanged);
    AppData.instance.homeSourceNotifier.removeListener(
      _handleDefaultSourceChanged,
    );
    ReadRecordNotifier.instance.removeListener(_refreshContinueReading);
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
    final cached = _memoryCache[sourceKey];
    final fetchedAt = _lastFetchedAt[sourceKey];
    final isFresh =
        cached != null &&
        fetchedAt != null &&
        DateTime.now().difference(fetchedAt) < const Duration(minutes: 10);
    setState(() {
      _selectedSourceKey = sourceKey;
      _heroIndex = 0;
      if (cached != null) {
        _sourceResults = cached;
        _loading = false;
      } else {
        _sourceResults = const [];
        _loading = true;
      }
    });
    if (_heroController.hasClients) {
      _heroController.jumpToPage(0);
    }
    if (isFresh) return;
    if (cached == null) {
      unawaited(_hydrateSnapshotForKey(sourceKey).then((_) {
        if (mounted && _selectedSourceKey == sourceKey) {
          unawaited(_loadHome());
        }
      }));
    } else {
      unawaited(_loadHome());
    }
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

    if (mounted && _sourceResults.isEmpty) {
      setState(() {
        _loading = true;
        _retryingSources.clear();
      });
    } else if (mounted) {
      setState(() => _retryingSources.clear());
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
          if (!result.result.error && result.result.data.isNotEmpty) {
            final singleList = <HomeSourceResult>[result];
            _memoryCache[source.key] = singleList;
            _lastFetchedAt[source.key] = DateTime.now();
            unawaited(
              PageSnapshotCache.instance.saveHomeSections(
                source.key,
                result.result.data,
              ),
            );
          }
          final ordered = <HomeSourceResult>[
            for (final s in sources)
              if (completedByKey.containsKey(s.key)) completedByKey[s.key]!,
          ]..sort(
              (a, b) =>
                  (slotOrder[a.sourceKey] ?? 0).compareTo(
                    slotOrder[b.sourceKey] ?? 0,
                  ),
            );
          if (sources.length > 1) {
            _memoryCache['all'] = ordered;
            _lastFetchedAt['all'] = DateTime.now();
          }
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

  int? _fastestLatencyMs(String? sourceKey) {
    final reports = SourceSpeedTester.instance.latestReports;
    int? best;
    for (final entry in reports.entries) {
      if (sourceKey != null &&
          sourceKey != 'all' &&
          entry.key != sourceKey) {
        continue;
      }
      final ms = entry.value.fastestApi?.latencyMs;
      if (ms != null && (best == null || ms < best)) best = ms;
    }
    return best;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final content = _content;
    final featured = _featuredSection(content.sections);
    final heroComics = featured == null
        ? const <BaseComic>[]
        : featured.comics.take(3).toList(growable: false);
    final available = _availableSources;
    final resolvedKey = _resolveSelectedSourceKey(available);
    final fastestMs = _fastestLatencyMs(resolvedKey);

    return Scaffold(
      backgroundColor: context.pageBackground,
      body: EasyRefresh(
        header: const CupertinoHeader(),
        onRefresh: _loadHome,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            if (featured != null && heroComics.isNotEmpty)
              SliverToBoxAdapter(
                child: _FullBleedHero(
                  section: featured,
                  comics: heroComics,
                  heroController: _heroController,
                  currentIndex: _heroIndex,
                  onPageChanged: (index) => setState(() => _heroIndex = index),
                  sourceLabel: _activeSourceLabel(available),
                  hasMultipleSources: available.length > 1,
                  fastestLatencyMs: fastestMs,
                  onSelectSource: available.isEmpty
                      ? null
                      : () => _openSourcePickerSheet(available),
                  onSpeedTest: () => context.push('/settings/sources'),
                  onSearch: () => context.push('/search'),
                  onOpenDetail: (comic) => context.push(
                    _detailLocation(featured.sourceKey, comic.id),
                  ),
                ),
              )
            else
              SliverToBoxAdapter(
                child: SafeArea(
                  bottom: false,
                  child: _TopBar(
                    sourceLabel: _activeSourceLabel(available),
                    hasMultipleSources: available.length > 1,
                    fastestLatencyMs: fastestMs,
                    onSelectSource: available.isEmpty
                        ? null
                        : () => _openSourcePickerSheet(available),
                    onSpeedTest: () => context.push('/settings/sources'),
                    onSearch: () => context.push('/search'),
                  ),
                ),
              ),
            const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.sm)),
            SliverToBoxAdapter(
              child: HomeToolBar(entries: HomeToolBar.defaults(context)),
            ),
            if (_continueReading.isNotEmpty) ...[
              const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.md)),
              SliverToBoxAdapter(
                child: _ContinueReadingShelf(
                  records: _continueReading,
                  onOpenHistory: () => context.push('/history'),
                  onSelect: (record) =>
                      context.push(_detailLocation(record.source, record.comic)),
                ),
              ),
            ],
            if (available.length > 1 && resolvedKey != null) ...[
              const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.md)),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.md,
                    0,
                    AppSpacing.md,
                    AppSpacing.xs,
                  ),
                  child: Row(
                    children: [
                      Text('当前源精选', style: AppTypography.section(context)),
                      const SizedBox(width: AppSpacing.xs),
                      Text(
                        _activeSourceLabel(available),
                        style: AppTypography.meta(context).copyWith(
                          color: context.colorScheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: _HomeSourceStrip(
                  sources: available,
                  selectedKey: resolvedKey,
                  onSelect: _selectSource,
                ),
              ),
            ],
            const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.md)),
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
              if (featured != null && featured.comics.length > 3) ...[
                SliverToBoxAdapter(child: _sectionHeader(featured)),
                SliverToBoxAdapter(
                  child: ComicGrid(
                    items: [
                      for (final comic in featured.comics.skip(3))
                        ComicGridItem(
                          id: comic.id,
                          title: comic.title,
                          coverUrl: comic.cover,
                          subtitle: comic.subTitle,
                          sourceKey: featured.sourceKey,
                        ),
                    ],
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    coverHeadersBuilder: _coverHeaders,
                    onItemTap: (item) =>
                        context.push(_detailLocation(item.sourceKey, item.id)),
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

class _FullBleedHero extends StatelessWidget {
  const _FullBleedHero({
    required this.section,
    required this.comics,
    required this.heroController,
    required this.currentIndex,
    required this.onPageChanged,
    required this.sourceLabel,
    required this.hasMultipleSources,
    required this.fastestLatencyMs,
    required this.onSelectSource,
    required this.onSpeedTest,
    required this.onSearch,
    required this.onOpenDetail,
  });

  final HomeContentSection section;
  final List<BaseComic> comics;
  final PageController heroController;
  final int currentIndex;
  final ValueChanged<int> onPageChanged;
  final String sourceLabel;
  final bool hasMultipleSources;
  final int? fastestLatencyMs;
  final VoidCallback? onSelectSource;
  final VoidCallback onSpeedTest;
  final VoidCallback onSearch;
  final ValueChanged<BaseComic> onOpenDetail;

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.paddingOf(context).top;
    final heroHeight = 368.0 + topInset;
    final safeIndex = currentIndex.clamp(0, comics.length - 1);
    final current = comics[safeIndex];
    final colors = context.semanticColors;
    final scheme = context.colorScheme;
    final onImage = context.onImageColor;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return SizedBox(
          height: heroHeight,
          width: width,
          child: Stack(
            fit: StackFit.expand,
            children: [
              PageView.builder(
                controller: heroController,
                itemCount: comics.length,
                onPageChanged: onPageChanged,
                itemBuilder: (context, index) {
                  final comic = comics[index];
                  final headers = ComicSource.find(
                    section.sourceKey,
                  )?.getThumbnailLoadingConfig?.call(comic.cover);
                  return GestureDetector(
                    onTap: () => onOpenDetail(comic),
                    child: ComicCover(
                      url: comic.cover,
                      width: width,
                      aspectRatio: width / heroHeight,
                      radius: 0,
                      elevation: false,
                      border: false,
                      fit: BoxFit.cover,
                      headers: headers,
                    ),
                  );
                },
              ),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: topInset + 96,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: AppGradients.imageScrimTop(colors),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 228,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: AppGradients.heroCanvasFade(
                        colors,
                        context.pageBackground,
                      ),
                    ),
                  ),
                ),
              ),
              // Floating brand bar inside top safe area
              Positioned(
                top: topInset + 10,
                left: AppSpacing.md,
                right: AppSpacing.md,
                child: Row(
                  children: [
                    Text(
                      'JoyComic',
                      style: AppTypography.largeTitle(context).copyWith(
                        fontSize: 22,
                        color: onImage,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    if (onSelectSource != null)
                      InkWell(
                        key: const Key('home-source-picker-button'),
                        onTap: onSelectSource,
                        borderRadius: AppRadius.pill(32),
                        child: GlassSurface(
                          borderRadius: AppRadius.pill(32),
                          blurSigma: 16,
                          shadows: const <BoxShadow>[],
                          backgroundColor: colors.imageScrimSoft,
                          borderColor: onImage.withValues(alpha: 0.28),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                sourceLabel,
                                style: AppTypography.meta(context).copyWith(
                                  color: onImage,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (hasMultipleSources) ...[
                                const SizedBox(width: 2),
                                Icon(
                                  Icons.keyboard_arrow_down_rounded,
                                  size: 16,
                                  color: onImage,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    const Spacer(),
                    InkWell(
                      onTap: onSpeedTest,
                      borderRadius: AppRadius.pill(32),
                      child: GlassSurface(
                        borderRadius: AppRadius.pill(32),
                        blurSigma: 16,
                        shadows: const <BoxShadow>[],
                        backgroundColor: colors.imageScrimSoft,
                        borderColor: onImage.withValues(alpha: 0.24),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                color: context.successColor,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              fastestLatencyMs != null
                                  ? '${fastestLatencyMs}ms'
                                  : '测速',
                              style: AppTypography.meta(context).copyWith(
                                color: onImage,
                                fontWeight: FontWeight.w600,
                                fontFeatures: const <FontFeature>[
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    InkWell(
                      onTap: onSearch,
                      borderRadius: AppRadius.pill(34),
                      child: GlassSurface(
                        borderRadius: AppRadius.pill(34),
                        blurSigma: 16,
                        shadows: const <BoxShadow>[],
                        backgroundColor: colors.imageScrimSoft,
                        borderColor: onImage.withValues(alpha: 0.24),
                        padding: const EdgeInsets.all(7),
                        child: Icon(
                          Icons.search_rounded,
                          size: 18,
                          color: onImage,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              // Bottom metadata + primary vermilion CTA
              Positioned(
                left: AppSpacing.md,
                right: AppSpacing.md,
                bottom: 24,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: GestureDetector(
                        onTap: () => onOpenDetail(current),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: scheme.primary,
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  child: Text(
                                    section.title,
                                    style: AppTypography.meta(context).copyWith(
                                      color: scheme.onPrimary,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    section.sourceName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTypography.meta(context).copyWith(
                                      color: onImage.withValues(alpha: 0.9),
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              current.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.section(context).copyWith(
                                fontSize: 21,
                                height: 1.2,
                                color: onImage,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (current.subTitle.trim().isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                current.subTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTypography.meta(context).copyWith(
                                  color: onImage.withValues(alpha: 0.8),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    FilledButton(
                      onPressed: () => onOpenDetail(current),
                      style: FilledButton.styleFrom(
                        backgroundColor: scheme.primary,
                        foregroundColor: scheme.onPrimary,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: AppRadius.pill(40),
                        ),
                        elevation: 2,
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '立即阅读',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          SizedBox(width: 4),
                          Icon(Icons.play_arrow_rounded, size: 16),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (comics.length > 1)
                Positioned(
                  left: AppSpacing.md,
                  bottom: 8,
                  child: Row(
                    children: [
                      for (var i = 0; i < comics.length; i++)
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 200),
                          margin: const EdgeInsets.only(right: 5),
                          height: 5,
                          width: i == safeIndex ? 18 : 5,
                          decoration: BoxDecoration(
                            color: i == safeIndex
                                ? scheme.primary
                                : context.primaryTextColor.withValues(
                                    alpha: 0.35,
                                  ),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _ContinueReadingShelf extends StatelessWidget {
  const _ContinueReadingShelf({
    required this.records,
    required this.onOpenHistory,
    required this.onSelect,
  });

  final List<ReadRecord> records;
  final VoidCallback onOpenHistory;
  final ValueChanged<ReadRecord> onSelect;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
          child: Row(
            children: [
              Text('继续阅读', style: AppTypography.section(context)),
              const Spacer(),
              InkWell(
                onTap: onOpenHistory,
                borderRadius: BorderRadius.circular(16),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 4,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '历史',
                        style: AppTypography.meta(context).copyWith(
                          color: context.secondaryTextColor,
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 16,
                        color: context.secondaryTextColor,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        SizedBox(
          height: 194,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            itemCount: records.length,
            separatorBuilder: (_, __) => const SizedBox(width: AppSpacing.sm),
            itemBuilder: (context, index) {
              final record = records[index];
              final headers = ComicSource.find(
                record.source,
              )?.getThumbnailLoadingConfig?.call(record.cover);
              final total = record.pageCount > 0 ? record.pageCount : 1;
              final progress = ((record.pageNo + 1) / total).clamp(0.08, 1.0);
              return GestureDetector(
                onTap: () => onSelect(record),
                child: SizedBox(
                  width: 108,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Stack(
                        children: [
                          ComicCover(
                            url: record.cover,
                            width: 108,
                            radius: AppRadius.md,
                            headers: headers,
                          ),
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: ClipRRect(
                              borderRadius: const BorderRadius.vertical(
                                bottom: Radius.circular(AppRadius.md),
                              ),
                              child: SizedBox(
                                height: 4,
                                child: Stack(
                                  children: [
                                    Container(
                                      color: context.semanticColors
                                          .imageScrimStrong
                                          .withValues(alpha: 0.4),
                                    ),
                                    FractionallySizedBox(
                                      widthFactor: progress,
                                      child: Container(
                                        color: context.colorScheme.primary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        record.title.isEmpty ? record.comic : record.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.cardTitle(context).copyWith(
                          fontSize: 12.5,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        record.chapterTitle.isNotEmpty
                            ? record.chapterTitle
                            : '第 ${record.pageNo + 1} 页',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.meta(context).copyWith(
                          color: context.secondaryTextColor,
                          fontFeatures: const <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.sourceLabel,
    required this.hasMultipleSources,
    required this.fastestLatencyMs,
    required this.onSelectSource,
    required this.onSpeedTest,
    required this.onSearch,
  });

  final String sourceLabel;
  final bool hasMultipleSources;
  final int? fastestLatencyMs;
  final VoidCallback? onSelectSource;
  final VoidCallback onSpeedTest;
  final VoidCallback onSearch;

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
          const SizedBox(width: AppSpacing.xs),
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
          const Spacer(),
          InkWell(
            onTap: onSpeedTest,
            borderRadius: AppRadius.pill(32),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: context.semanticColors.surfaceMuted,
                borderRadius: AppRadius.pill(32),
                border: Border.all(color: context.hairlineBorderColor),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: context.successColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    fastestLatencyMs != null ? '${fastestLatencyMs}ms' : '测速',
                    style: AppTypography.meta(context).copyWith(
                      color: context.secondaryTextColor,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          IconButton(
            onPressed: onSearch,
            icon: const Icon(Icons.search_rounded),
            tooltip: '搜索',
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
