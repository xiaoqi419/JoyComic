/// Dual-source video browsing page (JM + PicACG MacCMS) with categories & search.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:joycomic/theme/app_theme_context.dart';
import 'package:skeletonizer/skeletonizer.dart';

import '../../network/jm/jm_headers.dart';
import '../../network/jm/jm_network.dart';
import '../../network/jm/jm_video_adapter.dart';
import '../../network/maccms/maccms_video_network.dart';
import '../../network/res.dart';
import '../../network/video/video_source_models.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_safe_area.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../../theme/widgets/tactile_press.dart';
import '../common/widgets/empty_state.dart';

typedef JmVideoLoader =
    Future<Res<({List<JmVideoItem> items, int total})>> Function({
      int page,
      String videoType,
      String searchQuery,
      String subCategory,
    });

typedef MacCmsVideoLoader =
    Future<
      Res<
        ({
          List<UnifiedVideoItem> items,
          int total,
          List<VideoCategory> categories,
        })
      >
    >
    Function({
      int page,
      String typeId,
      String searchQuery,
    });

class VideoPage extends StatefulWidget {
  const VideoPage({
    super.key,
    this.loader,
    this.macCmsLoader,
    this.initialSource = VideoSourceType.jm,
  });

  final JmVideoLoader? loader;
  final MacCmsVideoLoader? macCmsLoader;
  final VideoSourceType initialSource;

