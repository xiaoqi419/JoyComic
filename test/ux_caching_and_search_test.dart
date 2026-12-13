import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:joycomic/comic_source/comic_source.dart';
import 'package:joycomic/foundation/disk_image_cache.dart';
import 'package:joycomic/foundation/page_snapshot_cache.dart';
import 'package:joycomic/network/base_comic.dart';
import 'package:joycomic/network/res.dart';
import 'package:joycomic/theme/app_theme.dart';
import 'package:joycomic/views/category/category_page.dart';
import 'package:joycomic/views/common/source_content_models.dart';
import 'package:joycomic/views/common/widgets/comic_card.dart';
import 'package:joycomic/views/common/widgets/comic_grid.dart';
import 'package:joycomic/views/detail/widgets/recommendation_carousel.dart';
import 'package:joycomic/views/search/search_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestComic extends BaseComic {
  const _TestComic(this.id, this.title, this.cover);

  @override
  final String id;

  @override
  final String title;

  @override
  final String cover;

  @override
  String get subTitle => 'author';

  @override
  List<String> get tags => const <String>['tag1'];

  @override
  String get description => 'desc';
}

void main() {
  setUp(() async {
    ComicSource.sources.clear();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    PageSnapshotCache.instance.injectPrefsForTesting(
      await SharedPreferences.getInstance(),
    );
  });

  tearDown(() {
    ComicSource.sources.clear();
    PageSnapshotCache.instance.injectPrefsForTesting(null);
  });

  test('DiskImageCache writes and reads bytes deterministically', () async {
    final tempDir = await Directory.systemTemp.createTemp('joycomic_imgcache_');
    addTearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    final cache = DiskImageCache.forTesting(tempDir);
    expect(await cache.read('missing-key'), isNull);

    final bytes = Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4]);
    await cache.write('jm-cover-1494761', bytes);
    final loaded = await cache.read('jm-cover-1494761');
    expect(loaded, equals(bytes));
  });

  test('PageSnapshotCache persists home sections and category covers', () async {
    await PageSnapshotCache.instance.saveCategoryCover(
      'jm',
      'doujin',
      'https://cdn.example.com/cat_cover.jpg',
    );
    final covers = await PageSnapshotCache.instance.getAllCategoryCovers('jm');
    expect(covers['doujin'], 'https://cdn.example.com/cat_cover.jpg');

    await PageSnapshotCache.instance.saveHomeSections('jm', [
      SourceContentSection(
        key: 'hot',
        title: '热门',
        comics: const [_TestComic('100', 'Sample', 'https://cdn.example.com/100.jpg')],
        moreQuery: const SourceContentQuery(categoryKey: 'hot'),
      ),
    ]);
    final loadedHome = await PageSnapshotCache.instance.loadHomeSections('jm');
    expect(loadedHome, isNotNull);
    expect(loadedHome!.sections.single.title, '热门');
    expect(loadedHome.sections.single.comics.single.id, '100');
  });

  testWidgets('SearchPage renders pre-search source strip defaulting to jm and searches chosen source', (
    tester,
  ) async {
    final searchedSources = <String>[];
    ComicSource.sources.addAll([
      ComicSource.named(
        key: 'picacg',
        name: '哔咔',
        filePath: 'test',
        searchPageData: SearchPageData.named(
          loadPage: (kw, page, opts) async {
            searchedSources.add('picacg');
            return const Res(<BaseComic>[
              _TestComic('p1', 'Pica Hit', ''),
            ]);
          },
        ),
      ),
      ComicSource.named(
        key: 'jm',
        name: '禁漫',
        filePath: 'test',
        searchPageData: SearchPageData.named(
          loadPage: (kw, page, opts) async {
            searchedSources.add('jm');
            return const Res(<BaseComic>[
              _TestComic('j1', 'JM Hit', ''),
            ]);
          },
        ),
      ),
      ComicSource.named(
        key: 'eh',
        name: 'E-Hentai',
        filePath: 'test',
        searchPageData: SearchPageData.named(
          loadPage: (kw, page, opts) async {
            searchedSources.add('eh');
            return const Res(<BaseComic>[
              _TestComic('e1', 'EH Hit', ''),
            ]);
          },
        ),
      ),
    ]);

    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.light(), home: const SearchPage()),
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('search-source-jm')), findsOneWidget);
    expect(find.byKey(const ValueKey('search-source-picacg')), findsOneWidget);
    expect(find.byKey(const ValueKey('search-source-eh')), findsOneWidget);
    expect(find.byKey(const ValueKey('search-source-all')), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'alice');
    await tester.tap(find.text('搜索'));
    await tester.pumpAndSettle();
    expect(searchedSources, <String>['jm']);

    await tester.tap(find.byKey(const ValueKey('search-source-eh')));
    await tester.pumpAndSettle();
    expect(searchedSources, <String>['jm', 'eh']);
  });

  testWidgets('CategoryPage resolves and persists category covers lazily', (
    tester,
  ) async {
    ComicSource.sources.add(
      ComicSource.named(
        key: 'jm',
        name: '禁漫',
        filePath: 'test',
        loadSourceCategories: () async => Res([
          SourceCategory(key: 'doujin', title: '同人志'),
        ]),
        loadSourceContent: (query) async => Res(
          SourceContentPage(
            query: query,
            comics: const [_TestComic('42', 'Comic 42', 'https://cdn.example.com/c42.jpg')],
          ),
        ),
      ),
    );

    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.light(), home: const CategoryPage()),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));

    final covers = await PageSnapshotCache.instance.getAllCategoryCovers('jm');
    expect(covers['doujin'], 'https://cdn.example.com/c42.jpg');
  });

  testWidgets('SearchPage surfaces login prompts on auth errors and keeps grid mounted cleanly', (
    tester,
  ) async {
    final loadedPages = <int>[];
    final page2Gate = Completer<Res<List<BaseComic>>>();
    ComicSource.sources.addAll([
      ComicSource.named(
        key: 'picacg',
        name: '哔咔',
        filePath: 'test',
        requiresLoginForBrowsing: true,
        searchPageData: SearchPageData.named(
          loadPage: (kw, page, opts) async =>
              const Res<List<BaseComic>>.error('未登录'),
        ),
      ),
      ComicSource.named(
        key: 'jm',
        name: '禁漫',
        filePath: 'test',
        getThumbnailLoadingConfig: (key) => <String, dynamic>{
          'url': key,
          'headers': const <String, String>{'Referer': 'https://jm.example/'},
        },
        searchPageData: SearchPageData.named(
          loadPage: (kw, page, opts) async {
            loadedPages.add(page);
            if (page == 2) return page2Gate.future;
            return Res<List<BaseComic>>(
              List<BaseComic>.generate(
                20,
                (i) => _TestComic(
                  'j-${page}_$i',
                  'JM Result ${page}_$i',
                  'https://cdn.example.com/$i.jpg',
                ),
              ),
              subData: 2,
            );
          },
        ),
      ),
    ]);

    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.light(), home: const SearchPage()),
    );
    await tester.pump();

    await tester.tap(find.byKey(const ValueKey('search-source-picacg')));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'alice');
    await tester.tap(find.text('搜索'));
    await tester.pumpAndSettle();
    expect(find.text('需要登录后搜索'), findsOneWidget);
    expect(find.text('去登录'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('search-source-jm')));
    await tester.pumpAndSettle();
    expect(loadedPages, <int>[1]);
    expect(find.text('JM Result 1_0'), findsOneWidget);

    final grid = tester.widget<ComicGrid>(find.byType(ComicGrid));
    expect(grid.coverHeadersBuilder, isNotNull);
    expect(
      grid.coverHeadersBuilder!(grid.items.first)?['headers'],
      const <String, String>{'Referer': 'https://jm.example/'},
    );

    grid.onLoadMore!();
    await tester.pump();
    expect(find.text('JM Result 1_0'), findsOneWidget);
    expect(tester.widget<ComicGrid>(find.byType(ComicGrid)).loading, isTrue);

    page2Gate.complete(
      const Res<List<BaseComic>>(
        <BaseComic>[_TestComic('j-2_0', 'JM Result 2_0', '')],
        subData: 2,
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));
    expect(loadedPages, <int>[1, 2]);
    expect(tester.widget<ComicGrid>(find.byType(ComicGrid)).hasMore, isFalse);
  });

  testWidgets('SearchPage returns to history on manual clear, skips logged-out hotTags, and handles loadMore retries/duplicates', (
    tester,
  ) async {
    var failPage2Once = true;
    var throwHotTagsCalled = false;
    var loggedOutHotTagsCalled = false;
    final loadedPages = <int>[];

    ComicSource.sources.addAll([
      ComicSource.named(
        key: 'picacg',
        name: '哔咔',
        filePath: 'test',
        requiresLoginForBrowsing: true,
        searchPageData: SearchPageData.named(
          loadPage: (kw, page, opts) async =>
              const Res<List<BaseComic>>.error('未登录'),
          loadHotTags: () async {
            loggedOutHotTagsCalled = true;
            return const Res<List<String>>(<String>['SHOULD_SKIP']);
          },
        ),
      ),
      ComicSource.named(
        key: 'eh',
        name: 'E-Hentai',
        filePath: 'test',
        searchPageData: SearchPageData.named(
          loadPage: (kw, page, opts) async => const Res<List<BaseComic>>(<BaseComic>[]),
          loadHotTags: () async {
            throwHotTagsCalled = true;
            throw StateError('hot tags boom');
          },
        ),
      ),
      ComicSource.named(
        key: 'jm',
        name: '禁漫',
        filePath: 'test',
        searchPageData: SearchPageData.named(
          loadHotTags: () async => const Res<List<String>>(<String>['热门标签A']),
          loadPage: (kw, page, opts) async {
            loadedPages.add(page);
            if (page == 2 && failPage2Once) {
              failPage2Once = false;
              return const Res<List<BaseComic>>.error('临时超时');
            }
            if (page == 2) {
              // Return only duplicates of page 1 to verify duplicate-exhaustion stops pagination.
              return const Res<List<BaseComic>>(
                <BaseComic>[_TestComic('j1', 'JM Page1', '')],
                subData: 5,
              );
            }
            return const Res<List<BaseComic>>(
              <BaseComic>[_TestComic('j1', 'JM Page1', '')],
              subData: 5,
            );
          },
        ),
      ),
    ]);

    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.light(), home: const SearchPage()),
    );
    await tester.pumpAndSettle();

    expect(loggedOutHotTagsCalled, isFalse);
    expect(throwHotTagsCalled, isTrue);
    expect(find.text('热门标签A'), findsOneWidget);
    expect(find.text('SHOULD_SKIP'), findsNothing);

    await tester.enterText(find.byType(TextField), 'alice');
    await tester.tap(find.text('搜索'));
    await tester.pumpAndSettle();
    expect(find.text('JM Page1'), findsOneWidget);

    // Trigger page 2 failure: should keep page intact, show retryable hasMore=true, and not advance page.
    final grid1 = tester.widget<ComicGrid>(find.byType(ComicGrid));
    await grid1.onLoadMore!();
    await tester.pumpAndSettle();
    expect(find.textContaining('加载更多失败'), findsOneWidget);
    expect(tester.widget<ComicGrid>(find.byType(ComicGrid)).hasMore, isTrue);

    // Retry page 2: succeeds with only duplicates -> hasMore flips to false while ComicGrid stays mounted.
    final grid2 = tester.widget<ComicGrid>(find.byType(ComicGrid));
    await grid2.onLoadMore!();
    await tester.pumpAndSettle();
    expect(loadedPages, <int>[1, 2, 2]);
    final grid3 = tester.widget<ComicGrid>(find.byType(ComicGrid));
    expect(grid3.hasMore, isFalse);
    expect(grid3.onLoadMore, isNotNull);

    // Manually clearing the text box returns cleanly to search history home.
    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    expect(find.text('搜索历史'), findsOneWidget);
    expect(find.text('JM Page1'), findsNothing);
  });

  group('multi-source pagination', () {
    final calls = <String>[];
    ComicGrid grid(WidgetTester tester) =>
        tester.widget<ComicGrid>(find.byType(ComicGrid));

    Future<void> search(
      WidgetTester tester, {
      Completer<Res<List<BaseComic>>>? slowFirst,
      bool failPageTwo = false,
    }) async {
      calls.clear();
      for (final key in ['fast', 'slow']) {
        ComicSource.sources.add(
          ComicSource.named(
            key: key,
            name: key,
            filePath: 'test',
            searchPageData: SearchPageData.named(
              loadPage: (query, page, options) async {
                calls.add('$key$page');
                if (key == 'slow' && page == 1 && slowFirst != null) {
                  return slowFirst.future;
                }
                if (key == 'slow' && page == 2 && failPageTwo) {
                  failPageTwo = false;
                  return const Res.error('timeout');
                }
                return Res(<BaseComic>[
                  _TestComic('$key$page', '$key$page', ''),
                ], subData: key == 'slow' && slowFirst != null ? 2 : 3);
              },
            ),
          ),
        );
      }
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: const SearchPage(sourceKey: 'all', initialQuery: 'alice'),
        ),
      );
      await tester.pump();
      await tester.pump();
    }

    testWidgets('a late first page preserves pages already visible', (
      tester,
    ) async {
      final slow = Completer<Res<List<BaseComic>>>();
      await search(tester, slowFirst: slow);
      await grid(tester).onLoadMore!();
      await tester.pump();
      expect(grid(tester).items.map((item) => item.id), contains('fast2'));
      slow.complete(
        const Res(<BaseComic>[_TestComic('slow1', 'slow1', '')], subData: 2),
      );
      await tester.pump();
      await tester.pump();
      expect(grid(tester).items.map((item) => item.id), contains('fast2'));
      await grid(tester).onLoadMore!();
      await tester.pumpAndSettle();
      expect(
        grid(tester).items.map((item) => item.id),
        unorderedEquals(['fast1', 'fast2', 'fast3', 'slow1', 'slow2']),
      );
      expect(grid(tester).hasMore, isFalse);
    });

    testWidgets('retries only the failed source at its own page', (
      tester,
    ) async {
      await search(tester, failPageTwo: true);
      for (var i = 0; i < 3; i++) {
        await grid(tester).onLoadMore!();
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(calls, [
        'fast1',
        'slow1',
        'fast2',
        'slow2',
        'fast3',
        'slow2',
        'slow3',
      ]);
      expect(grid(tester).items, hasLength(6));
      expect(grid(tester).hasMore, isFalse);
    });
  });

  testWidgets('RecommendationCarousel resolves per-item cover configs instead of reusing parent cover', (
    tester,
  ) async {
    const recItems = <RecommendItem>[
      RecommendItem(
        id: 'r1',
        title: 'Rec One',
        cover: 'https://cdn.example.com/rec1.jpg',
        author: 'A1',
      ),
      RecommendItem(
        id: 'r2',
        title: 'Rec Two',
        cover: 'https://cdn.example.com/rec2.jpg',
        author: 'A2',
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: RecommendationCarousel(
            items: recItems,
            gridLayout: true,
            coverHeaders: const <String, dynamic>{
              'url': 'https://cdn.example.com/parent.jpg',
              'cacheKey': 'parent_key',
              'headers': <String, String>{'Referer': 'https://site/'},
            },
            coverHeadersBuilder: (coverUrl) => <String, dynamic>{
              'url': coverUrl,
              'cacheKey': 'rec|$coverUrl',
              'headers': const <String, String>{'Referer': 'https://site/'},
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));

    final cards = tester.widgetList<ComicCard>(find.byType(ComicCard)).toList();
    expect(cards, hasLength(2));
    expect(cards[0].headers?['url'], 'https://cdn.example.com/rec1.jpg');
    expect(cards[0].headers?['cacheKey'], 'rec|https://cdn.example.com/rec1.jpg');
    expect(cards[1].headers?['url'], 'https://cdn.example.com/rec2.jpg');
    expect(cards[1].headers?['cacheKey'], 'rec|https://cdn.example.com/rec2.jpg');

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const Scaffold(
          body: RecommendationCarousel(
            items: recItems,
            coverHeaders: <String, dynamic>{
              'url': 'https://cdn.example.com/parent.jpg',
              'cacheKey': 'parent_key',
              'headers': <String, String>{'Referer': 'https://site/'},
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));

    final fallbackCards = tester.widgetList<ComicCard>(find.byType(ComicCard)).toList();
    expect(fallbackCards[0].headers, const <String, String>{'Referer': 'https://site/'});
    expect(fallbackCards[0].headers?['url'], isNull);
  });

  test('DiskImageCache evicts oldest cached files beyond maxBytes', () async {
    final tempDir = await Directory.systemTemp.createTemp('joycomic-cache-lru-');
    addTearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });
    final cache = DiskImageCache.forTesting(tempDir)
      ..maxBytes = 100
      ..pruneWriteInterval = 10;

    final now = DateTime.now();
    await cache.write('k1', Uint8List.fromList(List<int>.filled(50, 1)));
    final k1Files = tempDir.listSync().whereType<File>().toList();
    expect(k1Files, hasLength(1));
    k1Files.single.setLastModifiedSync(now.subtract(const Duration(seconds: 30)));
    final k1Path = k1Files.single.path;

    await cache.write('k2', Uint8List.fromList(List<int>.filled(50, 2)));
    final k2File = tempDir
        .listSync()
        .whereType<File>()
        .singleWhere((file) => file.path != k1Path);
    k2File.setLastModifiedSync(now.subtract(const Duration(seconds: 15)));

    await cache.write('k3', Uint8List.fromList(List<int>.filled(50, 3)));
    await cache.pruneIfNeeded();

    expect(await cache.read('k1'), isNull);
    expect(await cache.read('k2'), hasLength(50));
    expect(await cache.read('k3'), hasLength(50));
  });
}
