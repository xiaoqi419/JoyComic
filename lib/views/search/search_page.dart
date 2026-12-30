/// 搜索页（全局搜索）。
///
/// 结构：
/// 1. 搜索框 + 源切换（默认全部源，可切到单源）
/// 2. 未搜索：历史记录 + 热门搜索词
/// 3. 搜索中：loading
/// 4. 有结果：结果网格
///
/// 功能集成说明：
/// - 搜索调 `source.searchPageData.loadPage(keyword, page, options)`。
/// - 多源并行搜索：遍历 `ComicSource.sources`，每个有 searchPageData 的源
///   并行请求，结果合并去重，按源 chip 标识（sourceKey）。
/// - 热门词：两源 loadHotTags API。
/// - 搜索历史已持久化到 sqlite3。
/// - 当前已集成真实数据。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:joycomic/theme/app_theme_context.dart';
import 'package:go_router/go_router.dart';
import 'package:skeletonizer/skeletonizer.dart';

import '../../comic_source/comic_source.dart';
import '../../database/search_history_helper.dart';
import '../../foundation/comic_link_resolver.dart';
import '../../foundation/log.dart';
import '../../foundation/source_session_notifier.dart';
import '../../foundation/tag_translator.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_safe_area.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../common/utils/source_login_guard.dart';
import '../common/widgets/comic_grid.dart';
import '../common/widgets/empty_state.dart';
import '../common/widgets/loading_grid.dart';
import '../detail/detail_navigation.dart';

String? directJmComicId(String input) {
  return RegExp(
    r'^\s*(?:jm)?\s*(\d+)\s*$',
    caseSensitive: false,
  ).firstMatch(input)?.group(1);
}

class SearchPage extends StatefulWidget {
  const SearchPage({super.key, this.sourceKey = 'jm', this.initialQuery});

  /// 'all' = 全部源并行；否则单源搜索（默认禁漫 `jm`）。
  final String sourceKey;
  final String? initialQuery;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchSourceFailure {
  const _SearchSourceFailure({
    required this.sourceKey,
    required this.sourceName,
    required this.message,
    required this.needsLogin,
  });

  final String sourceKey;
  final String sourceName;
  final String message;
  final bool needsLogin;
}

class _SearchPageState extends State<SearchPage> {
  late final TextEditingController _controller;
  final _focus = FocusNode();
  List<ComicGridItem> _results = const [];
  List<_SearchSourceFailure> _failedSources = const [];
  // 仅记录已返回首页且还有下一页的源，失败重试时保留原页码。
  final Map<String, int> _nextPages = {};
  bool _loading = false;
  bool _loadingMore = false;
  bool _searched = false;
  String? _error;
  String? _loginSourceKey;
  String _activeQuery = '';
  int _searchGeneration = 0;

  bool get _hasMore => _nextPages.isNotEmpty;