  @override
  State<VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends State<VideoPage> {
  static const _jmTabs = <({String label, String type, String query})>[
    (label: '全部', type: '', query: ''),
    (label: '小电影', type: 'movie', query: ''),
    (label: 'Cosplay', type: 'cos', query: ''),
    (label: 'H动漫', type: 'video', query: ''),
    (label: '其他影片', type: 'dirt', query: ''),
    (label: '精选', type: 'movie_exclude', query: ''),
  ];

  late VideoSourceType _source = widget.initialSource;
  int _jmTabIndex = 0;
  String _dirtSubCategory = jmDirtSubCategories.first.key;

  List<VideoCategory> _macCmsCategories = const <VideoCategory>[];
  String _macCmsSelectedTypeId = '';
  String _macCmsSelectedParentId = '';

  final _search = TextEditingController();
  List<UnifiedVideoItem> _items = const <UnifiedVideoItem>[];
  int _page = 1;
  int _total = 0;
  int _generation = 0;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;

  JmVideoLoader get _jmLoader => widget.loader ?? JmNetwork().getVideos;
  MacCmsVideoLoader get _macCmsLoader =>
      widget.macCmsLoader ?? MacCmsVideoNetwork().getVideos;

  @override
  void initState() {
    super.initState();
    if (_source == VideoSourceType.picacg && widget.macCmsLoader == null) {
      _macCmsCategories = MacCmsVideoNetwork().cachedCategories;
    }
    _reload();
  }

  void _selectSource(VideoSourceType next) {
    if (_source == next) return;
    setState(() {
      _source = next;
      _error = null;
      _items = const <UnifiedVideoItem>[];
      _total = 0;
      if (next == VideoSourceType.picacg &&
          _macCmsCategories.isEmpty &&
          widget.macCmsLoader == null) {
        _macCmsCategories = MacCmsVideoNetwork().cachedCategories;
      }
    });
    _reload();
  }

  void _selectJmTab(int index) {
    if (_jmTabIndex == index) return;
    setState(() => _jmTabIndex = index);
    _reload();
  }

  void _selectMacCmsCategory(VideoCategory? category) {
    if (category == null) {
      if (_macCmsSelectedTypeId.isEmpty && _macCmsSelectedParentId.isEmpty) {
        return;
      }
      setState(() {
        _macCmsSelectedTypeId = '';
        _macCmsSelectedParentId = '';
      });
      _reload();
      return;
    }
    final nextParentId = category.isTopLevel ? category.id : category.parentId;
    if (_macCmsSelectedTypeId == category.id &&
        _macCmsSelectedParentId == nextParentId) {
      return;
    }
    setState(() {
      _macCmsSelectedTypeId = category.id;
      _macCmsSelectedParentId = nextParentId;
    });
    _reload();
  }

  Future<void> _reload() async {
    final generation = ++_generation;
    final activeSource = _source;
    setState(() {
      _loading = true;
      _loadingMore = false;
      _error = null;
      _page = 1;
    });
    final result = await _loadPage(1, activeSource);
    if (!mounted || generation != _generation || activeSource != _source) {
      return;
    }
    setState(() {
      _loading = false;
      if (result.error) {
        _error = result.errorMessageWithoutNull;
        _items = const <UnifiedVideoItem>[];
        _total = 0;
      } else {
        _items = result.data.items;
        _total = result.data.total;
        if (result.data.categories.isNotEmpty) {
          _macCmsCategories = result.data.categories;
        }
      }
    });
  }

  static String _itemIdentity(UnifiedVideoItem item) {
    final cleanId = item.id.trim();
    if (cleanId.isNotEmpty) return '${item.source.key}:$cleanId';
    return '${item.source.key}:title:${item.title.trim()}';
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _items.length >= _total) return;
    final generation = _generation;
    final activeSource = _source;
    setState(() => _loadingMore = true);
    final nextPage = _page + 1;
    final result = await _loadPage(nextPage, activeSource);
    if (!mounted || generation != _generation || activeSource != _source) {
      return;
    }
    if (result.error) {
      setState(() => _loadingMore = false);
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(result.errorMessageWithoutNull)),
        );
      return;
    }
    final seen = <String>{for (final item in _items) _itemIdentity(item)};
    final added = <UnifiedVideoItem>[];
    for (final item in result.data.items) {
      if (seen.add(_itemIdentity(item))) {
        added.add(item);
      }
    }
    setState(() {
      _loadingMore = false;
      _page = nextPage;
      _items = <UnifiedVideoItem>[..._items, ...added];
      _total = added.isEmpty ? _items.length : result.data.total;
      if (result.data.categories.isNotEmpty) {
        _macCmsCategories = result.data.categories;
      }
    });
  }

  Future<
    Res<
      ({
        List<UnifiedVideoItem> items,
        int total,
        List<VideoCategory> categories,
      })
    >
  >
  _loadPage(int page, VideoSourceType source) async {
    final typedQuery = _search.text.trim();
    if (source == VideoSourceType.picacg) {
      return _macCmsLoader(
        page: page,
        typeId: _macCmsSelectedTypeId,
        searchQuery: typedQuery,
      );
    }
    final tab = _jmTabs[_jmTabIndex];
    final jmResult = await _jmLoader(
      page: page,
      videoType: tab.type,
      searchQuery: typedQuery.isEmpty ? tab.query : typedQuery,
      subCategory: tab.type == 'dirt' ? _dirtSubCategory : '',
    );
    if (jmResult.error) return Res(null, errorMessage: jmResult.errorMessage);
    return Res((
      items: jmResult.data.items
          .map(jmVideoItemToUnified)
          .toList(growable: false),
      total: jmResult.data.total,
      categories: const <VideoCategory>[],
    ));
  }

  List<VideoCategory> get _topLevelMacCmsCategories {
    if (_macCmsCategories.isEmpty) return const <VideoCategory>[];
    final allIds = _macCmsCategories.map((c) => c.id).toSet();
    final tops = _macCmsCategories
        .where((c) => c.isTopLevel || !allIds.contains(c.parentId))
        .toList(growable: false);
    return tops.isNotEmpty ? tops : _macCmsCategories;
  }

  List<VideoCategory> get _childMacCmsCategories {
    if (_macCmsSelectedParentId.isEmpty) return const <VideoCategory>[];
    return _macCmsCategories
        .where((c) => c.parentId == _macCmsSelectedParentId && c.id != c.parentId)
        .toList(growable: false);
  }

  void _showAllMacCmsCategoriesSheet() {
    if (_macCmsCategories.isEmpty) return;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.surfaceColor,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            0,
            AppSpacing.md,
            AppSpacing.md,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                '全部分类（${_macCmsCategories.length}）',
                style: AppTypography.section(sheetContext).copyWith(fontSize: 16),
              ),
              const SizedBox(height: AppSpacing.sm),
              Flexible(
                child: SingleChildScrollView(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      ChoiceChip(
                        key: const Key('maccms-sheet-cat-all'),
                        label: const Text('全部'),
                        selected: _macCmsSelectedTypeId.isEmpty,
                        onSelected: (_) {
                          Navigator.of(sheetContext).pop();
                          _selectMacCmsCategory(null);
                        },
                      ),
                      ..._macCmsCategories.map(
                        (cat) => ChoiceChip(
                          key: ValueKey<String>('maccms-sheet-cat-${cat.id}'),
                          label: Text(cat.name),
                          selected: _macCmsSelectedTypeId == cat.id,
                          onSelected: (_) {
                            Navigator.of(sheetContext).pop();
                            _selectMacCmsCategory(cat);
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final activeJmTab = _jmTabs[_jmTabIndex];
    final scheme = context.colorScheme;
    final childCategories = _childMacCmsCategories;

    return Scaffold(
      backgroundColor: context.pageBackground,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: <Widget>[
            // Editorial header + dual-source pill
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.sm,
                AppSpacing.sm,
                AppSpacing.md,
                AppSpacing.xs,
              ),
              child: Row(
                children: <Widget>[
                  IconButton(
                    icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 19),
                    onPressed: () => Navigator.of(context).maybePop(),
                    tooltip: '返回',
                  ),
                  const SizedBox(width: 2),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text('影视', style: AppTypography.section(context)),
                        Text(
                          _source == VideoSourceType.picacg
                              ? '哔咔动漫 · 全分类直连'
                              : '多线路高清播放',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.meta(context).copyWith(
                            color: context.secondaryTextColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: context.elevatedSurfaceColor,
                      borderRadius: AppRadius.pill(36),
                      border: Border.all(
                        color: context.hairlineBorderColor,
                        width: 0.6,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: VideoSourceType.values.map((src) {
                        final selected = src == _source;
                        return GestureDetector(
                          key: ValueKey<String>('video-source-${src.key}'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () {
                            HapticFeedback.selectionClick();
                            _selectSource(src);
                          },
                          child: AnimatedContainer(
                            duration: AppMotion.quick,
                            constraints: const BoxConstraints(minHeight: 34),
                            alignment: Alignment.center,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: selected
                                  ? scheme.primary
                                  : Colors.transparent,
                              borderRadius: AppRadius.pill(30),
                            ),
                            child: Text(
                              src.label,
                              style: AppTypography.meta(context).copyWith(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: selected
                                    ? scheme.onPrimary
                                    : context.secondaryTextColor,
                              ),
                            ),
                          ),
                        );
                      }).toList(growable: false),
                    ),
                  ),
                ],
              ),
            ),
            // Pill search input
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.md,
                AppSpacing.xs,
                AppSpacing.md,
                AppSpacing.sm,
              ),
              child: Container(
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: context.elevatedSurfaceColor,
                  borderRadius: AppRadius.pill(44),
                  border: Border.all(color: context.hairlineBorderColor),
                ),
                child: Row(
                  children: <Widget>[
                    Icon(
                      Icons.search_rounded,
                      size: 18,
                      color: context.tertiaryTextColor,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        key: const Key('video-search-field'),
                        controller: _search,
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => _reload(),
                        decoration: InputDecoration(
                          hintText: _source == VideoSourceType.picacg
                              ? '搜索哔咔动漫 / 影视'
                              : '搜索影视',
                          border: InputBorder.none,
                          isDense: true,
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: _reload,
                      icon: Icon(
                        Icons.refresh_rounded,
                        size: 18,
                        color: context.secondaryTextColor,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (_source == VideoSourceType.jm) ...<Widget>[
              // JM segmented pool tabs
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                child: Container(
                  height: 40,
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: context.elevatedSurfaceColor,
                    borderRadius: AppRadius.brLg,
                    border: Border.all(
                      color: context.hairlineBorderColor,
                      width: 0.6,
                    ),
                  ),
                  child: ListView.builder(
                    scrollDirection: Axis.horizontal,
                    itemCount: _jmTabs.length,
                    itemBuilder: (context, index) {
                      final selected = index == _jmTabIndex;
                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          _selectJmTab(index);
                        },
                        child: AnimatedContainer(
                          duration: AppMotion.quick,
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: selected
                                ? context.surfaceColor
                                : context.elevatedSurfaceColor.withValues(
                                    alpha: 0,
                                  ),
                            borderRadius: AppRadius.brMd,
                          ),
                          child: Text(
                            _jmTabs[index].label,
                            style: AppTypography.meta(context).copyWith(
                              fontWeight: FontWeight.w600,
                              color: selected
                                  ? context.primaryTextColor
                                  : context.secondaryTextColor,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              if (activeJmTab.type == 'dirt')
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.xs),
                  child: SizedBox(
                    height: 36,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.md,
                      ),
                      itemCount: jmDirtSubCategories.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 6),
                      itemBuilder: (_, index) {
                        final sub = jmDirtSubCategories[index];
                        final selected = _dirtSubCategory == sub.key;
                        return ChoiceChip(
                          key: ValueKey<String>('dirt-sub-${sub.key}'),
                          label: Text(sub.label),
                          selected: selected,
                          selectedColor: scheme.primary,
                          labelStyle: TextStyle(
                            fontSize: 12,
                            color: selected
                                ? scheme.onPrimary
                                : context.secondaryTextColor,
                          ),
                          visualDensity: VisualDensity.compact,
                          onSelected: (picked) {
                            if (!picked || _dirtSubCategory == sub.key) return;
                            setState(() => _dirtSubCategory = sub.key);
                            _reload();
                          },
                        );
                      },
                    ),
                  ),
                ),
            ] else ...<Widget>[
              // PicACG MacCMS top-level categories + "全部分类" expander
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: SizedBox(
                        height: 36,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          children: <Widget>[
                            ChoiceChip(
                              key: const Key('maccms-cat-all'),
                              label: const Text('全部'),
                              selected: _macCmsSelectedTypeId.isEmpty,
                              selectedColor: scheme.primary,
                              labelStyle: TextStyle(
                                fontSize: 12,
                                color: _macCmsSelectedTypeId.isEmpty
                                    ? scheme.onPrimary
                                    : context.secondaryTextColor,
                              ),
                              visualDensity: VisualDensity.compact,
                              onSelected: (_) => _selectMacCmsCategory(null),
                            ),
                            ..._topLevelMacCmsCategories.map((cat) {
                              final selected =
                                  _macCmsSelectedTypeId == cat.id ||
                                  _macCmsSelectedParentId == cat.id;
                              return Padding(
                                padding: const EdgeInsets.only(left: 6),
                                child: ChoiceChip(
                                  key: ValueKey<String>(
                                    'maccms-cat-${cat.id}',
                                  ),
                                  label: Text(cat.name),
                                  selected: selected,
                                  selectedColor: scheme.primary,
                                  labelStyle: TextStyle(
                                    fontSize: 12,
                                    color: selected
                                        ? scheme.onPrimary
                                        : context.secondaryTextColor,
                                  ),
                                  visualDensity: VisualDensity.compact,
                                  onSelected: (_) => _selectMacCmsCategory(cat),
                                ),
                              );
                            }),
                          ],
                        ),
                      ),
                    ),
                    if (_macCmsCategories.isNotEmpty)
                      TextButton.icon(
                        key: const Key('maccms-all-categories-btn'),
                        style: TextButton.styleFrom(
                          minimumSize: const Size(0, 38),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () {
                          HapticFeedback.selectionClick();
                          _showAllMacCmsCategoriesSheet();
                        },
                        icon: const Icon(Icons.tune_rounded, size: 15),
                        label: Text(
                          '分类(${_macCmsCategories.length})',
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                  ],
                ),
              ),
              if (childCategories.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.xs),
                  child: SizedBox(
                    height: 34,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.md,
                      ),
                      itemCount: childCategories.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 6),
                      itemBuilder: (_, index) {
                        final sub = childCategories[index];
                        final selected = _macCmsSelectedTypeId == sub.id;
                        return ChoiceChip(
                          key: ValueKey<String>('maccms-sub-${sub.id}'),
                          label: Text(sub.name),
                          selected: selected,
                          selectedColor: scheme.primary,
                          labelStyle: TextStyle(
                            fontSize: 11.5,
                            color: selected
                                ? scheme.onPrimary
                                : context.secondaryTextColor,
                          ),
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) => _selectMacCmsCategory(sub),
                        );
                      },
                    ),
                  ),
                ),
            ],
            const SizedBox(height: AppSpacing.sm),
            Expanded(child: _buildBody()),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return _VideoLoadingSkeleton(bottomInset: bottomContentInset(context));
    }
    if (_error != null && _items.isEmpty) {
      return EmptyState(
        icon: Icons.cloud_off_rounded,
        title: '加载失败',
        subtitle: _error,
        actionLabel: '重试',
        onAction: _reload,
      );
    }
    if (_items.isEmpty) {
      return EmptyState(
        icon: Icons.movie_filter_outlined,
        title: '暂无影视内容',
        subtitle: '换个分类或关键词试试',
        actionLabel: '刷新',
        onAction: _reload,
      );
    }
    final activeJmType = _jmTabs[_jmTabIndex].type;
    return RefreshIndicator(
      onRefresh: _reload,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: <Widget>[
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
            sliver: SliverGrid.builder(
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                crossAxisSpacing: AppSpacing.sm,
                mainAxisSpacing: AppSpacing.md,
                childAspectRatio: 1.02,
              ),
              itemCount: _items.length,
              itemBuilder: (_, index) => _VideoCard(
                item: _items[index],
                onTap: () {
                  final item = _items[index];
                  if (item.source == VideoSourceType.picacg) {
                    context.push(
                      Uri(
                        path: '/video/player/${item.id}',
                        queryParameters: <String, String>{
                          'source': VideoSourceType.picacg.key,
                          'title': item.title,
                        },
                      ).toString(),
                    );
                    return;
                  }
                  final effectiveType = item.videoType.isNotEmpty
                      ? item.videoType
                      : activeJmType;
                  context.push(
                    Uri(
                      path: '/video/player/${item.id}',
                      queryParameters: <String, String>{
                        'title': item.title,
                        if (effectiveType.isNotEmpty)
                          'videoType': effectiveType,
                        if (item.backlink.isNotEmpty) 'backlink': item.backlink,
                      },
                    ).toString(),
                  );
                },
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                AppSpacing.md,
                AppSpacing.md,
                AppSpacing.md,
                bottomContentInset(context),
              ),
              child: _items.length < _total
                  ? FilledButton.tonal(
                      key: const Key('video-load-more'),
                      onPressed: _loadingMore ? null : _loadMore,
                      child: Text(_loadingMore ? '加载中…' : '加载更多'),
                    )
                  : const SizedBox.shrink(),
            ),
          ),
        ],
      ),
    );
  }
}

