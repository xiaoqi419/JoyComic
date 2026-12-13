import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:joycomic/comic_source/comic_source.dart';
import 'package:joycomic/database/joy_database.dart';
import 'package:joycomic/foundation/app_data.dart';
import 'package:joycomic/foundation/reader_config.dart';
import 'package:joycomic/network/base_comic.dart';
import 'package:joycomic/network/jm/jm_image.dart';
import 'package:joycomic/network/res.dart';
import 'package:joycomic/theme/app_theme.dart';
import 'package:joycomic/views/category/category_page.dart';
import 'package:joycomic/views/common/source_content_models.dart';
import 'package:joycomic/views/home/home_page.dart';
import 'package:joycomic/views/main_scaffold.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestComic extends BaseComic {
  const _TestComic(this.id, this.title);

  @override
  final String id;

  @override
  final String title;

  @override
  String get subTitle => 'Tester';

  @override
  String get cover => '';

  @override
  List<String> get tags => const <String>[];

  @override
  String get description => '';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('joycomic-perf-test-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (_) async => tempDir.path);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    ReaderConf.instance.inject(await SharedPreferences.getInstance());
    await JoyDatabase.instance.initialize();
  });

  tearDownAll(() async {
    ComicSource.sources.clear();
    jmBaseUrl = jmDefaultImageBaseUrl;
    await JoyDatabase.instance.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  setUp(() {
    ComicSource.sources.clear();
    jmBaseUrl = jmDefaultImageBaseUrl;
  });

  tearDown(() {
    ComicSource.sources.clear();
    jmBaseUrl = jmDefaultImageBaseUrl;
  });

  test('resolveJmCoverUrls prioritizes fastest jmBaseUrl and deduplicates fallbacks', () {
    jmBaseUrl = 'https://cdn-msp2.comic18j-fufi.com';
    const raw = 'https://cdn-msp.18comic.vip/media/albums/12345_3x4.jpg';

    final resolved = resolveJmCoverUrls(raw);
    expect(
      resolved.primaryUrl,
      'https://cdn-msp2.comic18j-fufi.com/media/albums/12345_3x4.jpg',
    );
    expect(resolved.fallbackUrls, isNot(contains(resolved.primaryUrl)));
    expect(resolved.fallbackUrls, contains(raw));

    // Cache key stays identical even after switching active JM CDN host.
    final keyA = jmCoverCacheKey(raw);
    final keyB = jmCoverCacheKey(resolved.primaryUrl);
    expect(keyA, keyB);
    expect(keyA, 'cover|jm|/media/albums/12345_3x4.jpg');
  });

  testWidgets(
    'HomePage renders fast source immediately while slow source is still loading',
    (tester) async {
      final slowCompleter = Completer<Res<List<SourceContentSection>>>();
      final previousSource = AppData.instance.homeDefaultSource;
      await AppData.instance.setHomeDefaultSource('all');
      addTearDown(() => AppData.instance.setHomeDefaultSource(previousSource));

      ComicSource.sources.addAll(<ComicSource>[
        ComicSource.named(
          key: 'fast_src',
          name: 'FastSource',
          filePath: '',
          loadHomeSections: () async => Res(<SourceContentSection>[
            SourceContentSection(
              key: 'rec',
              title: 'Fast Picks',
              comics: const <BaseComic>[_TestComic('c1', 'Fast Comic Visible')],
            ),
          ]),
        ),
        ComicSource.named(
          key: 'slow_src',
          name: 'SlowSource',
          filePath: '',
          loadHomeSections: () => slowCompleter.future,
        ),
      ]);

      await tester.pumpWidget(
        MaterialApp(theme: AppTheme.light(), home: const HomePage()),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Fast source already paints without waiting for slowCompleter.
      expect(find.text('Fast Comic Visible'), findsOneWidget);

      slowCompleter.complete(
        Res(<SourceContentSection>[
          SourceContentSection(
            key: 'slow',
            title: 'Slow Picks',
            comics: const <BaseComic>[_TestComic('c2', 'Slow Comic Arrived')],
          ),
        ]),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();

      await tester.drag(
        find.byType(CustomScrollView).first,
        const Offset(0, -500),
      );
      await tester.pumpAndSettle();
      expect(find.text('Slow Comic Arrived'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(milliseconds: 10));
    },
  );

  testWidgets('MainScaffold lazy-mounts off-screen tabs until visited', (
    tester,
  ) async {
    final router = GoRouter(
      initialLocation: '/',
      routes: <RouteBase>[
        GoRoute(path: '/', builder: (_, __) => const MainScaffold()),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      MaterialApp.router(theme: AppTheme.light(), routerConfig: router),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byType(HomePage), findsOneWidget);
    expect(find.byType(CategoryPage), findsNothing);

    await tester.tap(find.text('分类').last);
    await tester.pumpAndSettle();

    expect(find.byType(CategoryPage), findsOneWidget);
  });
}
