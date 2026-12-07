import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:joycomic/comic_source/comic_source.dart';
import 'package:joycomic/database/joy_database.dart';
import 'package:joycomic/foundation/reader_config.dart';
import 'package:joycomic/theme/app_theme.dart';
import 'package:joycomic/theme/app_theme_context.dart';
import 'package:joycomic/theme/widgets/glass_surface.dart';
import 'package:joycomic/views/main_scaffold.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('joycomic-tabbar-test-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (_) async => tempDir.path);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    ReaderConf.instance.inject(await SharedPreferences.getInstance());
    await JoyDatabase.instance.initialize();
  });

  tearDownAll(() async {
    ComicSource.sources.clear();
    await JoyDatabase.instance.close();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  setUp(() {
    ComicSource.sources.clear();
  });

  testWidgets('non-iOS renders split floating glass tab bar and switches tabs', (
    tester,
  ) async {
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(path: '/', builder: (_, __) => const MainScaffold()),
        GoRoute(
          path: '/search',
          builder: (_, __) => const Scaffold(body: Text('Search Route Target')),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      MaterialApp.router(theme: AppTheme.light(), routerConfig: router),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byKey(const Key('main-floating-tab-pill')), findsOneWidget);
    expect(find.byKey(const Key('main-split-search-button')), findsOneWidget);
    expect(find.text('Joy Comic'), findsOneWidget);

    await tester.tap(find.text('分类').last);
    await tester.pumpAndSettle();
    expect(find.text('暂无可用分类源'), findsOneWidget);

    await tester.tap(find.text('我的').last);
    await tester.pumpAndSettle();
    expect(find.text('选择漫画源登录'), findsOneWidget);

    await tester.tap(find.text('首页').last);
    await tester.pumpAndSettle();
    expect(find.text('Joy Comic'), findsOneWidget);
  });

  testWidgets('split search button navigates to /search', (tester) async {
    final router = GoRouter(
      initialLocation: '/',
      routes: [
        GoRoute(path: '/', builder: (_, __) => const MainScaffold()),
        GoRoute(
          path: '/search',
          builder: (_, __) => const Scaffold(body: Text('Search Route Target')),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      MaterialApp.router(theme: AppTheme.dark(), routerConfig: router),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('main-split-search-button')),
        matching: find.byIcon(Icons.search),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Search Route Target'), findsOneWidget);
  });

  testWidgets('GlassSurface renders cleanly in light and dark themes', (
    tester,
  ) async {
    for (final theme in [AppTheme.light(), AppTheme.dark()]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Builder(
              builder: (context) => GlassSurface(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text(
                    'Glass',
                    style: TextStyle(color: context.primaryTextColor),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Glass'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  test('CI pipelines enforce iOS 15.0 deployment target for native tab bar', () {
    final codemagic = File('codemagic.yaml').readAsStringSync();
    final azure = File('azure-pipelines.yml').readAsStringSync();

    for (final config in [codemagic, azure]) {
      expect(config, contains('IPHONEOS_DEPLOYMENT_TARGET = 15.0;'));
      expect(config, contains("platform :ios, '15.0'"));
      expect(config, contains('FLTEnableImpeller'));
    }
  });
}