class _VideoCard extends StatelessWidget {
  const _VideoCard({required this.item, required this.onTap});

  final UnifiedVideoItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final badgeText = item.remarks.isNotEmpty
        ? item.remarks
        : (item.videoType.isNotEmpty ? item.videoType : 'HLS');

    return TactilePress(
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.brMd,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            ClipRRect(
              borderRadius: AppRadius.brMd,
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    item.coverUrl.isEmpty
                        ? ColoredBox(
                            color: context.elevatedSurfaceColor,
                            child: Icon(
                              Icons.movie_outlined,
                              color: context.tertiaryTextColor,
                            ),
                          )
                        : Image.network(
                            item.coverUrl,
                            headers: item.source == VideoSourceType.jm
                                ? imageHeaders()
                                : null,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => ColoredBox(
                              color: context.elevatedSurfaceColor,
                              child: Icon(
                                Icons.broken_image_outlined,
                                color: context.tertiaryTextColor,
                              ),
                            ),
                          ),
                    Positioned(
                      right: 6,
                      bottom: 6,
                      child: Container(
                        constraints: const BoxConstraints(maxWidth: 120),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: context.semanticColors.imageScrimSoft,
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          badgeText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.meta(context).copyWith(
                            fontSize: 10,
                            color: context.onImageColor,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              item.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppTypography.cardTitle(context).copyWith(fontSize: 12.5),
            ),
            if (item.subtitle.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  item.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.meta(context).copyWith(
                    fontSize: 11,
                    color: context.tertiaryTextColor,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _VideoLoadingSkeleton extends StatelessWidget {
  const _VideoLoadingSkeleton({required this.bottomInset});

  final double bottomInset;

  @override
  Widget build(BuildContext context) {
    final semantic = context.semanticColors;
    return Skeletonizer(
      enabled: true,
      effect: ShimmerEffect(
        baseColor: semantic.shimmerBase,
        highlightColor: semantic.shimmerHighlight,
      ),
      child: GridView.builder(
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          AppSpacing.md,
          0,
          AppSpacing.md,
          bottomInset,
        ),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          crossAxisSpacing: AppSpacing.sm,
          mainAxisSpacing: AppSpacing.md,
          childAspectRatio: 1.02,
        ),
        itemCount: 8,
        itemBuilder: (_, __) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            AspectRatio(
              aspectRatio: 16 / 9,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: semantic.shimmerBase,
                  borderRadius: AppRadius.brMd,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Container(
              height: 12,
              decoration: BoxDecoration(
                color: semantic.shimmerBase,
                borderRadius: AppRadius.brSm,
              ),
            ),
            const SizedBox(height: 6),
            FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: 0.58,
              child: Container(
                height: 10,
                decoration: BoxDecoration(
                  color: semantic.shimmerBase,
                  borderRadius: AppRadius.brSm,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
