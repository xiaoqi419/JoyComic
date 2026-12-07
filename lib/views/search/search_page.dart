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

import '../../comic_source/comic_source.dart';
import '../../database/search_history_helper.dart';
import '../../foundation/comic_link_resolver.dart';
import '../../foundation/log.dart';
import '../../foundation/tag_translator.dart';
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

class _SearchPageState extends State<SearchPage> {
  late final TextEditingController _controller;
  final _focus = FocusNode();
  List<ComicGridItem> _results = const [];
  bool _loading = false;
  bool _searched = false;
  String? _error;

  /// 当前页码（分页用）。
  int _page = 1;

  /// 是否还有更多结果。
  bool _hasMore = true;

  /// 当前选中的搜索源（'all' 表示全部源，否则为具体 sourceKey，默认跟随 widget.sourceKey / 'jm'）。
  late String _selectedSourceKey = widget.sourceKey;

  @override
  void initState() {
    super.initState();
    final initialQuery = widget.initialQuery?.trim() ?? '';
    _controller = TextEditingController(text: initialQuery);
    _controller.addListener(() {
      if (mounted) setState(() {});
    });
    if (initialQuery.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _doSearch(initialQuery);
      });
    }
  }

  @override
  void dispose() {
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

  /// 选择要搜索的源。
  List<ComicSource> get _targetSources {
    final filter = _selectedSourceKey;
    if (filter == 'all') {
      return ComicSource.sources
          .where((s) => s.searchPageData?.loadPage != null)
          .toList();
    }
    final s = ComicSource.find(filter);
    return s != null ? [s] : [];
  }

  bool get _allowsDirectJm {
    final filter = _selectedSourceKey;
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
      preferredSourceKey: _selectedSourceKey,
    );
    if (resolved != null) {
      context.push(
        '/detail/${resolved.sourceKey}/${Uri.encodeComponent(resolved.comicId)}',
      );
      return;
    }
    _controller.text = raw;
    await _doSearch(raw);
  }

  Future<void> _doSearch(String kw) async {
    final normalized = kw.trim();
    if (normalized.isEmpty) return;
    final activeFilter = _selectedSourceKey;
    final resolved = resolveComicLinkOrId(
      normalized,
      preferredSourceKey: activeFilter,
    );
    if (resolved != null && _canOpenDirectSource(resolved.sourceKey, activeFilter)) {
      context.push(
        '/detail/${resolved.sourceKey}/${Uri.encodeComponent(resolved.comicId)}',
      );
      return;
    }
    final directId = directJmComicId(normalized);
    if (directId != null && _allowsDirectJm) {
      context.push('/detail/jm/$directId');
      return;
    }
    setState(() {
      _loading = true;
      _searched = true;
      _error = null;
      _results = const [];
      _page = 1;
      _hasMore = true;
    });
    final sources = _targetSources;
    if (sources.isEmpty) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '没有可用的搜索源';
      });
      return;
    }

    // 保存搜索历史
    _saveHistory(normalized);

    try {
      final futures = sources.map((s) async {
        final res = await s.searchPageData!.loadPage!(normalized, 1, const []);
        if (res.error) return <ComicGridItem>[];
        final items = res.data.map(
          (b) => ComicGridItem(
            id: b.id,
            title: b.title,
            coverUrl: b.cover,
            subtitle: b.subTitle,
            sourceKey: s.key,
          ),
        );
        return items.toList();
      });

      final results = await Future.wait(futures);
      if (!mounted) return;
      final merged = results.expand((e) => e).toList();
      Log.i('Search', 'keyword="$normalized" → ${merged.length} results');
      setState(() {
        _loading = false;
        _results = merged;
        _hasMore = merged.length >= 20;
        if (merged.isEmpty) _hasMore = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '搜索失败：$error';
      });
    }
  }

  /// 加载更多（分页）。
  Future<void> _loadMore() async {
    if (_loading || !_hasMore) return;
    setState(() => _loading = true);
    final nextPage = _page + 1;
    final sources = _targetSources;
    final futures = sources.map((s) async {
      final res = await s.searchPageData!.loadPage!(
        _controller.text,
        nextPage,
        const [],
      );
      if (res.error) return <ComicGridItem>[];
      return res.data.map(
        (b) => ComicGridItem(
          id: b.id,
          title: b.title,
          coverUrl: b.cover,
          subtitle: b.subTitle,
          sourceKey: s.key,
        ),
      );
    });
    final results = await Future.wait(futures);
    if (!mounted) return;
    final more = results.expand((e) => e).toList();
    setState(() {
      _loading = false;
      _page = nextPage;
      _results = [..._results, ...more];
      _hasMore = more.length >= 20;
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
                      onSubmitted: _doSearch,
                      onClear: () {
                        _controller.clear();
                        setState(() {
                          _searched = false;
                          _results = const [];
                        });
                      },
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
              current: _selectedSourceKey,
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
    if (_searched && _controller.text.trim().isNotEmpty) {
      unawaited(_doSearch(_controller.text));
    }
  }

  Widget _buildBodyContent() {
    if (_loading) {
      return const Center(
        child: SizedBox(
          width: 300,
          height: 400,
          child: LoadingGrid(crossAxisCount: 3, itemCount: 6),
        ),
      );
    }
    if (_searched) {
      if (_error != null) {
        return EmptyState(icon: Icons.error_outline_rounded, title: _error!);
      }
      if (_results.isEmpty) {
        return const EmptyState(
          icon: Icons.search_off_rounded,
          title: '未找到相关漫画',
          subtitle: '切换上方漫画源或换个关键词试试',
        );
      }
      final visibleResults = _selectedSourceKey == 'all'
          ? _results
          : _results
                .where((i) => i.sourceKey == _selectedSourceKey)
                .toList();
      return ComicGrid(
        items: visibleResults,
        onLoadMore: _hasMore ? _loadMore : null,
        hasMore: _hasMore,
        padding: EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.sm,
          AppSpacing.md,
          bottomContentInset(context),
        ),
        onItemTap: (i) => _onItemTap(i),
      );
    }
    final query = _controller.text.trim();
    final suggestions = query.length >= 2
        ? TagTranslator.instance.suggestTags(query, limit: 8)
        : const <TagSuggestion>[];
    return Column(
      children: [
        if (suggestions.isNotEmpty)
          Container(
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
                      _controller.text = s.tag;
                      _doSearch(s.tag);
                    },
                  ),
              ],
            ),
          ),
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
  });

  final TextEditingController controller;
  final FocusNode focus;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onClear;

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
              autofocus: true,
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
            InkWell(
              onTap: onClear,
              borderRadius: AppRadius.pill(20),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: context.surfaceColor,
                  borderRadius: AppRadius.pill(20),
                ),
                child: Text(
                  '清除',
                  style: AppTypography.meta(context).copyWith(
                    fontSize: 11,
                    color: context.secondaryTextColor,
                  ),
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
    final tags = <String>{};
    for (final s in ComicSource.sources) {
      if (s.searchPageData?.loadHotTags == null) continue;
      final res = await s.searchPageData!.loadHotTags!();
      if (!res.error && res.dataOrNull != null) {
        tags.addAll(res.data);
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
              InkWell(
                onTap: () {
                  try {
                    _historyHelper.clear();
                  } catch (_) {}
                  setState(() => _history = const []);
                },
                child: Icon(
                  Icons.delete_outline_rounded,
                  size: 18,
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
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: CircularProgressIndicator(
              color: context.colorScheme.primary,
              strokeWidth: 2,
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
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: active
              ? context.colorScheme.primaryContainer
              : context.surfaceColor,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: context.borderColor),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: active
                ? context.colorScheme.onPrimaryContainer
                : context.secondaryTextColor,
          ),
        ),
      ),
    );
  }
}
