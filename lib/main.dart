import 'dart:async';

import 'package:cupertino_native_better/cupertino_native_better.dart';
import 'package:flutter/foundation.dart'
    show PlatformDispatcher, TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';
import 'package:go_router/go_router.dart';
import 'package:media_kit/media_kit.dart';

import 'comic_source/built_in/registrar.dart';
import 'comic_source/comic_source.dart';
import 'comic_source/source_registry.dart';
import 'comic_source/source_speed_test.dart';
import 'database/favorites_helper.dart';
import 'database/joy_database.dart';
import 'foundation/cache_manager.dart';
import 'foundation/download_manager.dart';
import 'foundation/app_data.dart';
import 'foundation/log.dart';
import 'foundation/tag_translator.dart';
import 'network/video/video_source_models.dart';
import 'theme/app_theme.dart';
import 'views/auth/login_page.dart';
import 'views/auth/nhentai_verify_page.dart';
import 'views/common/privacy_gate.dart';
import 'views/common/source_content_page.dart';
import 'views/detail/detail_chapters_page.dart';
import 'views/detail/detail_comments_page.dart';
import 'views/detail/detail_page.dart';
import 'views/download/download_page.dart';
import 'views/favorites/favorites_page.dart';
import 'views/favorites/image_favorites_page.dart';
import 'views/history/history_page.dart';
import 'views/image_search/image_search_page.dart';
import 'views/main_scaffold.dart';
import 'views/ranking/ranking_page.dart';
import 'views/reader/reader.dart' show readerRouteNetworkLoader;
import 'views/reader_v2/reader_v2.dart';
import 'views/reader/state/comic_state.dart';
import 'views/search/search_page.dart';
import 'views/settings/accounts_page.dart';
import 'views/settings/reader_settings_page.dart';
import 'views/settings/settings_page.dart';
import 'views/settings/about_page.dart';
import 'views/settings/source_manager_page.dart';
import 'views/settings/source_settings_page.dart';
import 'views/settings/webdav_settings_page.dart';
import 'views/settings/log_viewer_page.dart';
import 'views/premium/jm_premium_page.dart';
import 'views/video/video_page.dart';
import 'views/video/video_player_page.dart';

Future<void> main() async {
  final widgetsBinding = WidgetsFlutterBinding.ensureInitialized();
  FlutterNativeSplash.preserve(widgetsBinding: widgetsBinding);
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
  }
  MediaKit.ensureInitialized();
  try {
    await Log.initialize();
    FlutterError.onError = (details) {
      Log.e(
        'Uncaught Flutter error',
        error: details.exception,
        stackTrace: details.stack,
      );
      FlutterError.presentError(details);
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      Log.e('Uncaught platform error', error: error, stackTrace: stack);
      return false;
    };
    // JM recombined pages decode to multi‑MB bitmaps; keep more live frames so
    // vertical continuous mode does not thrash ImageCache mid-scroll (black tiles).
    final imageCache = PaintingBinding.instance.imageCache;
    imageCache.maximumSize = 500;
    imageCache.maximumSizeBytes = 400 << 20; // 400 MiB
    await AppData.instance.init();
    await JoyDatabase.instance.initialize();
    FavoriteNotifier.instance.loadFromDb();
    registerBuiltInSources();
    await SourceRegistry.loadPersistedRules(AppData.instance.prefs);
    await ComicSource.init(AppData.instance.enabledSources);
    unawaited(
      SourceSpeedTester.instance.testAllEnabledSources(applyFastest: true),
    );
    await DownloadManager.instance.initialize();
    unawaited(TagTranslator.instance.ensureLoaded());
    final cacheLimitMb = AppData.instance.cacheLimitMb;
    if (cacheLimitMb > 0) {
      unawaited(
        CacheManager.create()
            .then((m) => m.enforceCacheLimit(maxBytes: cacheLimitMb * 1024 * 1024))
            .catchError((_) => 0),
      );
    }
  } finally {
    FlutterNativeSplash.remove();
  }
  runApp(const JoyComicApp());
}