  /// 当前选中的搜索源（'all' 表示全部源，否则为具体 sourceKey，默认跟随 widget.sourceKey / 'jm'）。
  late String _selectedSourceKey = widget.sourceKey;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialQuery?.trim() ?? '');
    _controller.addListener(_onControllerChanged);
    _focus.addListener(_onFocusChanged);
    SourceSessionNotifier.instance.addListener(_onSourceSessionChanged);
    final initialQuery = _controller.text.trim();
    if (initialQuery.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _doSearch(initialQuery);
      });
    }
  }

  void _onControllerChanged() {
    if (!mounted) return;
    if (_searched && _controller.text.trim().isEmpty) {
      _resetToHome();
    } else {
      setState(() {});
    }
  }

  void _onFocusChanged() {
    if (mounted) setState(() {});
  }

  void _resetToHome({bool clearText = false}) {
    _searchGeneration++;
    if (clearText) {
      _controller.clear();
    }
    setState(() {
      _searched = false;
      _loading = false;
      _loadingMore = false;
      _error = null;
      _loginSourceKey = null;
      _failedSources = const [];
      _nextPages.clear();
      _activeQuery = '';
      _results = const [];
    });
  }

  void _onSourceSessionChanged() {
    if (!mounted || !_searched || _activeQuery.isEmpty) return;
    final changed = SourceSessionNotifier.instance.lastChangedSourceKey;
    if (changed == null) return;
    final activeKey = _effectiveSourceKey;
    if (activeKey == 'all' || activeKey == changed) {
      unawaited(_doSearch(_activeQuery));
    }
  }

  @override
  void dispose() {
    SourceSessionNotifier.instance.removeListener(_onSourceSessionChanged);
    _controller.removeListener(_onControllerChanged);
    _focus.removeListener(_onFocusChanged);
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  // ============================ 搜索逻辑 ============================

  List<({String key, String label})> get _sourceOptions {
    final searchable = ComicSource.sources
        .where((s) => s.searchPageData?.loadPage != null)
        .toList(growable: false);
    if (searchable.isEmpty) {
      return const <({String key, String label})>[
        (key: 'jm', label: '禁漫'),
        (key: 'all', label: '全部'),
      ];
    }
    final ordered = <({String key, String label})>[
      for (final s in searchable)
        if (s.key == 'jm') (key: s.key, label: s.name),
      for (final s in searchable)
        if (s.key != 'jm') (key: s.key, label: s.name),
      (key: 'all', label: '全部'),
    ];
    return ordered;
  }

  /// 当前实际生效的搜索源 key（若默认源被关闭则自动回退到首个可搜源）。
  String get _effectiveSourceKey {
    if (_selectedSourceKey == 'all') return 'all';
    final selected = ComicSource.find(_selectedSourceKey);
    if (selected?.searchPageData?.loadPage != null) {
      return _selectedSourceKey;
    }
    final first = ComicSource.sources
        .where((s) => s.searchPageData?.loadPage != null)
        .firstOrNull;
    return first?.key ?? _selectedSourceKey;
  }

  /// 选择要搜索的源。
  List<ComicSource> get _targetSources {
    final filter = _effectiveSourceKey;
    if (filter == 'all') {
      return ComicSource.sources
          .where((s) => s.searchPageData?.loadPage != null)
          .toList();
    }
    final s = ComicSource.find(filter);
    return s != null && s.searchPageData?.loadPage != null ? [s] : [];
  }

  bool get _allowsDirectJm {
    final filter = _effectiveSourceKey;
    return filter == 'jm' ||
        (filter == 'all' && ComicSource.find('jm') != null);
  }

  bool _canOpenDirectSource(String sourceKey, String activeFilter) {
    if (activeFilter == sourceKey) return true;
    return activeFilter == 'all' && ComicSource.find(sourceKey) != null;
  }

  Future<void> _openFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = data?.text?.trim() ?? '';
    if (!mounted) return;
    if (raw.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('剪贴板为空')),
      );
      return;
    }
    final resolved = resolveComicLinkOrId(
      raw,
      preferredSourceKey: _effectiveSourceKey,
    );
    if (resolved != null) {
      context.push(
        detailComicRoute(
          sourceKey: resolved.sourceKey,
          comicId: resolved.comicId,
        ),
      );
      return;
    }
    _controller.text = raw;
    await _doSearch(raw);
  }

  bool _sourceHasMore(dynamic subData, int fetchedCount, int currentPage) {
    if (fetchedCount <= 0) return false;
    if (subData is int && subData > 0) {
      return subData > currentPage;
    }
    return true;
  }

  Future<
    ({
      ComicSource source,
      List<ComicGridItem> items,
      _SearchSourceFailure? failure,
      bool hasMore,
    })
  >
  _querySingleSource(ComicSource source, String query, int page) async {
    if (source.requiresLoginForBrowsing && !source.isLogin) {
      return (
        source: source,
        items: const <ComicGridItem>[],
        failure: _SearchSourceFailure(
          sourceKey: source.key,
          sourceName: source.name,
          message: '${source.name}需要先登录才能搜索',
          needsLogin: true,
        ),
        hasMore: false,
      );
    }
    try {
      final res = await source.searchPageData!.loadPage!(
        query,
        page,
        const <String>[],
      );
      if (res.error) {
        final msg = res.errorMessageWithoutNull;
        final needsLogin = msg.contains('未登录') || msg.contains('登录已过期');
        return (
          source: source,
          items: const <ComicGridItem>[],
          failure: _SearchSourceFailure(
            sourceKey: source.key,
            sourceName: source.name,
            message: msg,
            needsLogin: needsLogin,
          ),
          hasMore: false,
        );
      }
      final items = res.data
          .map(
            (b) => ComicGridItem(
              id: b.id,
              title: b.title,
              coverUrl: b.cover,
              subtitle: b.subTitle,
              sourceKey: source.key,
            ),
          )
          .toList(growable: false);
      return (
        source: source,
        items: items,
        failure: null,
        hasMore: _sourceHasMore(res.subData, items.length, page),
      );
    } catch (error) {
      return (
        source: source,
        items: const <ComicGridItem>[],
        failure: _SearchSourceFailure(
          sourceKey: source.key,
          sourceName: source.name,
          message: error.toString(),
          needsLogin: false,
        ),
        hasMore: false,
      );
    }
  }

  Future<void> _doSearch(String kw) async {
    final normalized = kw.trim();
    if (normalized.isEmpty) return;
    _focus.unfocus();
    final activeFilter = _effectiveSourceKey;
    final resolved = resolveComicLinkOrId(
      normalized,
      preferredSourceKey: activeFilter,
    );
    if (resolved != null && _canOpenDirectSource(resolved.sourceKey, activeFilter)) {
      context.push(
        detailComicRoute(
          sourceKey: resolved.sourceKey,
          comicId: resolved.comicId,
        ),
      );
      return;
    }
    final directId = directJmComicId(normalized);
    if (directId != null && _allowsDirectJm) {
      context.push(detailComicRoute(sourceKey: 'jm', comicId: directId));
      return;
    }

    final generation = ++_searchGeneration;
    setState(() {
      _loading = true;
      _loadingMore = false;
      _searched = true;
      _error = null;
      _loginSourceKey = null;
      _failedSources = const [];
      _nextPages.clear();
      _results = const [];
      _activeQuery = normalized;
    });
    final sources = _targetSources;
    if (sources.isEmpty) {
      if (!mounted || generation != _searchGeneration) return;
      setState(() {
        _loading = false;
        _error = '没有可用的搜索源';
      });
      return;
    }

    _saveHistory(normalized);

    var firstPageCount = 0;
    final completed =
        <
          String,
          ({
            ComicSource source,
            List<ComicGridItem> items,
            _SearchSourceFailure? failure,
            bool hasMore,
          })
        >{};

    await Future.wait([
      for (final s in sources)
        _querySingleSourceWithTimeout(s, normalized, 1).then((outcome) {
              if (!mounted || generation != _searchGeneration) return;
              completed[s.key] = outcome;
              if (outcome.hasMore) _nextPages[s.key] = 2;
              final merged = <ComicGridItem>[];
              final failures = <_SearchSourceFailure>[];
              for (final ordered in sources) {
                final item = completed[ordered.key];
                if (item == null) continue;
                merged.addAll(item.items);
                if (item.failure != null) failures.add(item.failure!);
              }
              final allDone = completed.length == sources.length;
              String? errorMsg;
              String? loginKey;
              if (allDone && merged.isEmpty && failures.isNotEmpty) {
                if (failures.length == 1) {
                  errorMsg = failures.first.message;
                  if (failures.first.needsLogin) {
                    loginKey = failures.first.sourceKey;
                  }
                } else {
                  errorMsg = failures
                      .map((f) => '${f.sourceName}：${f.message}')
                      .join('\n');
                }
              }
              // Keep initial skeleton up while waiting only if nothing has landed yet.
              final stillInitialLoading = !allDone && merged.isEmpty;
              setState(() {
                _loading = stillInitialLoading;
                // 慢源返回时只重排各源首页，保留快源已追加的所有分页。
                _results = [...merged, ..._results.skip(firstPageCount)];
                firstPageCount = merged.length;
                _failedSources = failures;
                _error = errorMsg;
                _loginSourceKey = loginKey;
              });
            }),
    ]);

    if (!mounted || generation != _searchGeneration) return;
    Log.i(
      'Search',
      'source=$activeFilter keyword="$normalized" → ${_results.length} results, failures=${_failedSources.length}',
    );
  }

  Future<
    ({
      ComicSource source,
      List<ComicGridItem> items,
      _SearchSourceFailure? failure,
      bool hasMore,
    })
  >
  _querySingleSourceWithTimeout(ComicSource source, String query, int page) {
    return _querySingleSource(source, query, page).timeout(
      const Duration(seconds: 25),
      onTimeout: () => (
        source: source,
        items: const <ComicGridItem>[],
        failure: _SearchSourceFailure(
          sourceKey: source.key,
          sourceName: source.name,
          message: '${source.name}搜索超时',
          needsLogin: false,
        ),
        hasMore: false,
      ),
    );
  }

  /// 加载更多（分页）。
  Future<void> _loadMore() async {
    if (_loading || _loadingMore || !_hasMore || _activeQuery.isEmpty) return;
    final sources = _targetSources
        .where((s) => _nextPages.containsKey(s.key))
        .toList(growable: false);
    if (sources.isEmpty) {
      setState(_nextPages.clear);
      return;
    }

    final generation = _searchGeneration;
    setState(() => _loadingMore = true);

    final outcomes = await Future.wait([
      for (final s in sources)
        _querySingleSourceWithTimeout(s, _activeQuery, _nextPages[s.key]!),
    ]);
    if (!mounted || generation != _searchGeneration) return;

    final more = <ComicGridItem>[];
    final seenIds = <String>{
      for (final existing in _results) '${existing.sourceKey}|${existing.id}',
    };
    var anySucceeded = false;
    String? firstError;
    for (final outcome in outcomes) {
      if (outcome.failure != null) {
        firstError ??= '${outcome.source.name}：${outcome.failure!.message}';
        continue;
      }
      anySucceeded = true;
      var addedForSource = 0;
      for (final item in outcome.items) {
        if (seenIds.add('${item.sourceKey}|${item.id}')) {
          more.add(item);
          addedForSource++;
        }
      }
      final key = outcome.source.key;
      if (!outcome.hasMore || addedForSource == 0) {
        _nextPages.remove(key);
      } else {
        _nextPages[key] = _nextPages[key]! + 1;
      }
    }

    if (!anySucceeded) {
      setState(() => _loadingMore = false);
      if (firstError != null && firstError.isNotEmpty) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('加载更多失败：$firstError')));
      }
      return;
    }

    setState(() {
      _loadingMore = false;
      _results = [..._results, ...more];
    });
  }

  // ============================ 搜索历史 ============================

  final _historyHelper = SearchHistoryHelper();

  void _saveHistory(String kw) {
    try {
      _historyHelper.addKeyword(kw);
    } catch (_) {
      // Headless widget tests may run SearchPage without initializing JoyDatabase.
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return Scaffold(
      backgroundColor: context.pageBackground,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.xs,
                AppSpacing.sm,
                AppSpacing.md,
                AppSpacing.xs,
              ),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 19),
                    onPressed: () => Navigator.of(context).maybePop(),
                    tooltip: '返回',
                  ),
                  Expanded(
                    child: _SearchField(
                      controller: _controller,
                      focus: _focus,
                      autofocus:
                          widget.initialQuery == null ||
                          widget.initialQuery!.trim().isEmpty,
                      onSubmitted: _doSearch,
                      onClear: () => _resetToHome(clearText: true),
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    key: const Key('search-clipboard-button'),
                    tooltip: '识别剪贴板编号/链接直达',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.content_paste_go_rounded, size: 19),
                    onPressed: _openFromClipboard,
                  ),
                  const SizedBox(width: 2),
                  InkWell(
                    onTap: () => _doSearch(_controller.text),
                    borderRadius: AppRadius.pill(36),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.primary,
                        borderRadius: AppRadius.pill(36),
                      ),
                      child: Text(
                        '搜索',
                        style: AppTypography.meta(context).copyWith(
                          color: scheme.onPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            _SourceFilterBar(
              options: _sourceOptions,
              current: _effectiveSourceKey,
              onChanged: _onSourceSelected,
            ),
            Expanded(child: _buildBodyContent()),
          ],
        ),
      ),
    );
  }

  void _onSourceSelected(String nextSourceKey) {
    if (_selectedSourceKey == nextSourceKey) return;
    setState(() => _selectedSourceKey = nextSourceKey);
    if (!_searched) return;
    final pendingQuery = _controller.text.trim().isNotEmpty
        ? _controller.text.trim()
        : _activeQuery;
    if (pendingQuery.isNotEmpty) {
      unawaited(_doSearch(pendingQuery));
    } else {
      _resetToHome();
    }
  }

  Map<String, dynamic>? _coverHeaders(ComicGridItem item) {
    final url = item.coverUrl?.trim() ?? '';
    final key = item.sourceKey?.trim() ?? '';
    if (url.isEmpty || key.isEmpty) return null;
    return ComicSource.find(key)?.getThumbnailLoadingConfig?.call(url);
  }

  Widget _buildTagSuggestions(String query) {
    final suggestions = query.length >= 2
        ? TagTranslator.instance.suggestTags(query, limit: 8)
        : const <TagSuggestion>[];
    if (suggestions.isEmpty) return const SizedBox.shrink();
    final useZhTag = const {'jm', 'picacg', 'htmanga'}.contains(
      _effectiveSourceKey,
    );
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.xs,
        AppSpacing.md,
        AppSpacing.xs,
      ),
      color: context.semanticColors.surfaceMuted,
      child: Wrap(
        spacing: AppSpacing.xs,
        runSpacing: AppSpacing.xxs,
        children: [
          for (final s in suggestions)
            ActionChip(
              key: ValueKey<String>('tag-suggest-${s.tag}'),
              label: Text(
                '${s.translated} · ${s.tag}',
                style: AppTypography.meta(context),
              ),
              visualDensity: VisualDensity.compact,
              shape: RoundedRectangleBorder(
                borderRadius: AppRadius.pill(28),
              ),
              onPressed: () {
                final nextQuery = useZhTag ? s.translated : s.tag;
                _controller.text = nextQuery;
                _doSearch(nextQuery);
              },
            ),
        ],
      ),
    );
  }

  Widget _buildBodyContent() {
    final query = _controller.text.trim();
    final showSuggestions =
        query.length >= 2 &&
        (!_searched || (_focus.hasFocus && query != _activeQuery));
    if (_loading) {
      return Padding(
        padding: EdgeInsets.only(bottom: bottomContentInset(context)),
        child: const LoadingGrid(crossAxisCount: 3, itemCount: 9),
      );
    }
    if (_searched) {
      if (_error != null) {
        final loginKey = _loginSourceKey;
        return EmptyState(
          icon: loginKey != null
              ? Icons.lock_outline_rounded
              : Icons.error_outline_rounded,
          title: loginKey != null ? '需要登录后搜索' : '搜索出错了',
          subtitle: _error,
          actionLabel: loginKey != null ? '去登录' : '重试',
          onAction: () async {
            if (loginKey != null) {
              final ok = await context.push<bool>(
                '/login?source=${Uri.encodeComponent(loginKey)}',
              );
              if (ok == true && mounted && _activeQuery.isNotEmpty) {
                unawaited(_doSearch(_activeQuery));
              }
              return;
            }
            if (_activeQuery.isNotEmpty) {
              unawaited(_doSearch(_activeQuery));
            }
          },
        );
      }
      final activeKey = _effectiveSourceKey;
      final visibleResults = activeKey == 'all'
          ? _results
          : _results.where((i) => i.sourceKey == activeKey).toList();
      if (visibleResults.isEmpty) {
        return EmptyState(
          icon: Icons.search_off_rounded,
          title: '未找到相关漫画',
          subtitle: '切换上方漫画源或换个关键词试试',
          actionLabel: '重试',
          onAction: () {
            if (_activeQuery.isNotEmpty) {
              unawaited(_doSearch(_activeQuery));
            }
          },
        );
      }
      return Column(
        children: [
          if (showSuggestions) _buildTagSuggestions(query),
          if (_failedSources.isNotEmpty)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(
                AppSpacing.md,
                AppSpacing.xs,
                AppSpacing.md,
                0,
              ),
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm,
                vertical: AppSpacing.xs,
              ),
              decoration: BoxDecoration(
                color: context.semanticColors.surfaceMuted,
                borderRadius: AppRadius.brSm,
                border: Border.all(color: context.hairlineBorderColor),
              ),
              child: Text(
                '部分源暂未返回：${_failedSources.map((f) => f.needsLogin ? '${f.sourceName}(需登录)' : f.sourceName).join('、')}',
                style: AppTypography.meta(context).copyWith(
                  color: context.secondaryTextColor,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          Expanded(
            child: ComicGrid(
              items: visibleResults,
              loading: _loadingMore,
              onRefresh: () => _doSearch(_activeQuery),
              onLoadMore: _loadMore,
              hasMore: _hasMore,
              coverHeadersBuilder: _coverHeaders,
              padding: EdgeInsets.fromLTRB(
                AppSpacing.md,
                AppSpacing.sm,
                AppSpacing.md,
                bottomContentInset(context),
              ),
              onItemTap: (i) => _onItemTap(i),
            ),
          ),
        ],
      );
    }
    return Column(
      children: [
        if (showSuggestions) _buildTagSuggestions(query),
        Expanded(
          child: _SearchHome(
            onHistoryTap: (kw) {
              _controller.text = kw;
              _doSearch(kw);
            },
            onHotTap: (kw) {
              _controller.text = kw;
              _doSearch(kw);
            },
          ),
        ),
      ],
    );
  }

  void _onItemTap(ComicGridItem item) async {
    final sk = item.sourceKey ?? 'jm';
    final loggedIn = await ensureSourceLoggedIn(context, sk);
    if (!loggedIn) return;
    if (!mounted) return;
    context.push(detailComicRoute(sourceKey: sk, comicId: item.id));
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.focus,
    required this.onSubmitted,
    required this.onClear,
    this.autofocus = true,
  });

  final TextEditingController controller;
  final FocusNode focus;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onClear;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: context.elevatedSurfaceColor,
        borderRadius: AppRadius.pill(44),
        border: Border.all(color: context.hairlineBorderColor, width: 0.6),
      ),
      child: Row(
        children: [
          Icon(
            Icons.search_rounded,
            color: context.tertiaryTextColor,
            size: 18,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focus,
              textInputAction: TextInputAction.search,
              onSubmitted: onSubmitted,
              autofocus: autofocus,
              style: TextStyle(color: context.primaryTextColor, fontSize: 14),
              decoration: InputDecoration(
                hintText: '搜作品名、作者、标签或车号 (如 JM1494761)...',
                hintStyle: TextStyle(
                  color: context.tertiaryTextColor,
                  fontSize: 13,
                ),
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ),
          if (controller.text.isNotEmpty)
            SizedBox(
              width: 32,
              height: 32,
              child: IconButton(
                padding: EdgeInsets.zero,
                tooltip: '清除',
                onPressed: () {
                  HapticFeedback.selectionClick();
                  onClear();
                },
                icon: Icon(
                  Icons.cancel_rounded,
                  size: 18,
                  color: context.tertiaryTextColor,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SearchHome extends StatefulWidget {
  const _SearchHome({required this.onHistoryTap, required this.onHotTap});
  final ValueChanged<String> onHistoryTap;
  final ValueChanged<String> onHotTap;

  @override
  State<_SearchHome> createState() => _SearchHomeState();
}

class _SearchHomeState extends State<_SearchHome> {
  List<String> _hotTags = const [];
  bool _loadingTags = true;
  List<String> _history = const [];
  final _historyHelper = SearchHistoryHelper();

  @override
  void initState() {
    super.initState();
    try {
      _history = _historyHelper.getHistory();
    } catch (_) {
      _history = const <String>[];
    }
    _loadHotTags();
  }

  Future<void> _loadHotTags() async {
    final eligible = ComicSource.sources
        .where(
          (s) =>
              s.searchPageData?.loadHotTags != null &&
              !(s.requiresLoginForBrowsing && !s.isLogin),
        )
        .toList(growable: false);
    final tags = <String>{};
    if (eligible.isNotEmpty) {
      final responses = await Future.wait([
        for (final s in eligible)
          () async {
            try {
              final res = await s.searchPageData!
                  .loadHotTags!()
                  .timeout(const Duration(seconds: 8));
              return !res.error && res.dataOrNull != null
                  ? res.data
                  : const <String>[];
            } catch (_) {
              return const <String>[];
            }
          }(),
      ]);
      for (final list in responses) {
        tags.addAll(list);
      }
    }
    if (tags.isEmpty) {
      tags.addAll(['校园恋爱', '奇幻冒险', '同人', '完结佳作', '新番改编', '百合']);
    }
    if (!mounted) return;
    setState(() {
      _hotTags = tags.toList();
      _loadingTags = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.md,
        AppSpacing.md,
        bottomContentInset(context),
      ),
      children: [
        Row(
          children: [
            Text(
              '搜索历史',
              style: AppTypography.meta(context).copyWith(
                fontWeight: FontWeight.w600,
                color: context.tertiaryTextColor,
              ),
            ),
            const Spacer(),
            if (_history.isNotEmpty)
              IconButton(
                tooltip: '清空搜索历史',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                onPressed: () {
                  HapticFeedback.selectionClick();
                  try {
                    _historyHelper.clear();
                  } catch (_) {}
                  setState(() => _history = const []);
                },
                icon: Icon(
                  Icons.delete_outline_rounded,
                  size: 19,
                  color: context.tertiaryTextColor,
                ),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.xs),
        if (_history.isEmpty)
          Text(
            '暂无历史记录',
            style: AppTypography.meta(context).copyWith(
              color: context.tertiaryTextColor,
            ),
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _history
                .map((k) => _Chip(label: k, onTap: () => widget.onHistoryTap(k)))
                .toList(),
          ),
        const SizedBox(height: AppSpacing.xl),
        Text(
          '热门检索词 / 车号直达',
          style: AppTypography.meta(context).copyWith(
            fontWeight: FontWeight.w600,
            color: context.tertiaryTextColor,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        if (_loadingTags)
          Skeletonizer(
            enabled: true,
            effect: ShimmerEffect(
              baseColor: context.semanticColors.shimmerBase,
              highlightColor: context.semanticColors.shimmerHighlight,
            ),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: const [
                _SkeletonTagPill(width: 72),
                _SkeletonTagPill(width: 88),
                _SkeletonTagPill(width: 64),
                _SkeletonTagPill(width: 96),
                _SkeletonTagPill(width: 76),
                _SkeletonTagPill(width: 82),
              ],
            ),
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: _hotTags
                .map(
                  (k) => _Chip(
                    label: k,
                    hot: true,
                    onTap: () => widget.onHotTap(k),
                  ),
                )
                .toList(),
          ),
      ],
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.onTap, this.hot = false});
  final String label;
  final VoidCallback onTap;
  final bool hot;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: context.elevatedSurfaceColor,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: context.hairlineBorderColor, width: 0.5),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hot) ...[
              Icon(
                Icons.local_fire_department_rounded,
                size: 13,
                color: context.colorScheme.tertiary,
              ),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 13,
                color: hot ? context.warningColor : context.secondaryTextColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 源筛选栏：动态展示所有支持搜索的漫画源 + 全部（默认禁漫 `jm`）。
class _SourceFilterBar extends StatelessWidget {
  const _SourceFilterBar({
    required this.options,
    required this.current,
    required this.onChanged,
  });

  final List<({String key, String label})> options;
  final String current;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 48,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: 6,
        ),
        itemCount: options.length,
        separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.xs),
        itemBuilder: (context, index) {
          final opt = options[index];
          return _FilterChip(
            key: ValueKey<String>('search-source-${opt.key}'),
            label: opt.label,
            active: current == opt.key,
            onTap: () => onChanged(opt.key),
          );
        },
      ),
    );
  }
}

class _SkeletonTagPill extends StatelessWidget {
  const _SkeletonTagPill({required this.width});
  final double width;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: 30,
      decoration: BoxDecoration(
        color: context.semanticColors.shimmerBase,
        borderRadius: AppRadius.pill(30),
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    super.key,
    required this.label,
    required this.active,
    required this.onTap,
  });
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      borderRadius: AppRadius.pill(36),
      child: AnimatedContainer(
        duration: AppMotion.quick,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: active ? scheme.primary : context.elevatedSurfaceColor,
          borderRadius: AppRadius.pill(36),
          border: Border.all(
            color: active ? scheme.primary : context.hairlineBorderColor,
            width: 0.8,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: active ? scheme.onPrimary : context.secondaryTextColor,
          ),
        ),
      ),
    );
  }
}
