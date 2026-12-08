/// JM video browsing page — editorial pill pools & 16:9 widescreen cards.
library;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:joycomic/theme/app_theme_context.dart';

import '../../network/jm/jm_headers.dart';
import '../../network/jm/jm_network.dart';
import '../../network/res.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_safe_area.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';

typedef JmVideoLoader =
    Future<Res<({List<JmVideoItem> items, int total})>> Function({
      int page,
      String videoType,
      String searchQuery,
      String subCategory,
    });

class VideoPage extends StatefulWidget {
  const VideoPage({super.key, this.loader});

  final JmVideoLoader? loader;

  @override
  State<VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends State<VideoPage> {
  static const _tabs = <({String label, String type, String query})>[
    (label: '全部', type: '', query: ''),
    (label: '小电影', type: 'movie', query: ''),
    (label: 'Cosplay', type: 'cos', query: ''),
    (label: 'H动漫', type: 'video', query: ''),
    (label: '其他影片', type: 'dirt', query: ''),
    (label: '精选', type: 'movie_exclude', query: ''),
  ];

  int _tabIndex = 0;
  final _search = TextEditingController();
  String _dirtSubCategory = jmDirtSubCategories.first.key;
  List<JmVideoItem> _items = const <JmVideoItem>[];
  int _page = 1;
  int _total = 0;
  int _generation = 0;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;

  JmVideoLoader get _loader => widget.loader ?? JmNetwork().getVideos;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _selectTab(int index) {
    if (_tabIndex == index) return;
    setState(() => _tabIndex = index);
    _reload();
  }

  Future<void> _reload() async {
    final generation = ++_generation;
    setState(() {
      _loading = true;
      _loadingMore = false;
      _error = null;
      _page = 1;
    });
    final result = await _loadPage(1);
    if (!mounted || generation != _generation) return;
    setState(() {
      _loading = false;
      if (result.error) {
        _error = result.errorMessageWithoutNull;
        _items = const <JmVideoItem>[];
        _total = 0;
      } else {
        _items = result.data.items;
        _total = result.data.total;
      }
    });
  }

  static String _itemIdentity(JmVideoItem item) {
    final cleanId = item.id.trim();
    if (cleanId.isNotEmpty) return cleanId;
    return 'title:${item.title.trim()}';
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _items.length >= _total) return;
    final generation = _generation;
    setState(() => _loadingMore = true);
    final nextPage = _page + 1;
    final result = await _loadPage(nextPage);
    if (!mounted || generation != _generation) return;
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
    final added = <JmVideoItem>[];
    for (final item in result.data.items) {
      if (seen.add(_itemIdentity(item))) {
        added.add(item);
      }
    }
    setState(() {
      _loadingMore = false;
      _page = nextPage;
      _items = <JmVideoItem>[..._items, ...added];
      _total = added.isEmpty ? _items.length : result.data.total;
    });
  }

  Future<Res<({List<JmVideoItem> items, int total})>> _loadPage(int page) {
    final tab = _tabs[_tabIndex];
    final typedQuery = _search.text.trim();
    return _loader(
      page: page,
      videoType: tab.type,
      searchQuery: typedQuery.isEmpty ? tab.query : typedQuery,
      subCategory: tab.type == 'dirt' ? _dirtSubCategory : '',
    );
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final activeTab = _tabs[_tabIndex];
    final scheme = context.colorScheme;
    return Scaffold(
      backgroundColor: context.pageBackground,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: <Widget>[
            // Editorial header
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
                          '即时签发 HLS 播放链路',
                          style: AppTypography.meta(context).copyWith(
                            color: context.secondaryTextColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: context.successColor.withValues(alpha: 0.14),
                      borderRadius: AppRadius.pill(24),
                    ),
                    child: Text(
                      '免缓存直连',
                      style: AppTypography.meta(context).copyWith(
                        color: context.successColor,
                        fontWeight: FontWeight.w600,
                      ),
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
                        decoration: const InputDecoration(
                          hintText: '搜索影视',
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
            // Segmented pool tabs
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
                  itemCount: _tabs.length,
                  itemBuilder: (context, index) {
                    final selected = index == _tabIndex;
                    return GestureDetector(
                      onTap: () => _selectTab(index),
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
                          _tabs[index].label,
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
            if (activeTab.type == 'dirt')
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
            const SizedBox(height: AppSpacing.sm),
            Expanded(child: _buildBody()),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null && _items.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(_error!),
            TextButton(onPressed: _reload, child: const Text('重试')),
          ],
        ),
      );
    }
    final activeTabType = _tabs[_tabIndex].type;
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
                  final effectiveType = item.videoType.isNotEmpty
                      ? item.videoType
                      : activeTabType;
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

  final JmVideoItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final subtitleParts = <String>[
      if (item.works.isNotEmpty) item.works.first,
      if (item.characters.isNotEmpty) item.characters.first,
    ];
    final subtitle = subtitleParts.join(' · ');

    return InkWell(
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
                  item.photo.isEmpty
                      ? ColoredBox(
                          color: context.elevatedSurfaceColor,
                          child: Icon(
                            Icons.movie_outlined,
                            color: context.tertiaryTextColor,
                          ),
                        )
                      : Image.network(
                          item.photo,
                          headers: imageHeaders(),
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
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: context.semanticColors.imageScrimSoft,
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        item.videoType.isNotEmpty ? item.videoType : 'HLS',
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
          if (subtitle.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                subtitle,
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
    );
  }
}
