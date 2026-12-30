/// 收藏库：合并本地缓存与已登录漫画源的远端收藏。
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:joycomic/theme/app_theme_context.dart';
import 'package:go_router/go_router.dart';

import '../../comic_source/comic_source.dart';
import '../../database/favorites_helper.dart';
import '../../database/read_record_helper.dart';
import '../../foundation/log.dart';
import '../../foundation/source_session_notifier.dart';
import '../../theme/app_motion.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_safe_area.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../common/utils/source_login_guard.dart';
import '../common/widgets/comic_cover.dart';
import '../common/widgets/empty_state.dart';
import '../common/widgets/loading_grid.dart';
import '../detail/detail_navigation.dart';

List<ComicSource> _defaultSourcesProvider() => ComicSource.sources;

/// 收藏页统一条目。一个条目可同时存在于 SQLite 与远端。
class FavoriteLibraryItem {
  const FavoriteLibraryItem({
    required this.sourceKey,
    required this.comicId,
    required this.title,
    required this.coverUrl,
    required this.author,
    this.favoritedAt = 0,
    this.folder = defaultFavoriteFolder,
    this.isLocal = false,
    this.isRemote = false,
  });

  final String sourceKey;
  final String comicId;
  final String title;
  final String coverUrl;
  final String author;
  final int favoritedAt;
  final String folder;
  final bool isLocal;
  final bool isRemote;

  FavoriteLibraryItem merge(FavoriteLibraryItem newer) {
    final resolvedFolder = newer.folder != defaultFavoriteFolder
        ? newer.folder
        : folder;
    return FavoriteLibraryItem(
      sourceKey: sourceKey,
      comicId: comicId,
      title: newer.title.isNotEmpty ? newer.title : title,
      coverUrl: newer.coverUrl.isNotEmpty ? newer.coverUrl : coverUrl,
      author: newer.author.isNotEmpty ? newer.author : author,
      favoritedAt: math.max(favoritedAt, newer.favoritedAt),
      folder: resolvedFolder,
      isLocal: isLocal || newer.isLocal,
      isRemote: isRemote || newer.isRemote,
    );
  }
}

/// 按 `(sourceKey, comicId)` 合并，远端非空元数据优先，本地时间用于稳定排序。
List<FavoriteLibraryItem> mergeFavoriteLibraryItems({
  required Iterable<FavoriteLibraryItem> local,
  required Iterable<FavoriteLibraryItem> remote,
}) {
  final merged = <(String, String), FavoriteLibraryItem>{};
  for (final item in <FavoriteLibraryItem>[...local, ...remote]) {
    final key = (item.sourceKey, item.comicId);
    merged[key] = merged[key]?.merge(item) ?? item;
  }
  final result = merged.values.toList();
  result.sort((a, b) {
    final byTime = b.favoritedAt.compareTo(a.favoritedAt);
    if (byTime != 0) return byTime;
    final byTitle = a.title.compareTo(b.title);
    if (byTitle != 0) return byTitle;
    final bySource = a.sourceKey.compareTo(b.sourceKey);
    return bySource != 0 ? bySource : a.comicId.compareTo(b.comicId);
  });
  return result;
}

class FavoritesPage extends StatefulWidget {
  const FavoritesPage({
    super.key,
    this.favoritesHelper,
    this.sourcesProvider = _defaultSourcesProvider,
  });

  final FavoritesHelper? favoritesHelper;
  final List<ComicSource> Function() sourcesProvider;

  @override
  State<FavoritesPage> createState() => _FavoritesPageState();
}