final appRouter = GoRouter(
  initialLocation: '/',
  observers: [
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS)
      CNTabBarRouteObserver(),
  ],
  routes: [
    GoRoute(path: '/', builder: (context, state) => const MainScaffold()),
    GoRoute(
      path: '/search',
      builder: (context, state) => SearchPage(
        sourceKey: state.uri.queryParameters['source'] ?? 'jm',
        initialQuery: state.uri.queryParameters['q'],
      ),
    ),
    GoRoute(
      path: '/search/:sourceKey',
      builder: (context, state) => SearchPage(
        sourceKey: state.pathParameters['sourceKey']!,
        initialQuery: state.uri.queryParameters['q'],
      ),
    ),
    GoRoute(
      path: '/category/:sourceKey/:categoryKey',
      builder: (context, state) => SourceContentPage(
        key: ValueKey(state.uri.toString()),
        sourceKey: state.pathParameters['sourceKey']!,
        kind: 'category',
        category: state.pathParameters['categoryKey']!,
      ),
    ),
    GoRoute(
      path: '/content/:sourceKey',
      builder: (context, state) => SourceContentPage(
        key: ValueKey(state.uri.toString()),
        sourceKey: state.pathParameters['sourceKey']!,
        kind: state.uri.queryParameters['kind'] ?? 'category',
        category: state.uri.queryParameters['category'] ?? '',
        param: state.uri.queryParameters['param'],
        sort: state.uri.queryParameters['sort'],
      ),
    ),
    GoRoute(
      path: '/ranking',
      builder: (context, state) {
        final tab = state.uri.queryParameters['tab'];
        final i = const {'latest': 0, 'hot': 1, 'rating': 2}[tab] ?? 0;
        return RankingPage(initialTab: i);
      },
    ),
    GoRoute(
      path: '/image-search',
      builder: (context, state) => const ImageSearchPage(),
    ),
    GoRoute(
      path: '/video',
      builder: (context, state) => VideoPage(
        initialSource: VideoSourceType.fromKey(
          state.uri.queryParameters['source'],
        ),
      ),
    ),
    GoRoute(
      path: '/video/player/:id',
      builder: (context, state) => VideoPlayerPage(
        videoId: state.pathParameters['id']!,
        sourceKey: state.uri.queryParameters['source'] ?? 'jm',
        videoType: state.uri.queryParameters['videoType'] ?? '',
        initialTitle: state.uri.queryParameters['title'] ?? '',
        initialBacklink: state.uri.queryParameters['backlink'] ?? '',
        initialLineIndex: int.tryParse(
          state.uri.queryParameters['line'] ?? '',
        ),
        initialEpisodeIndex: int.tryParse(
          state.uri.queryParameters['ep'] ?? '',
        ),
      ),
    ),
    GoRoute(
      path: '/premium',
      builder: (context, state) => const JmPremiumPage(),
    ),
    GoRoute(
      path: '/download',
      builder: (context, state) => const DownloadPage(),
    ),
    GoRoute(
      path: '/favorites',
      builder: (context, state) => const FavoritesPage(),
    ),
    GoRoute(
      path: '/image-favorites',
      builder: (context, state) => const ImageFavoritesPage(),
    ),
    GoRoute(path: '/history', builder: (context, state) => const HistoryPage()),
    GoRoute(
      path: '/login',
      builder: (context, state) => LoginPage(
        initialSourceKey: state.uri.queryParameters['source'] ?? 'jm',
      ),
    ),
    GoRoute(
      path: '/nhentai/verify',
      builder: (context, state) => const NhentaiVerifyPage(),
    ),
    GoRoute(
      path: '/accounts',
      builder: (context, state) => const AccountsPage(),
    ),
    GoRoute(
      path: '/settings',
      builder: (context, state) => const SettingsPage(),
    ),
    GoRoute(path: '/about', builder: (context, state) => const AboutPage()),
    GoRoute(
      path: '/settings/sources',
      builder: (context, state) => const SourceManagerPage(),
    ),
    GoRoute(
      path: '/settings/source',
      builder: (context, state) => SourceSettingsPage(
        sourceKey: state.uri.queryParameters['source'] ?? 'jm',
      ),
    ),
    GoRoute(
      path: '/settings/reader',
      builder: (context, state) => const ReaderSettingsPage(),
    ),
    GoRoute(path: '/logs', builder: (context, state) => const LogViewerPage()),
    GoRoute(
      path: '/webdav',
      builder: (context, state) => const WebDavSettingsPage(),
    ),
    GoRoute(
      path: '/detail/:sourceKey/:comicId',
      builder: (context, state) => DetailPage(
        sourceKey: state.pathParameters['sourceKey']!,
        comicId: state.pathParameters['comicId']!,
      ),
      routes: [
        GoRoute(
          path: 'chapters',
          builder: (context, state) => DetailChaptersPage(
            sourceKey: state.pathParameters['sourceKey']!,
            comicId: state.pathParameters['comicId']!,
          ),
        ),
        GoRoute(
          path: 'comments',
          builder: (context, state) => DetailCommentsPage(
            sourceKey: state.pathParameters['sourceKey']!,
            comicId: state.pathParameters['comicId']!,
          ),
        ),
      ],
    ),
    GoRoute(
      path: '/reader',
      builder: (context, state) {
        final extra = state.extra;
        if (extra is! ComicState) {
          return NotFoundPage(uri: state.uri, message: '阅读器参数无效');
        }
        final comicState = extra;
        final source = ComicSource.find(comicState.sourceKey);
        final imageLoader = readerRouteNetworkLoader(comicState, source);
        return ReaderV2(comicState: comicState, imageLoader: imageLoader);
      },
    ),
  ],
  errorBuilder: (context, state) => NotFoundPage(uri: state.uri),
);