class _FavoritesPageState extends State<FavoritesPage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;
  late final FavoritesHelper _helper =
      widget.favoritesHelper ?? FavoritesHelper();
  String? _filterSource;
  String? _filterFolder;
  _FavoriteScope _scope = _FavoriteScope.all;
  bool _manageMode = false;
  List<String> _folders = const <String>[defaultFavoriteFolder];
  List<FavoriteLibraryItem> _items = const [];
  Set<String> _failedSources = const {};
  final Set<(String, String)> _busyFavorites = <(String, String)>{};
  bool _loading = true;
  bool _syncingRemote = false;
  int _loadGeneration = 0;
  late int _lastSeenRevision;

  @override
  void initState() {
    super.initState();
    _lastSeenRevision = FavoriteNotifier.instance.revision;
    FavoriteNotifier.instance.addListener(_onFavoriteChanged);
    SourceSessionNotifier.instance.addListener(_onSourceSessionChanged);
    _loadFavorites();
  }

  @override
  void dispose() {
    FavoriteNotifier.instance.removeListener(_onFavoriteChanged);
    SourceSessionNotifier.instance.removeListener(_onSourceSessionChanged);
    super.dispose();
  }

  void _onSourceSessionChanged() {
    final sourceKey = SourceSessionNotifier.instance.lastChangedSourceKey;
    final isRelevant = widget.sourcesProvider().any(
      (source) => source.key == sourceKey && source.favoriteData != null,
    );
    if (!isRelevant) return;
    Log.i('Favorites refresh after source session change', sourceKey);
    unawaited(_loadFavorites());
  }

  void _onFavoriteChanged() {
    final revision = FavoriteNotifier.instance.revision;
    if (revision <= _lastSeenRevision) return;
    _lastSeenRevision = revision;
    if (_syncingRemote) return;
    _loadFavorites();
  }

  List<FavoriteLibraryItem> _localItems() {
    return _helper
        .list()
        .map(
          (record) => FavoriteLibraryItem(
            sourceKey: record.source,
            comicId: record.comic,
            title: record.title,
            coverUrl: record.cover,
            author: record.author,
            favoritedAt: record.favoritedAt,
            folder: record.folder,
            isLocal: true,
          ),
        )
        .toList();
  }

  static const int _remotePageSafetyLimit = 100;

  int? _maxPageFrom(Object? value) {
    final parsed = switch (value) {
      int number => number,
      num number => number.toInt(),
      String text => int.tryParse(text),
      _ => null,
    };
    return parsed != null && parsed > 0 ? parsed : null;
  }

  Future<List<FavoriteLibraryItem>> _loadRemoteSource(
    ComicSource source,
    Set<String> failed,
  ) async {
    final items = <FavoriteLibraryItem>[];
    final seenComicIds = <String>{};
    int? maxPage;
    var page = 1;

    while (page <= _remotePageSafetyLimit) {
      try {
        final result = await source.favoriteData!.load(page);
        if (result.error) {
          failed.add(source.key);
          break;
        }

        final comics = result.data;
        var newItems = 0;
        for (final comic in comics) {
          if (!seenComicIds.add(comic.id)) continue;
          newItems++;
          items.add(
            FavoriteLibraryItem(
              sourceKey: source.key,
              comicId: comic.id,
              title: comic.title,
              coverUrl: comic.cover,
              author: comic.subTitle,
              isRemote: true,
            ),
          );
        }

        maxPage ??= _maxPageFrom(result.subData);
        if (maxPage != null) {
          if (page >= maxPage) break;
        } else if (comics.isEmpty || newItems == 0) {
          break;
        }
        page++;
      } catch (error, stackTrace) {
        failed.add(source.key);
        Log.e(
          'Favorite source load failed',
          error: error,
          stackTrace: stackTrace,
        );
        break;
      }
    }

    if (page > _remotePageSafetyLimit) {
      Log.w(
        'Favorite pagination stopped',
        error: '${source.key} exceeded $_remotePageSafetyLimit pages',
      );
    }
    return items;
  }

  Future<void> _loadFavorites() async {
    final generation = ++_loadGeneration;
    final local = _localItems();
    final initialFolders = _helper.listFolders();
    if (mounted) {
      setState(() {
        _items = mergeFavoriteLibraryItems(local: local, remote: const []);
        _folders = initialFolders;
        _loading = true;
      });
    }

    final remote = <FavoriteLibraryItem>[];
    final failed = <String>{};
    final sources = widget.sourcesProvider();
    final batches = await Future.wait(
      sources
          .where((source) => source.isLogin && source.favoriteData != null)
          .map((source) => _loadRemoteSource(source, failed)),
    );
    for (final batch in batches) {
      remote.addAll(batch);
    }

    if (!mounted || generation != _loadGeneration) return;

    // 成功取得的远端收藏写入本地缓存，使下次离线启动仍然可见。
    _syncingRemote = true;
    try {
      final now = DateTime.now().millisecondsSinceEpoch;
      for (var index = 0; index < remote.length; index++) {
        final item = remote[index];
        final existing = _helper.get(item.sourceKey, item.comicId);
        _helper.upsert(
          FavoriteRecord(
            source: item.sourceKey,
            comic: item.comicId,
            title: item.title.isEmpty ? existing?.title ?? '' : item.title,
            cover: item.coverUrl.isEmpty
                ? existing?.cover ?? ''
                : item.coverUrl,
            author: item.author.isEmpty ? existing?.author ?? '' : item.author,
            favoritedAt: existing?.favoritedAt ?? now - index,
            folder: existing?.folder ?? defaultFavoriteFolder,
          ),
        );
        if (!FavoriteNotifier.instance.isFavorited(
          item.sourceKey,
          item.comicId,
        )) {
          FavoriteNotifier.instance.addLocal(
            item.sourceKey,
            item.comicId,
            item.title,
            item.coverUrl,
            item.author,
          );
        }
      }
    } finally {
      _syncingRemote = false;
      _lastSeenRevision = FavoriteNotifier.instance.revision;
    }

    final refreshedLocal = _localItems();
    final folders = _helper.listFolders();
    setState(() {
      _items = mergeFavoriteLibraryItems(local: refreshedLocal, remote: remote);
      _folders = folders;
      if (_filterFolder != null && !folders.contains(_filterFolder)) {
        _filterFolder = null;
      }
      _failedSources = failed;
      _loading = false;
    });
    Log.i('Favorites loaded', '${_items.length} merged items');
  }

  List<FavoriteLibraryItem> get _visibleItems {
    return _items.where((item) {
      if (_scope == _FavoriteScope.local && !item.isLocal) return false;
      if (_scope == _FavoriteScope.remote && !item.isRemote) return false;
      if (_filterSource != null && item.sourceKey != _filterSource) {
        return false;
      }
      if (_filterFolder != null && item.folder != _filterFolder) {
        return false;
      }
      return true;
    }).toList();
  }

  Future<void> _createFolderDialog() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('新建收藏分组'),
        content: TextField(
          key: const Key('favorites-create-folder-input'),
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '输入分组名称'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('创建'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty || !mounted) return;
    _helper.createFolder(name);
    setState(() {
      _folders = _helper.listFolders();
      _filterFolder = name;
    });
  }

  Future<void> _showMoveFolderSheet(FavoriteLibraryItem item) async {
    final folders = _helper.listFolders();
    final selected = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Text(
                '移动「${item.title}」到分组',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.section(context).copyWith(fontSize: 15),
              ),
            ),
            for (final folder in folders)
              ListTile(
                leading: Icon(
                  folder == item.folder
                      ? Icons.folder_rounded
                      : Icons.folder_outlined,
                ),
                title: Text(folder),
                trailing: folder == item.folder
                    ? const Icon(Icons.check_rounded)
                    : null,
                onTap: () => Navigator.pop(context, folder),
              ),
          ],
        ),
      ),
    );
    if (selected == null || !mounted) return;
    if (_helper.get(item.sourceKey, item.comicId) == null) {
      _helper.upsert(
        FavoriteRecord(
          source: item.sourceKey,
          comic: item.comicId,
          title: item.title,
          cover: item.coverUrl,
          author: item.author,
          favoritedAt: item.favoritedAt > 0
              ? item.favoritedAt
              : DateTime.now().millisecondsSinceEpoch,
          folder: selected,
        ),
      );
    } else {
      _helper.moveToFolder(item.sourceKey, item.comicId, selected);
    }
    final refreshed = _localItems();
    setState(() {
      _folders = _helper.listFolders();
      _items = _items
          .map((existing) {
            if (existing.sourceKey == item.sourceKey &&
                existing.comicId == item.comicId) {
              final localMatch = refreshed
                  .where(
                    (l) =>
                        l.sourceKey == item.sourceKey &&
                        l.comicId == item.comicId,
                  )
                  .firstOrNull;
              return localMatch != null
                  ? existing.merge(localMatch)
                  : FavoriteLibraryItem(
                      sourceKey: existing.sourceKey,
                      comicId: existing.comicId,
                      title: existing.title,
                      coverUrl: existing.coverUrl,
                      author: existing.author,
                      favoritedAt: existing.favoritedAt,
                      folder: selected,
                      isLocal: true,
                      isRemote: existing.isRemote,
                    );
            }
            return existing;
          })
          .toList();
    });
  }

  List<String> get _sourceKeys {
    final keys = <String>{
      ...widget.sourcesProvider().map((source) => source.key),
      ..._items.map((item) => item.sourceKey),
    }.toList();
    keys.sort();
    return keys;
  }

  String _sourceName(String key) =>
      widget
          .sourcesProvider()
          .where((source) => source.key == key)
          .firstOrNull
          ?.name ??
      key;

  Future<void> _openDetail(FavoriteLibraryItem item) async {
    final source =
        ComicSource.find(item.sourceKey) ??
        widget
            .sourcesProvider()
            .where((source) => source.key == item.sourceKey)
            .firstOrNull;
    if (source != null && source.requiresLoginForBrowsing && !source.isLogin) {
      final allowed = await ensureSourceLoggedIn(context, item.sourceKey);
      if (!allowed) return;
    }
    if (!mounted) return;
    context.push(
      detailComicRoute(sourceKey: item.sourceKey, comicId: item.comicId),
    );
  }

  Future<void> _removeFavorite(FavoriteLibraryItem item) async {
    final key = (item.sourceKey, item.comicId);
    if (_busyFavorites.contains(key)) return;

    final source = widget
        .sourcesProvider()
        .where((candidate) => candidate.key == item.sourceKey)
        .firstOrNull;
    if (item.isRemote && source != null && !source.isLogin) {
      await ensureSourceLoggedIn(
        context,
        item.sourceKey,
        requireAuthentication: true,
      );
      return;
    }

    if (!mounted) return;
    setState(() => _busyFavorites.add(key));
    final shouldRemoveRemotely =
        source?.isLogin == true &&
        source?.favoriteData?.addOrDelFavorite != null;
    try {
      if (shouldRemoveRemotely) {
        await _helper.toggleFavorite(
          sourceKey: item.sourceKey,
          comicId: item.comicId,
          title: item.title,
          coverUrl: item.coverUrl,
          author: item.author,
        );
      } else {
        _helper.delete(item.sourceKey, item.comicId);
        FavoriteNotifier.instance.removeLocal(item.sourceKey, item.comicId);
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('取消收藏失败：$error')));
    } finally {
      if (mounted) {
        setState(() => _busyFavorites.remove(key));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final visibleItems = _visibleItems;
    final loggedOutSources = widget
        .sourcesProvider()
        .where((source) => source.favoriteData != null && !source.isLogin)
        .toList();
    final loginSource =
        loggedOutSources.firstWhereOrNull(
          (source) => source.key == _filterSource,
        ) ??
        loggedOutSources.firstOrNull;

    return Scaffold(
      backgroundColor: context.pageBackground,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _TopBar(
              count: visibleItems.length,
              loading: _loading,
              manageMode: _manageMode,
              onToggleManage: () {
                HapticFeedback.selectionClick();
                setState(() => _manageMode = !_manageMode);
              },
              onRefresh: _loadFavorites,
            ),
            Expanded(
              child: EasyRefresh(
                header: const CupertinoHeader(),
                onRefresh: _loadFavorites,
                child: CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverToBoxAdapter(
                      child: _ScopeSegmentBar(
                        current: _scope,
                        onChanged: (scope) {
                          if (scope != _scope) HapticFeedback.selectionClick();
                          setState(() => _scope = scope);
                        },
                      ),
                    ),
                    if (_sourceKeys.isNotEmpty)
                      SliverToBoxAdapter(
                        child: _SourceFilterBar(
                          sourceKeys: _sourceKeys,
                          sourceName: _sourceName,
                          current: _filterSource,
                          onChanged: (source) {
                            if (source != _filterSource) {
                              HapticFeedback.selectionClick();
                            }
                            setState(() => _filterSource = source);
                          },
                        ),
                      ),
                    SliverToBoxAdapter(
                      child: _FolderFilterBar(
                        folders: _folders,
                        current: _filterFolder,
                        onChanged: (folder) {
                          if (folder != _filterFolder) {
                            HapticFeedback.selectionClick();
                          }
                          setState(() => _filterFolder = folder);
                        },
                        onCreateFolder: _createFolderDialog,
                      ),
                    ),
                    if (loggedOutSources.isNotEmpty)
                      SliverToBoxAdapter(
                        child: _LoginHint(
                          sourceNames: loggedOutSources
                              .map((source) => source.name)
                              .join('、'),
                          onLogin: loginSource == null
                              ? null
                              : () => context.push(
                                  '/login?source=${loginSource.key}',
                                ),
                        ),
                      ),
                    if (_failedSources.isNotEmpty)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(
                            AppSpacing.md,
                            AppSpacing.xs,
                            AppSpacing.md,
                            0,
                          ),
                          child: Text(
                            '${_failedSources.map(_sourceName).join('、')} 同步失败，已显示本地收藏',
                            style: TextStyle(
                              color: context.tertiaryTextColor,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ),
                    if (_loading && visibleItems.isEmpty)
                      const SliverToBoxAdapter(
                        child: LoadingListSkeleton(shrinkWrap: true),
                      )
                    else if (visibleItems.isEmpty)
                      const SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(
                          child: EmptyState(
                            icon: Icons.favorite_border_rounded,
                            title: '还没有收藏',
                            subtitle: '在详情页点收藏，作品会出现在这里',
                          ),
                        ),
                      )
                    else
                      _FavoritesHairlineSliverList(
                        items: visibleItems,
                        manageMode: _manageMode,
                        sourceName: _sourceName,
                        onOpen: _openDetail,
                        onRemove: _removeFavorite,
                        onMoveFolder: _showMoveFolderSheet,
                        busyItems: _busyFavorites,
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum _FavoriteScope { all, local, remote }

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.count,
    required this.loading,
    required this.manageMode,
    required this.onToggleManage,
    required this.onRefresh,
  });

  final int count;
  final bool loading;
  final bool manageMode;
  final VoidCallback onToggleManage;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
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
          Text('我的收藏', style: AppTypography.largeTitle(context)),
          const SizedBox(width: AppSpacing.xs),
          Text(
            '$count 部',
            style: AppTypography.meta(context).copyWith(
              color: context.secondaryTextColor,
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
          const Spacer(),
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Center(
              child: InkWell(
                key: const Key('favorites-manage-toggle'),
                onTap: onToggleManage,
                borderRadius: AppRadius.pill(28),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: manageMode
                        ? scheme.primaryContainer
                        : context.elevatedSurfaceColor,
                    borderRadius: AppRadius.pill(28),
                    border: Border.all(
                      color: manageMode
                          ? scheme.primary.withValues(alpha: 0.3)
                          : context.hairlineBorderColor,
                    ),
                  ),
                  child: Text(
                    manageMode ? '完成' : '管理',
                    style: AppTypography.meta(context).copyWith(
                      color: manageMode
                          ? scheme.primary
                          : context.primaryTextColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          Material(
            color: context.surfaceColor,
            shape: CircleBorder(
              side: BorderSide(color: context.hairlineBorderColor),
            ),
            child: IconButton(
              tooltip: '刷新收藏',
              onPressed: loading ? null : onRefresh,
              visualDensity: VisualDensity.compact,
              icon: Icon(
                Icons.refresh_rounded,
                color: context.primaryTextColor,
                size: 19,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ScopeSegmentBar extends StatelessWidget {
  const _ScopeSegmentBar({required this.current, required this.onChanged});

  final _FavoriteScope current;
  final ValueChanged<_FavoriteScope> onChanged;

  @override
  Widget build(BuildContext context) {
    const tabs = <({String label, _FavoriteScope scope})>[
      (label: '全部收藏', scope: _FavoriteScope.all),
      (label: '本地缓存', scope: _FavoriteScope.local),
      (label: '云端同步', scope: _FavoriteScope.remote),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.xs,
        AppSpacing.md,
        AppSpacing.xs,
      ),
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: context.elevatedSurfaceColor,
          borderRadius: AppRadius.brLg,
          border: Border.all(color: context.hairlineBorderColor, width: 0.6),
        ),
        child: Row(
          children: [
            for (final tab in tabs)
              Expanded(
                child: GestureDetector(
                  onTap: () => onChanged(tab.scope),
                  child: AnimatedContainer(
                    duration: AppMotion.quick,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    decoration: BoxDecoration(
                      color: current == tab.scope
                          ? context.surfaceColor
                          : Colors.transparent,
                      borderRadius: AppRadius.brMd,
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      tab.label,
                      style: AppTypography.meta(context).copyWith(
                        fontWeight: FontWeight.w600,
                        color: current == tab.scope
                            ? context.primaryTextColor
                            : context.secondaryTextColor,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SourceFilterBar extends StatelessWidget {
  const _SourceFilterBar({
    required this.sourceKeys,
    required this.sourceName,
    required this.current,
    required this.onChanged,
  });

  final List<String> sourceKeys;
  final String Function(String) sourceName;
  final String? current;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    final pillRadius = AppRadius.pill(34);
    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: 4,
        ),
        itemCount: sourceKeys.length + 1,
        separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.xs),
        itemBuilder: (context, index) {
          final key = index == 0 ? null : sourceKeys[index - 1];
          final selected = current == key;
          final label = key == null ? '全部' : sourceName(key);
          return Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () => onChanged(key),
              borderRadius: pillRadius,
              child: AnimatedContainer(
                duration: AppMotion.quick,
                curve: AppMotion.easeOut,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 6,
                ),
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
                alignment: Alignment.center,
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected
                        ? context.colorScheme.onPrimary
                        : context.secondaryTextColor,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _FolderFilterBar extends StatelessWidget {
  const _FolderFilterBar({
    required this.folders,
    required this.current,
    required this.onChanged,
    required this.onCreateFolder,
  });

  final List<String> folders;
  final String? current;
  final ValueChanged<String?> onChanged;
  final VoidCallback onCreateFolder;

  @override
  Widget build(BuildContext context) {
    final pillRadius = AppRadius.pill(30);
    return SizedBox(
      height: 38,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: 3,
        ),
        children: [
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.xs),
            child: ChoiceChip(
              key: const ValueKey<String>('folder-chip-all'),
              label: const Text('全部分组'),
              selected: current == null,
              visualDensity: VisualDensity.compact,
              shape: RoundedRectangleBorder(borderRadius: pillRadius),
              onSelected: (_) => onChanged(null),
            ),
          ),
          for (final folder in folders)
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.xs),
              child: ChoiceChip(
                key: ValueKey<String>('folder-chip-$folder'),
                label: Text(folder),
                selected: current == folder,
                visualDensity: VisualDensity.compact,
                shape: RoundedRectangleBorder(borderRadius: pillRadius),
                onSelected: (_) => onChanged(folder),
              ),
            ),
          ActionChip(
            key: const Key('favorites-add-folder-button'),
            avatar: const Icon(Icons.create_new_folder_outlined, size: 16),
            label: const Text('新建分组'),
            visualDensity: VisualDensity.compact,
            shape: RoundedRectangleBorder(borderRadius: pillRadius),
            onPressed: onCreateFolder,
          ),
        ],
      ),
    );
  }
}

class _LoginHint extends StatelessWidget {
  const _LoginHint({required this.sourceNames, required this.onLogin});

  final String sourceNames;
  final VoidCallback? onLogin;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.xs,
        AppSpacing.md,
        AppSpacing.xs,
      ),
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
            Icons.cloud_off_rounded,
            size: 18,
            color: context.secondaryTextColor,
          ),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            child: Text(
              '$sourceNames 登录后可同步云端收藏；本地收藏仍可直接查看',
              style: TextStyle(
                fontSize: 12,
                color: context.secondaryTextColor,
              ),
            ),
          ),
          TextButton(onPressed: onLogin, child: const Text('去登录')),
        ],
      ),
    );
  }
}

class _FavoritesHairlineSliverList extends StatelessWidget {
  const _FavoritesHairlineSliverList({
    required this.items,
    required this.manageMode,
    required this.sourceName,
    required this.onOpen,
    required this.onRemove,
    required this.onMoveFolder,
    required this.busyItems,
  });

  final List<FavoriteLibraryItem> items;
  final bool manageMode;
  final String Function(String) sourceName;
  final ValueChanged<FavoriteLibraryItem> onOpen;
  final ValueChanged<FavoriteLibraryItem> onRemove;
  final ValueChanged<FavoriteLibraryItem> onMoveFolder;
  final Set<(String, String)> busyItems;

  ReadRecord? _readProgressFor(FavoriteLibraryItem item) {
    try {
      return ReadRecordHelper().get(item.sourceKey, item.comicId);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.xs,
        AppSpacing.md,
        floatingTabBarBottomInset(context),
      ),
      sliver: SliverList.builder(
        itemCount: items.length,
        itemBuilder: (context, index) {
          final item = items[index];
          final busy = busyItems.contains((item.sourceKey, item.comicId));
          final source = ComicSource.find(item.sourceKey);
          final headers = source?.getThumbnailLoadingConfig?.call(item.coverUrl);
          final status = item.isLocal && item.isRemote
              ? '本地 + 云端'
              : item.isRemote
              ? '云端收藏'
              : '本地收藏 · 离线可见';
          final progressRecord = _readProgressFor(item);
          final totalPages = (progressRecord?.pageCount ?? 0) > 0
              ? progressRecord!.pageCount
              : 1;
          final progressRatio = progressRecord == null
              ? null
              : ((progressRecord.pageNo + 1) / totalPages).clamp(0.06, 1.0);

          final rowContent = InkWell(
            onTap: busy ? null : () => onOpen(item),
            onLongPress: busy ? null : () => onMoveFolder(item),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 12),
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: context.hairlineBorderColor,
                    width: 0.6,
                  ),
                ),
              ),
              child: Row(
                children: [
                  ComicCover(
                    url: item.coverUrl,
                    width: 64,
                    radius: AppRadius.md,
                    headers: headers,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: context.elevatedSurfaceColor,
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                sourceName(item.sourceKey),
                                style: AppTypography.meta(context).copyWith(
                                  fontSize: 10.5,
                                  color: context.secondaryTextColor,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                item.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTypography.cardTitle(context),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          [
                            if (item.author.isNotEmpty) item.author,
                            status,
                            if (item.folder != defaultFavoriteFolder)
                              item.folder,
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.meta(context).copyWith(
                            color: context.secondaryTextColor,
                          ),
                        ),
                        if (progressRecord != null && progressRatio != null) ...[
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Expanded(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(4),
                                  child: LinearProgressIndicator(
                                    value: progressRatio,
                                    minHeight: 5,
                                    backgroundColor:
                                        context.elevatedSurfaceColor,
                                    color: scheme.primary,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '${progressRecord.pageNo + 1}/$totalPages 页',
                                style: AppTypography.meta(context).copyWith(
                                  fontSize: 11,
                                  color: context.tertiaryTextColor,
                                  fontFeatures: const <FontFeature>[
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  if (!manageMode)
                    IconButton(
                      tooltip: '更多操作',
                      visualDensity: VisualDensity.compact,
                      onPressed: busy ? null : () => onMoveFolder(item),
                      icon: Icon(
                        Icons.more_horiz_rounded,
                        color: context.tertiaryTextColor,
                        size: 20,
                      ),
                    ),
                  IconButton(
                    tooltip: busy ? '取消收藏中' : '取消收藏',
                    visualDensity: VisualDensity.compact,
                    color: manageMode ? scheme.error : scheme.primary,
                    onPressed: busy ? null : () => onRemove(item),
                    icon: busy
                        ? SizedBox.square(
                            key: ValueKey<String>(
                              'favorite-busy:${item.sourceKey}:${item.comicId}',
                            ),
                            dimension: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: scheme.primary,
                            ),
                          )
                        : Icon(
                            manageMode
                                ? Icons.delete_outline_rounded
                                : Icons.favorite_rounded,
                            size: 20,
                          ),
                  ),
                ],
              ),
            ),
          );

          return Dismissible(
            key: ValueKey<String>(
              'fav-row-${item.sourceKey}-${item.comicId}',
            ),
            direction: busy
                ? DismissDirection.none
                : DismissDirection.endToStart,
            confirmDismiss: (_) async {
              onRemove(item);
              return false;
            },
            background: Container(
              alignment: Alignment.centerRight,
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
              margin: const EdgeInsets.symmetric(vertical: 4),
              decoration: BoxDecoration(
                color: scheme.primary,
                borderRadius: AppRadius.brMd,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.delete_outline_rounded,
                    color: scheme.onPrimary,
                    size: 18,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '移除',
                    style: AppTypography.meta(context).copyWith(
                      color: scheme.onPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            child: rowContent,
          );
        },
      ),
    );
  }
}