class NotFoundPage extends StatelessWidget {
  const NotFoundPage({super.key, required this.uri, this.message = '页面不存在'});

  final Uri uri;
  final String message;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('404')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.error_outline_rounded,
                size: 56,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(height: 16),
              Text(
                message,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(uri.toString(), textAlign: TextAlign.center),
              const SizedBox(height: 24),
              Wrap(
                spacing: 12,
                children: [
                  OutlinedButton(
                    onPressed: () {
                      final router = GoRouter.of(context);
                      if (router.canPop()) {
                        router.pop();
                      } else {
                        router.go('/');
                      }
                    },
                    child: const Text('返回上一页'),
                  ),
                  FilledButton(
                    onPressed: () => context.go('/'),
                    child: const Text('返回首页'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class JoyComicApp extends StatelessWidget {
  const JoyComicApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: AppData.instance.themeNotifier,
      builder: (context, themeMode, _) {
        return MaterialApp.router(
          title: 'Joy Comic',
          debugShowCheckedModeBanner: false,
          routerConfig: appRouter,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          themeMode: themeMode,
          builder: (context, child) {
            final isDark = Theme.of(context).brightness == Brightness.dark;
            final overlay =
                (isDark
                        ? SystemUiOverlayStyle.light
                        : SystemUiOverlayStyle.dark)
                    .copyWith(
                      statusBarColor: Colors.transparent,
                      systemNavigationBarColor: Colors.transparent,
                      systemNavigationBarDividerColor: Colors.transparent,
                      systemNavigationBarIconBrightness: isDark
                          ? Brightness.light
                          : Brightness.dark,
                      systemNavigationBarContrastEnforced: false,
                    );
            return AnnotatedRegion<SystemUiOverlayStyle>(
              value: overlay,
              child: PrivacyGate(child: child ?? const SizedBox.shrink()),
            );
          },
        );
      },
    );
  }
}
