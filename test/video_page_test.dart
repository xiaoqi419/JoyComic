import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:joycomic/database/joy_database.dart';
import 'package:joycomic/database/video_history_helper.dart';
import 'package:joycomic/network/jm/jm_video_models.dart';
import 'package:joycomic/network/maccms/maccms_video_models.dart';
import 'package:joycomic/network/res.dart';
import 'package:joycomic/network/video/video_source_models.dart';
import 'package:joycomic/views/video/video_page.dart';
import 'package:joycomic/views/video/video_player_page.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:video_player/video_player.dart';
import 'package:webview_flutter/webview_flutter.dart';

void main() {
  test(
    'fullscreen policy changes orientation only after an explicit toggle',
    () async {
      final orientationCalls = <List<DeviceOrientation>>[];
      final uiModeCalls = <SystemUiMode>[];

      await applyVideoFullscreenState(
        fullscreen: true,
        restoreOrientations: const <DeviceOrientation>[
          DeviceOrientation.portraitUp,
        ],
        setOrientations: (orientations) async =>
            orientationCalls.add(orientations),
        setUiMode: (mode) async => uiModeCalls.add(mode),
      );
      await applyVideoFullscreenState(
        fullscreen: false,
        restoreOrientations: const <DeviceOrientation>[
          DeviceOrientation.portraitUp,
        ],
        setOrientations: (orientations) async =>
            orientationCalls.add(orientations),
        setUiMode: (mode) async => uiModeCalls.add(mode),
      );

      expect(orientationCalls, <List<DeviceOrientation>>[
        <DeviceOrientation>[
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ],
        <DeviceOrientation>[DeviceOrientation.portraitUp],
      ]);
      expect(uiModeCalls, <SystemUiMode>[
        SystemUiMode.immersiveSticky,
        SystemUiMode.edgeToEdge,
      ]);
    },
  );

  test('navigation approvals reject stale generations and revoke failures', () {
    final tracker = NavigationApprovalTracker();
    final first = tracker.beginRequest();
    tracker.approve('https://18comic.vip/old', first);

    final second = tracker.beginRequest();
    expect(tracker.consume('https://18comic.vip/old'), isFalse);
    tracker.approve('https://18comic.vip/current', second);
    expect(tracker.consume('https://18comic.vip/current'), isTrue);
    expect(tracker.isLoaded('https://18comic.vip/current'), isTrue);

    final third = tracker.beginRequest();
    expect(tracker.isLoaded('https://18comic.vip/current'), isFalse);
    tracker.approve('https://18comic.vip/failure', third);
    tracker.revoke('https://18comic.vip/failure', third);
    expect(tracker.consume('https://18comic.vip/failure'), isFalse);
  });

  test('only main-frame navigation enters the verified load flow', () {
    expect(
      isMainFrameNavigation(
        const NavigationRequest(
          url: 'https://18comic.vip/frame',
          isMainFrame: false,
        ),
      ),
      isFalse,
    );
    expect(
      isMainFrameNavigation(
        const NavigationRequest(
          url: 'https://18comic.vip/page',
          isMainFrame: true,
        ),
      ),
      isTrue,
    );
  });

  test('video WebView enables inline autoplay on iOS', () {
    expect(videoWebViewPlaybackPolicy.allowsInlineMediaPlayback, isTrue);
    expect(videoWebViewPlaybackPolicy.requiresUserAction, isFalse);
  });

  test('iOS and macOS select the native platform view backend', () {
    expect(
      nativeVideoViewType(TargetPlatform.iOS),
      VideoViewType.platformView,
    );
    expect(
      nativeVideoViewType(TargetPlatform.macOS),
      VideoViewType.platformView,
    );
  });

  test('non-Apple targets retain the texture backend', () {
    expect(
      nativeVideoViewType(TargetPlatform.android),
      VideoViewType.textureView,
    );
    expect(
      nativeVideoViewType(TargetPlatform.windows),
      VideoViewType.textureView,
    );
  });

  test('native controller uses the selected view type', () {
    final controller = createNativeVideoController(
      'https://18comic.vip/video/test.m3u8',
      platform: TargetPlatform.iOS,
    );
    addTearDown(controller.dispose);
    expect(controller.viewType, VideoViewType.platformView);
  });

  test('native video diagnostics describe media and render state', () {
    const value = VideoPlayerValue(
      duration: Duration(seconds: 12),
      size: Size(1920, 1080),
      isInitialized: true,
      isPlaying: true,
    );

    final description = describeNativeVideoState(
      value,
      viewType: VideoViewType.platformView,
      source:
          'https://cdn.example/video/index.m3u8?token=secret#private-fragment',
    );

    expect(
      description,
      contains('source=https://cdn.example/video/index.m3u8'),
    );
    expect(description, isNot(contains('secret')));
    expect(description, isNot(contains('private-fragment')));
    expect(description, contains('view=platformView'));
    expect(description, contains('size=1920.0x1080.0'));
    expect(description, contains('aspect=1.777'));
    expect(description, contains('duration=12000ms'));
    expect(description, contains('playing=true'));
    expect(description, contains('buffering=false'));
  });

  test(
    'direct HLS HTML embeds a local player without leaking query values',
    () {
      const source = 'https://cdn.example/a.m3u8?token=secret';
      final html = buildDirectHlsVideoHtml(source);
      expect(html, contains('<video'));
      expect(html, contains('playsinline'));
      expect(html, contains('loadedmetadata'));
      expect(html, isNot(contains('token=secret')));
    },
  );

  test('direct HLS only becomes visible after a media-ready event', () {
    expect(isDirectHlsReadyEvent('loadedmetadata'), isTrue);
    expect(isDirectHlsReadyEvent('canplay'), isTrue);
    expect(isDirectHlsReadyEvent('playing'), isTrue);
    expect(isDirectHlsReadyEvent('waiting'), isFalse);
    expect(isDirectHlsReadyEvent('stalled'), isFalse);
  });

  testWidgets('video loading surface covers the white platform view', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: VideoLoadingSurface(message: '正在获取视频地址')),
    );

    expect(find.text('正在获取视频地址'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    final surface = tester.widget<ColoredBox>(find.byType(ColoredBox).last);
    expect(surface.color, Colors.black);
  });

  test('zero-size initialized media is treated as non-renderable', () {
    const value = VideoPlayerValue(
      duration: Duration(minutes: 5),
      size: Size.zero,
      isInitialized: true,
      isBuffering: true,
    );

    expect(isNativeVideoRenderable(value), isFalse);
  });

  test('quality changes clamp a saved position to the new duration', () {
    expect(
      clampVideoPosition(
        const Duration(seconds: 12),
        const Duration(seconds: 30),
      ),
      const Duration(seconds: 12),
    );
    expect(
      clampVideoPosition(
        const Duration(seconds: 40),
        const Duration(seconds: 30),
      ),
      const Duration(seconds: 30),
    );
  });

  test('public HTTP subframes require resolved-public approval', () async {
    final checkedHosts = <String>[];
    Future<bool> approve(Uri uri) async {
      checkedHosts.add(uri.host);
      return true;
    }

    expect(
      await shouldAllowVideoSubframeNavigation(
        const NavigationRequest(
          url: 'https://player.example/embed/123',
          isMainFrame: false,
        ),
        remoteUriChecker: approve,
      ),
      isTrue,
    );
    expect(checkedHosts, <String>['player.example']);
    expect(
      await shouldAllowVideoSubframeNavigation(
        const NavigationRequest(
          url: 'http://127.0.0.1/private',
          isMainFrame: false,
        ),
        remoteUriChecker: approve,
      ),
      isFalse,
    );
    expect(
      await shouldAllowVideoSubframeNavigation(
        const NavigationRequest(url: 'javascript:alert(1)', isMainFrame: false),
        remoteUriChecker: approve,
      ),
      isFalse,
    );
    expect(checkedHosts, <String>[
      'player.example',
    ], reason: 'unsafe URLs must be rejected before DNS approval');
  });

  test('async resource completion requires identity and generation', () {
    final current = Object();
    final stale = Object();
    expect(isCurrentGenerationResource(current, current, 2, 2), isTrue);
    expect(isCurrentGenerationResource(stale, current, 2, 2), isFalse);
    expect(isCurrentGenerationResource(current, current, 1, 2), isFalse);
  });

  test('WebView keys isolate different video URLs', () {
    expect(
      videoWebViewKey('https://18comic.vip/video/a'),
      videoWebViewKey('https://18comic.vip/video/a'),
    );
    expect(
      videoWebViewKey('https://18comic.vip/video/a'),
      isNot(videoWebViewKey('https://18comic.vip/video/b')),
    );
  });
  testWidgets('video page uses JM categories, search, and pagination', (
    tester,
  ) async {
    final requests = <String>[];
    Future<Res<({List<JmVideoItem> items, int total})>> loader({
      int page = 1,
      String videoType = '',
      String searchQuery = '',
      String subCategory = '',
    }) async {
      requests.add('$page|$videoType|$searchQuery|$subCategory');
      return Res((
        items: <JmVideoItem>[
          JmVideoItem(
            id: 'v$page',
            title: 'Video $page',
            photo: '',
            tags: const <String>[],
            backlink: 'https://18comic.vip/video/v$page',
          ),
        ],
        total: 40,
      ));
    }

    await tester.pumpWidget(MaterialApp(home: VideoPage(loader: loader)));
    await tester.pumpAndSettle();
    expect(requests, contains('1|||'));
    expect(find.text('Video 1'), findsOneWidget);

    await tester.tap(find.text('Cosplay'));
    await tester.pumpAndSettle();
    expect(requests, contains('1|cos||'));

    await tester.tap(find.text('其他影片'));
    await tester.pumpAndSettle();
    expect(requests, contains('1|dirt||incx'));

    await tester.tap(find.text('H动漫'));
    await tester.pumpAndSettle();
    expect(requests, contains('1|video||'));

    await tester.enterText(
      find.byKey(const Key('video-search-field')),
      'keyword',
    );
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(requests, contains('1|video|keyword|'));

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -500));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('video-load-more')));
    await tester.pumpAndSettle();
    expect(requests, contains('2|video|keyword|'));
    expect(find.text('Video 2'), findsOneWidget);
  });

  testWidgets('video card opens the dedicated player route', (tester) async {
    String? openedId;
    String? openedType;
    final router = GoRouter(
      initialLocation: '/video',
      routes: <RouteBase>[
        GoRoute(
          path: '/video',
          builder: (_, __) => VideoPage(
            loader: ({
              page = 1,
              videoType = '',
              searchQuery = '',
              subCategory = '',
            }) async =>
                Res((
                  items: <JmVideoItem>[
                    JmVideoItem(
                      id: 'route-id',
                      title: 'Route Video',
                      photo: '',
                      tags: const <String>[],
                      backlink: 'https://18comic.vip/video/route-id',
                      videoType: 'cos',
                    ),
                  ],
                  total: 1,
                )),
          ),
        ),
        GoRoute(
          path: '/video/player/:id',
          builder: (_, state) {
            openedId = state.pathParameters['id'];
            openedType = state.uri.queryParameters['videoType'];
            return const Scaffold(body: Text('player-opened'));
          },
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Route Video'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Route Video'));
    await tester.pumpAndSettle();

    expect(openedId, 'route-id');
    expect(openedType, 'cos');
    expect(find.text('player-opened'), findsOneWidget);
  });

  testWidgets('player uses WebView fallback when direct playback is absent', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerPage(
          remoteUriChecker: (_) async => true,
          videoId: 'fallback-id',
          loader: (_) async => Res(
            JmVideoDetail(
              id: 'fallback-id',
              title: 'Fallback Video',
              description: '',
              photo: '',
              videoSrc: '',
              fullUrl: 'https://18comic.vip/video/fallback-id',
              tags: <String>[],
              backlink: '',
              relatedVideos: <JmVideoItem>[],
            ),
          ),
          webViewBuilder: (_, url, __) => Text('web:$url'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('web:https://18comic.vip/video/fallback-id'),
      findsOneWidget,
    );
    expect(find.text('浏览器打开'), findsOneWidget);
  });

  testWidgets('native playback failure switches to WebView fallback', (
    tester,
  ) async {
    VoidCallback? failPlayback;
    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerPage(
          remoteUriChecker: (_) async => true,
          videoId: 'direct-id',
          loader: (_) async => Res(
            JmVideoDetail(
              id: 'direct-id',
              title: 'Direct Video',
              description: '',
              photo: '',
              videoSrc: 'https://cdn.example/video.m3u8',
              fullUrl: 'https://18comic.vip/video/direct-id',
              tags: <String>[],
              backlink: '',
              relatedVideos: <JmVideoItem>[],
            ),
          ),
          directPlayerBuilder: (_, __, onFailure) {
            failPlayback = onFailure;
            return const Text('native-player');
          },
          webViewBuilder: (_, url, __) => Text('web:$url'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('native-player'), findsOneWidget);

    failPlayback!();
    await tester.pumpAndSettle();
    expect(
      find.text('web:https://18comic.vip/video/direct-id'),
      findsOneWidget,
    );
  });

  testWidgets('direct HLS failure returns to the detail WebView extractor', (
    tester,
  ) async {
    VoidCallback? failPlayback;
    VoidCallback? failDirectHls;
    final directFallbackSources = <String>[];
    const manifest = '''#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=5200000,RESOLUTION=1920x1080
1080/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2600000,RESOLUTION=1280x720
720/index.m3u8
''';
    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerPage(
          remoteUriChecker: (_) async => true,
          hlsManifestLoader: (_) async => manifest,
          videoId: 'direct-fallback-id',
          loader: (_) async => Res(
            JmVideoDetail(
              id: 'direct-fallback-id',
              title: 'Direct fallback',
              description: '',
              photo: '',
              videoSrc: 'https://cdn.example/video.m3u8?token=secret',
              fullUrl: 'https://18comic.vip/video/direct-fallback-id',
              tags: const <String>[],
              backlink: '',
              relatedVideos: const <JmVideoItem>[],
            ),
          ),
          directPlayerBuilder: (_, __, onFailure) {
            failPlayback = onFailure;
            return const Text('native-player');
          },
          directHlsWebViewBuilder: (_, source, onFailure) {
            directFallbackSources.add(source);
            failDirectHls = onFailure;
            return const Text('direct-hls-web');
          },
          webViewBuilder: (_, url, __) => Text('web:$url'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    failPlayback!();
    await tester.pumpAndSettle();

    expect(find.text('direct-hls-web'), findsOneWidget);
    expect(
      directFallbackSources.last,
      'https://cdn.example/video.m3u8?token=secret',
    );

    await tester.tap(find.text('清晰度：自动'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(PopupMenuItem<String>, '720p'));
    await tester.pumpAndSettle();

    expect(directFallbackSources.last, 'https://cdn.example/720/index.m3u8');

    failDirectHls!();
    await tester.pumpAndSettle();
    expect(
      find.text('web:https://18comic.vip/video/direct-fallback-id'),
      findsOneWidget,
    );
  });

  testWidgets('HLS master playlist exposes real quality choices', (
    tester,
  ) async {
    final directSources = <String>[];
    const manifest = '''#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=900000,RESOLUTION=640x360
360/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=5200000,RESOLUTION=1920x1080
1080/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2600000,RESOLUTION=1280x720
720/index.m3u8
''';

    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerPage(
          remoteUriChecker: (_) async => true,
          hlsManifestLoader: (_) async => manifest,
          videoId: 'quality-id',
          loader: (_) async => Res(
            JmVideoDetail(
              id: 'quality-id',
              title: 'Quality Video',
              description: '',
              photo: '',
              videoSrc: 'https://cdn.example/video/master.m3u8',
              fullUrl: 'https://18comic.vip/video/quality-id',
              tags: const <String>[],
              backlink: '',
              relatedVideos: const <JmVideoItem>[],
            ),
          ),
          directPlayerBuilder: (_, source, __) {
            directSources.add(source);
            return const Text('quality-player');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('清晰度：自动'), findsOneWidget);
    expect(directSources.last, 'https://cdn.example/video/master.m3u8');

    await tester.tap(find.text('清晰度：自动'));
    await tester.pumpAndSettle();
    expect(find.text('1080p'), findsOneWidget);

    await tester.tap(find.widgetWithText(PopupMenuItem<String>, '1080p'));
    await tester.pumpAndSettle();
    expect(find.text('清晰度：1080p'), findsOneWidget);
    expect(directSources.last, 'https://cdn.example/video/1080/index.m3u8');
  });

  testWidgets('relative API video source resolves against the video page', (
    tester,
  ) async {
    String? directSource;
    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerPage(
          remoteUriChecker: (_) async => true,
          videoId: 'relative-source',
          loader: (_) async => Res(
            JmVideoDetail(
              id: 'relative-source',
              title: 'Relative source',
              description: '',
              photo: '',
              videoSrc: '/media/movie.m3u8',
              fullUrl: '/video/relative-source',
              tags: const <String>[],
              backlink: '',
              relatedVideos: const <JmVideoItem>[],
            ),
          ),
          directPlayerBuilder: (_, source, __) {
            directSource = source;
            return Text('native:$source');
          },
          webViewBuilder: (_, url, __) => Text('web:$url'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(directSource, 'https://18comic.vip/media/movie.m3u8');
    expect(
      find.text('native:https://18comic.vip/media/movie.m3u8'),
      findsOneWidget,
    );
  });

  test('bridge parser accepts strict public HTTP JSON only', () {
    const pageUrl = 'https://18comic.vip/video/v1';
    expect(
      parseExtractedVideoMessage(
        '{"type":"video_src","src":"/media/video.m3u8"}',
        pageUrl: pageUrl,
      ),
      'https://18comic.vip/media/video.m3u8',
    );
    expect(
      parseExtractedVideoMessage(
        'https://cdn.example/video.m3u8',
        pageUrl: pageUrl,
      ),
      isNull,
    );
    expect(
      parseExtractedVideoMessage(
        '{"type":"video_src","src":"file:///private/video.mp4"}',
        pageUrl: pageUrl,
      ),
      isNull,
    );
    expect(
      parseExtractedVideoMessage(
        '{"type":"video_src","src":"http://127.0.0.1/video.mp4"}',
        pageUrl: pageUrl,
      ),
      isNull,
    );
    for (final source in const <String>[
      'https://[::1]/video.mp4',
      'https://[::ffff:127.0.0.1]/video.mp4',
      'https://2130706433/video.mp4',
      'https://127.1/video.mp4',
      'https://0177.0.0.1/video.mp4',
      'https://0x7f.0.0.1/video.mp4',
    ]) {
      expect(
        parseExtractedVideoMessage(
          '{"type":"video_src","src":"$source"}',
          pageUrl: pageUrl,
        ),
        isNull,
      );
    }
    expect(
      parseExtractedVideoMessage(
        '{"type":"log","src":"https://cdn.example/video.mp4"}',
        pageUrl: pageUrl,
      ),
      isNull,
    );
    expect(
      parseExtractedVideoMessage(
        '{"type":"video_src","src":"https://cdn.example/video.mp4"}',
        pageUrl: pageUrl,
        expectedNonce: 'trusted-nonce',
      ),
      isNull,
    );
    expect(
      parseExtractedVideoMessage(
        '{"type":"video_src","src":"https://cdn.example/video.mp4","token":"trusted-nonce"}',
        pageUrl: pageUrl,
        expectedNonce: 'trusted-nonce',
      ),
      'https://cdn.example/video.mp4',
    );
  });

  test('resolved public URL checks reject local IP literals', () async {
    expect(
      await isResolvedPublicHttpUri(Uri.parse('https://127.0.0.1/video.mp4')),
      isFalse,
    );
    expect(
      await isResolvedPublicHttpUri(
        Uri.parse('https://[::ffff:127.0.0.1]/video.mp4'),
      ),
      isFalse,
    );
  });

  test('trusted JM playback hosts do not depend on DNS preflight', () async {
    var dnsChecks = 0;
    Future<bool> unavailableDns(Uri _) async {
      dnsChecks += 1;
      return false;
    }

    expect(
      await isJmPlaybackRemoteUriAllowed(
        Uri.parse(
          'https://ms18comic-2.iiooxx.rocks/video_path_m3u8/6638/index.m3u8',
        ),
        dnsChecker: unavailableDns,
      ),
      isTrue,
    );
    expect(
      await isJmPlaybackRemoteUriAllowed(
        Uri.parse('https://18comic.vip/video/6638'),
        dnsChecker: unavailableDns,
      ),
      isTrue,
    );
    expect(dnsChecks, 0);
  });

  test(
    'unknown playback hosts remain DNS checked and private URLs fail',
    () async {
      var dnsChecks = 0;
      Future<bool> unavailableDns(Uri _) async {
        dnsChecks += 1;
        return false;
      }

      expect(
        await isJmPlaybackRemoteUriAllowed(
          Uri.parse('https://unknown.example/video.m3u8'),
          dnsChecker: unavailableDns,
        ),
        isFalse,
      );
      expect(
        await isJmPlaybackRemoteUriAllowed(
          Uri.parse('http://127.0.0.1/private.m3u8'),
          dnsChecker: unavailableDns,
        ),
        isFalse,
      );
      expect(dnsChecks, 1);
    },
  );

  test('WebView navigation remains inside trusted JM public hosts', () {
    final initial = Uri.parse('https://18comic.vip/video/v1');
    expect(isTrustedJmPageUri(initial, initial: initial), isTrue);
    expect(
      isTrustedJmPageUri(
        Uri.parse('https://jmcomic1.cc/video/v1'),
        initial: initial,
      ),
      isTrue,
    );
    expect(
      isTrustedJmPageUri(
        Uri.parse('https://evil.example/video/v1'),
        initial: initial,
      ),
      isFalse,
    );
    expect(
      isTrustedJmPageUri(
        Uri.parse('http://127.0.0.1/video/v1'),
        initial: initial,
      ),
      isFalse,
    );
    final untrustedInitial = Uri.parse('https://evil.example/video/v1');
    expect(
      isTrustedJmPageUri(untrustedInitial, initial: untrustedInitial),
      isFalse,
    );
  });

  test('video extraction script observes dynamic DOM and nested payloads', () {
    expect(videoExtractionJavaScript, contains('MutationObserver'));
    expect(videoExtractionJavaScript, contains('setInterval'));
    expect(
      videoExtractionJavaScript,
      contains('value.data && value.data.video && value.data.video.video_src'),
    );
  });

  test('only main-frame or unknown WebView errors fail extraction', () {
    expect(
      shouldFailWebViewForResourceError(
        const WebResourceError(
          errorCode: -1,
          description: 'subresource',
          isForMainFrame: false,
        ),
      ),
      isFalse,
    );
    expect(
      shouldFailWebViewForResourceError(
        const WebResourceError(
          errorCode: -1,
          description: 'main frame',
          isForMainFrame: true,
        ),
      ),
      isTrue,
    );
    expect(
      shouldFailWebViewForResourceError(
        const WebResourceError(errorCode: -1, description: 'unknown frame'),
      ),
      isTrue,
    );
  });

  testWidgets('invalid API direct source falls back without native playback', (
    tester,
  ) async {
    var nativeBuilt = false;
    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerPage(
          remoteUriChecker: (_) async => true,
          videoId: 'unsafe-source',
          loader: (_) async => Res(
            JmVideoDetail(
              id: 'unsafe-source',
              title: 'Unsafe',
              description: '',
              photo: '',
              videoSrc: 'file:///private/video.mp4',
              fullUrl: 'https://18comic.vip/video/unsafe-source',
              tags: <String>[],
              backlink: '',
              relatedVideos: <JmVideoItem>[],
            ),
          ),
          directPlayerBuilder: (_, __, ___) {
            nativeBuilt = true;
            return const Text('unsafe-native');
          },
          webViewBuilder: (_, __, ___) => const Text('safe-web-fallback'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(nativeBuilt, isFalse);
    expect(find.text('safe-web-fallback'), findsOneWidget);
  });

  testWidgets('a failed extracted source is rejected without a playback loop', (
    tester,
  ) async {
    const failedSource = 'https://cdn.example/failed.m3u8';
    const replacementSource = 'https://cdn.example/replacement.m3u8';
    VoidCallback? failPlayback;
    ValueChanged<String>? extract;
    final directSources = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerPage(
          remoteUriChecker: (_) async => true,
          videoId: 'loop-id',
          loader: (_) async => Res(
            JmVideoDetail(
              id: 'loop-id',
              title: 'Loop guard',
              description: '',
              photo: '',
              videoSrc: failedSource,
              fullUrl: 'https://18comic.vip/video/loop-id',
              tags: <String>[],
              backlink: '',
              relatedVideos: <JmVideoItem>[],
            ),
          ),
          directPlayerBuilder: (_, source, onFailure) {
            directSources.add(source);
            failPlayback = onFailure;
            return Text('native:$source');
          },
          webViewBuilder: (_, __, onExtracted) {
            extract = onExtracted;
            return const Text('extracting-web');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('native:$failedSource'), findsOneWidget);

    failPlayback!();
    await tester.pump();
    expect(find.text('extracting-web'), findsOneWidget);

    extract!(failedSource);
    await tester.pump();
    expect(find.text('extracting-web'), findsOneWidget);
    expect(
      directSources.where((source) => source == failedSource),
      hasLength(1),
    );

    extract!(replacementSource);
    await tester.pumpAndSettle();
    expect(find.text('native:$replacementSource'), findsOneWidget);
  });

  testWidgets('external launcher false result shows an actionable error', (
    tester,
  ) async {
    Uri? launched;
    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerPage(
          remoteUriChecker: (_) async => true,
          videoId: 'external-id',
          loader: (_) async => Res(
            JmVideoDetail(
              id: 'external-id',
              title: 'External',
              description: '',
              photo: '',
              videoSrc: '',
              fullUrl: 'https://18comic.vip/video/external-id',
              tags: <String>[],
              backlink: '',
              relatedVideos: <JmVideoItem>[],
            ),
          ),
          webViewBuilder: (_, __, ___) => const Text('external-web'),
          externalLauncher: (uri) async {
            launched = uri;
            return false;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(TextButton, '浏览器打开'));
    await tester.pump();

    expect(launched.toString(), 'https://18comic.vip/video/external-id');
    expect(find.text('无法打开外部浏览器'), findsOneWidget);
  });

  testWidgets('external launcher exceptions show an actionable error', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerPage(
          remoteUriChecker: (_) async => true,
          videoId: 'external-throw',
          loader: (_) async => Res(
            JmVideoDetail(
              id: 'external-throw',
              title: 'External throw',
              description: '',
              photo: '',
              videoSrc: '',
              fullUrl: 'https://18comic.vip/video/external-throw',
              tags: <String>[],
              backlink: '',
              relatedVideos: <JmVideoItem>[],
            ),
          ),
          webViewBuilder: (_, __, ___) => const Text('external-web'),
          externalLauncher: (_) => throw StateError('launch failed'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(TextButton, '浏览器打开'));
    await tester.pump();

    expect(find.text('无法打开外部浏览器'), findsOneWidget);
  });

  testWidgets('player keeps caller orientation until dispose', (tester) async {
    const channel = MethodChannel('flutter/platform', JSONMethodCodec());
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerPage(
          remoteUriChecker: (_) async => true,
          videoId: 'orientation-id',
          restoreOrientations: const <DeviceOrientation>[
            DeviceOrientation.portraitDown,
          ],
          loader: (_) async => Res(
            JmVideoDetail(
              id: 'orientation-id',
              title: 'Orientation',
              description: '',
              photo: '',
              videoSrc: '',
              fullUrl: 'https://18comic.vip/video/orientation-id',
              tags: <String>[],
              backlink: '',
              relatedVideos: <JmVideoItem>[],
            ),
          ),
          webViewBuilder: (_, __, ___) => const Text('orientation-web'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    final orientationCalls = calls
        .where((call) => call.method == 'SystemChrome.setPreferredOrientations')
        .toList();
    expect(orientationCalls, hasLength(1));
    expect(orientationCalls.single.arguments, <String>[
      'DeviceOrientation.portraitDown',
    ]);
  });

  testWidgets('stale detail results cannot overwrite a newer video', (
    tester,
  ) async {
    final oldResult = Completer<Res<JmVideoDetail>>();
    final newResult = Completer<Res<JmVideoDetail>>();
    Future<Res<JmVideoDetail>> loader(String id) {
      return id == 'old' ? oldResult.future : newResult.future;
    }

    Res<JmVideoDetail> detail(String id) => Res(
      JmVideoDetail(
        id: id,
        title: id,
        description: '',
        photo: '',
        videoSrc: '',
        fullUrl: 'https://18comic.vip/video/$id',
        tags: <String>[],
        backlink: '',
        relatedVideos: <JmVideoItem>[],
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerPage(
          remoteUriChecker: (_) async => true,
          videoId: 'old',
          loader: loader,
          webViewBuilder: (_, __, ___) => const Text('stale-web'),
        ),
      ),
    );
    await tester.pump();
    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerPage(
          remoteUriChecker: (_) async => true,
          videoId: 'new',
          loader: loader,
          webViewBuilder: (_, __, ___) => const Text('stale-web'),
        ),
      ),
    );
    oldResult.complete(detail('old'));
    await tester.pump();
    expect(find.text('old'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    newResult.complete(detail('new'));
    await tester.pumpAndSettle();
    expect(find.text('new'), findsOneWidget);
    expect(find.text('old'), findsNothing);
  });

  testWidgets('detail loader exceptions leave a recoverable fallback state', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerPage(
          remoteUriChecker: (_) async => true,
          videoId: 'throws',
          loader: (_) async => throw StateError('network down'),
          webViewBuilder: (_, __, ___) => const Text('exception-web'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('视频详情加载失败'), findsOneWidget);
    expect(find.text('exception-web'), findsOneWidget);
  });

  testWidgets('concurrent extracted sources serialize until current fails', (
    tester,
  ) async {
    const sourceA = 'https://cdn.example/a.m3u8';
    const sourceB = 'https://cdn.example/b.m3u8';
    final checks = <String, Completer<bool>>{};
    ValueChanged<String>? extract;
    VoidCallback? failPlayback;

    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerPage(
          videoId: 'concurrent',
          remoteUriChecker: (uri) {
            return (checks[uri.toString()] ??= Completer<bool>()).future;
          },
          loader: (_) async => Res(
            JmVideoDetail(
              id: 'concurrent',
              title: 'Concurrent',
              description: '',
              photo: '',
              videoSrc: '',
              fullUrl: 'https://18comic.vip/video/concurrent',
              tags: <String>[],
              backlink: '',
              relatedVideos: <JmVideoItem>[],
            ),
          ),
          webViewBuilder: (_, __, onExtracted) {
            extract = onExtracted;
            return const Text('concurrent-web');
          },
          directPlayerBuilder: (_, source, onFailure) {
            failPlayback = onFailure;
            return Text('concurrent-native:$source');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    extract!(sourceA);
    extract!(sourceB);
    await tester.pump();
    expect(checks.keys, <String>[sourceA]);

    checks[sourceA]!.complete(true);
    await tester.pumpAndSettle();
    expect(find.text('concurrent-native:$sourceA'), findsOneWidget);
    expect(checks.containsKey(sourceB), isFalse);

    failPlayback!();
    await tester.pump();
    expect(checks.containsKey(sourceB), isTrue);
    checks[sourceB]!.complete(true);
    await tester.pumpAndSettle();
    expect(find.text('concurrent-native:$sourceB'), findsOneWidget);
  });

  testWidgets('native failure refreshes expired HLS signature once before fallback', (
    tester,
  ) async {
    var loadCount = 0;
    VoidCallback? failPlayback;
    final seenSources = <String>[];

    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerPage(
          remoteUriChecker: (_) async => true,
          videoId: 'sig-refresh-id',
          videoType: 'cos',
          loader: (_) async {
            loadCount++;
            return Res(
              JmVideoDetail(
                id: 'sig-refresh-id',
                title: 'Signed Video',
                description: '',
                photo: '',
                videoSrc: 'https://cdn.example/index.m3u8?e=2000&st=sig$loadCount',
                fullUrl: 'https://18comic.vip/video/sig-refresh-id',
                tags: const <String>[],
                backlink: '',
                relatedVideos: const <JmVideoItem>[],
              ),
            );
          },
          directPlayerBuilder: (_, source, onFailure) {
            seenSources.add(source);
            failPlayback = onFailure;
            return Text('player:$source');
          },
          webViewBuilder: (_, url, __) => Text('web:$url'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(loadCount, 1);
    expect(find.text('player:https://cdn.example/index.m3u8?e=2000&st=sig1'), findsOneWidget);

    failPlayback!();
    await tester.pumpAndSettle();
    expect(loadCount, 2);
    expect(
      seenSources,
      containsAllInOrder(<String>[
        'https://cdn.example/index.m3u8?e=2000&st=sig1',
        'https://cdn.example/index.m3u8?e=2000&st=sig2',
      ]),
    );
    expect(find.text('player:https://cdn.example/index.m3u8?e=2000&st=sig2'), findsOneWidget);
  });

  testWidgets('VideoPage keeps items on loadMore failure and stops on duplicates', (
    tester,
  ) async {
    var pageCall = 0;
    Future<Res<({List<JmVideoItem> items, int total})>> loader({
      int page = 1,
      String videoType = '',
      String searchQuery = '',
      String subCategory = '',
    }) async {
      pageCall++;
      if (page == 1) {
        return Res((
          items: <JmVideoItem>[
            JmVideoItem(
              id: 'v1',
              title: 'First Video',
              photo: '',
              tags: const <String>[],
              backlink: '',
              videoType: 'video',
            ),
          ],
          total: 3,
        ));
      }
      if (pageCall == 2) {
        return const Res(null, errorMessage: '分页网络错误');
      }
      return Res((
        items: <JmVideoItem>[
          JmVideoItem(
            id: 'v1',
            title: 'First Video',
            photo: '',
            tags: const <String>[],
            backlink: '',
            videoType: 'video',
          ),
        ],
        total: 3,
      ));
    }

    await tester.pumpWidget(MaterialApp(home: VideoPage(loader: loader)));
    await tester.pumpAndSettle();

    expect(find.text('First Video'), findsOneWidget);
    expect(find.byKey(const Key('video-load-more')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('video-load-more')));
    await tester.tap(find.byKey(const Key('video-load-more')));
    await tester.pumpAndSettle();

    expect(find.text('First Video'), findsOneWidget);
    expect(find.text('分页网络错误'), findsOneWidget);
    expect(find.byKey(const Key('video-load-more')), findsOneWidget);

    ScaffoldMessenger.of(
      tester.element(find.byType(VideoPage)),
    ).hideCurrentSnackBar();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('video-load-more')));
    await tester.tap(find.byKey(const Key('video-load-more')));
    await tester.pumpAndSettle();

    expect(find.text('First Video'), findsOneWidget);
    expect(find.byKey(const Key('video-load-more')), findsNothing);
  });

  testWidgets('VideoPage switches to PicACG MacCMS, filters all categories, and opens player', (
    tester,
  ) async {
    final macRequests = <String>[];
    String? pushedRoute;

    final categories = <VideoCategory>[
      const VideoCategory(id: '30', parentId: '0', name: '连续剧'),
      const VideoCategory(id: '32', parentId: '30', name: '欧美剧'),
      const VideoCategory(id: '4', parentId: '0', name: '动漫'),
    ];

    Future<Res<({List<JmVideoItem> items, int total})>> jmLoader({
      int page = 1,
      String videoType = '',
      String searchQuery = '',
      String subCategory = '',
    }) async =>
        Res((
          items: <JmVideoItem>[
            JmVideoItem(
              id: 'jm-1',
              title: 'JM Default Item',
              photo: '',
              tags: const <String>[],
              backlink: '',
              videoType: 'movie',
            ),
          ],
          total: 1,
        ));

    Future<
      Res<
        ({
          List<UnifiedVideoItem> items,
          int total,
          List<VideoCategory> categories,
        })
      >
    >
    macCmsLoader({
      int page = 1,
      String typeId = '',
      String searchQuery = '',
    }) async {
      macRequests.add('$page|$typeId|$searchQuery');
      return Res((
        items: <UnifiedVideoItem>[
          UnifiedVideoItem(
            source: VideoSourceType.picacg,
            id: '170864',
            title: typeId == '32' ? '镀金时代 第四季 (欧美剧)' : '最新精选视频',
            coverUrl: '',
            remarks: '更新至第6集',
          ),
        ],
        total: 1,
        categories: categories,
      ));
    }

    final router = GoRouter(
      routes: <RouteBase>[
        GoRoute(
          path: '/',
          builder: (_, __) => VideoPage(
            loader: jmLoader,
            macCmsLoader: macCmsLoader,
          ),
        ),
        GoRoute(
          path: '/video/player/:id',
          builder: (_, state) {
            pushedRoute = state.uri.toString();
            return Text('player:${state.pathParameters['id']}');
          },
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    expect(find.text('JM Default Item'), findsOneWidget);

    await tester.tap(find.byKey(const Key('video-source-picacg')));
    await tester.pumpAndSettle();

    expect(macRequests, contains('1||'));
    expect(find.text('最新精选视频'), findsOneWidget);
    expect(find.byKey(const Key('maccms-cat-all')), findsOneWidget);
    expect(find.byKey(const Key('maccms-all-categories-btn')), findsOneWidget);

    await tester.tap(find.byKey(const Key('maccms-all-categories-btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('maccms-sheet-cat-32')));
    await tester.pumpAndSettle();

    expect(macRequests, contains('1|32|'));
    expect(find.text('镀金时代 第四季 (欧美剧)'), findsOneWidget);

    await tester.tap(find.text('镀金时代 第四季 (欧美剧)'));
    await tester.pumpAndSettle();
    expect(pushedRoute, contains('/video/player/170864'));
    expect(pushedRoute, contains('source=picacg'));
  });

  testWidgets('VideoPlayerPage for picacg supports line/episode switching and resumes history', (
    tester,
  ) async {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    JoyDatabase.migrateCore(db);
    final history = VideoHistoryHelper(db);
    history.upsert(
      const VideoHistoryRecord(
        sourceKey: 'picacg',
        videoId: '170864',
        title: '镀金时代 第四季',
        lineIndex: 0,
        episodeIndex: 1,
        episodeName: '第2集',
        positionMs: 12000,
        durationMs: 100000,
        updatedAt: 1000,
      ),
    );

    final seenSources = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerPage(
          videoId: '170864',
          sourceKey: 'picacg',
          historyHelper: history,
          remoteUriChecker: (_) async => true,
          macCmsLoader: (_) async => Res(
            UnifiedVideoDetail(
              source: VideoSourceType.picacg,
              id: '170864',
              title: '镀金时代 第四季',
              description: '简介测试',
              coverUrl: '',
              remarks: '更新至第6集',
              lines: <VideoPlayLine>[
                VideoPlayLine(
                  name: 'bfzym3u8',
                  episodes: const <VideoPlayEpisode>[
                    VideoPlayEpisode(
                      name: '第1集',
                      url: 'https://cdn.example/line1/1.m3u8',
                      index: 0,
                    ),
                    VideoPlayEpisode(
                      name: '第2集',
                      url: 'https://cdn.example/line1/2.m3u8',
                      index: 1,
                    ),
                  ],
                ),
                VideoPlayLine(
                  name: 'lzm3u8',
                  episodes: const <VideoPlayEpisode>[
                    VideoPlayEpisode(
                      name: '第1集',
                      url: 'https://cdn.example/line2/1.m3u8',
                      index: 0,
                    ),
                    VideoPlayEpisode(
                      name: '第2集',
                      url: 'https://cdn.example/line2/2.m3u8',
                      index: 1,
                    ),
                  ],
                ),
              ],
            ),
          ),
          directPlayerBuilder: (_, source, __) {
            seenSources.add(source);
            return Text('player:$source');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(seenSources.last, 'https://cdn.example/line1/2.m3u8');
    expect(find.byKey(const Key('video-line-0')), findsOneWidget);
    expect(find.byKey(const Key('video-line-1')), findsOneWidget);
    expect(find.byKey(const Key('video-ep-0')), findsOneWidget);
    expect(find.byKey(const Key('video-ep-1')), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('video-line-1')));
    await tester.tap(find.byKey(const Key('video-line-1')));
    await tester.pumpAndSettle();
    expect(seenSources.last, 'https://cdn.example/line2/2.m3u8');

    await tester.ensureVisible(find.byKey(const Key('video-ep-0')));
    await tester.tap(find.byKey(const Key('video-ep-0')));
    await tester.pumpAndSettle();
    expect(seenSources.last, 'https://cdn.example/line2/1.m3u8');

    final updated = history.find('picacg', '170864');
    expect(updated, isNotNull);
    expect(updated!.lineIndex, 1);
    expect(updated.episodeIndex, 0);
  });

  testWidgets('VideoPlayerPage rejects unsafe episode switch before rendering player', (
    tester,
  ) async {
    final seenSources = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerPage(
          videoId: 'safe-check',
          sourceKey: 'picacg',
          remoteUriChecker: (uri) async => !uri.host.contains('blocked'),
          macCmsLoader: (_) async => Res(
            UnifiedVideoDetail(
              source: VideoSourceType.picacg,
              id: 'safe-check',
              title: 'Safe Check',
              description: '',
              coverUrl: '',
              lines: <VideoPlayLine>[
                VideoPlayLine(
                  name: 'main',
                  episodes: const <VideoPlayEpisode>[
                    VideoPlayEpisode(
                      name: '第1集',
                      url: 'https://cdn.example/ok.m3u8',
                      index: 0,
                    ),
                    VideoPlayEpisode(
                      name: '第2集',
                      url: 'https://blocked.example/evil.m3u8',
                      index: 1,
                    ),
                  ],
                ),
              ],
            ),
          ),
          directPlayerBuilder: (_, source, __) {
            seenSources.add(source);
            return Text('player:$source');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(seenSources, <String>['https://cdn.example/ok.m3u8']);

    await tester.ensureVisible(find.byKey(const Key('video-ep-1')));
    await tester.tap(find.byKey(const Key('video-ep-1')));
    await tester.pumpAndSettle();

    expect(seenSources, isNotEmpty);
    expect(seenSources, everyElement('https://cdn.example/ok.m3u8'));
    expect(find.text('播放地址安全校验未通过或域名解析失败'), findsOneWidget);
  });

  testWidgets('VideoPlayerPage drops stale episode progress callbacks after episode switch (V-01)', (
    tester,
  ) async {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    JoyDatabase.migrateCore(db);
    final history = VideoHistoryHelper(db);

    String? currentMediaKey;
    void Function(String, Duration, Duration)? currentOnProgress;

    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerPage(
          videoId: 'v01-check',
          sourceKey: 'picacg',
          historyHelper: history,
          remoteUriChecker: (_) async => true,
          macCmsLoader: (_) async => Res(
            UnifiedVideoDetail(
              source: VideoSourceType.picacg,
              id: 'v01-check',
              title: 'V01 Test',
              description: '',
              coverUrl: '',
              lines: <VideoPlayLine>[
                VideoPlayLine(
                  name: 'main',
                  episodes: const <VideoPlayEpisode>[
                    VideoPlayEpisode(
                      name: '第1集',
                      url: 'https://cdn.example/ep1.m3u8',
                      index: 0,
                    ),
                    VideoPlayEpisode(
                      name: '第2集',
                      url: 'https://cdn.example/ep2.m3u8',
                      index: 1,
                    ),
                  ],
                ),
              ],
            ),
          ),
          mediaKitBuilder: (_, source, mediaKey, initialPosition, onProgress, __, ___) {
            currentMediaKey = mediaKey;
            currentOnProgress = onProgress;
            return Text('mk:$mediaKey:$source');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(currentMediaKey, '0:0');
    currentOnProgress!(
      '0:0',
      const Duration(minutes: 2),
      const Duration(minutes: 10),
    );
    expect(history.find('picacg', 'v01-check')!.positionMs, 120000);

    await tester.ensureVisible(find.byKey(const Key('video-ep-1')));
    await tester.tap(find.byKey(const Key('video-ep-1')));
    await tester.pumpAndSettle();

    expect(currentMediaKey, '0:1');
    // Delayed callback from Episode 1 must NOT overwrite Episode 2 progress.
    currentOnProgress!(
      '0:0',
      const Duration(minutes: 2, seconds: 5),
      const Duration(minutes: 10),
    );

    final afterSwitch = history.find('picacg', 'v01-check')!;
    expect(afterSwitch.episodeIndex, 1);
    expect(afterSwitch.episodeName, '第2集');
    expect(afterSwitch.positionMs, 0);
  });

  testWidgets('VideoPlayerPage never starts player if initial PicACG URI is rejected (B-01)', (
    tester,
  ) async {
    var builderCalled = false;
    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerPage(
          videoId: 'b01-check',
          sourceKey: 'picacg',
          remoteUriChecker: (_) async => false,
          macCmsLoader: (_) async => Res(
            UnifiedVideoDetail(
              source: VideoSourceType.picacg,
              id: 'b01-check',
              title: 'B01 Blocked',
              description: '',
              coverUrl: '',
              lines: <VideoPlayLine>[
                VideoPlayLine(
                  name: 'main',
                  episodes: const <VideoPlayEpisode>[
                    VideoPlayEpisode(
                      name: '第1集',
                      url: 'https://blocked.example/video.m3u8',
                      index: 0,
                    ),
                  ],
                ),
              ],
            ),
          ),
          directPlayerBuilder: (_, __, ___) {
            builderCalled = true;
            return const Text('unexpected-player');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(builderCalled, isFalse);
    expect(find.text('播放地址安全校验未通过或域名解析失败'), findsWidgets);
  });

  testWidgets('VideoPlayerPage skips mismatched episode counts and blocked lines to reach valid line C (B-03, B-05)', (
    tester,
  ) async {
    final seenSources = <String>[];
    VoidCallback? triggerFailure;

    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerPage(
          videoId: 'b03-b05-check',
          sourceKey: 'picacg',
          initialLineIndex: 0,
          initialEpisodeIndex: 1,
          remoteUriChecker: (uri) async => !uri.host.contains('blocked'),
          macCmsLoader: (_) async => Res(
            UnifiedVideoDetail(
              source: VideoSourceType.picacg,
              id: 'b03-b05-check',
              title: 'B03 B05 Test',
              description: '',
              coverUrl: '',
              lines: <VideoPlayLine>[
                VideoPlayLine(
                  name: 'LineA',
                  episodes: const <VideoPlayEpisode>[
                    VideoPlayEpisode(name: '第1集', url: 'https://a.example/1.m3u8', index: 0),
                    VideoPlayEpisode(name: '第2集', url: 'https://a.example/2.m3u8', index: 1),
                  ],
                ),
                VideoPlayLine(
                  name: 'LineB_Short',
                  episodes: const <VideoPlayEpisode>[
                    VideoPlayEpisode(name: '第1集', url: 'https://b.example/1.m3u8', index: 0),
                  ],
                ),
                VideoPlayLine(
                  name: 'LineC_Blocked',
                  episodes: const <VideoPlayEpisode>[
                    VideoPlayEpisode(name: '第1集', url: 'https://blocked.example/1.m3u8', index: 0),
                    VideoPlayEpisode(name: '第2集', url: 'https://blocked.example/2.m3u8', index: 1),
                  ],
                ),
                VideoPlayLine(
                  name: 'LineD_Valid',
                  episodes: const <VideoPlayEpisode>[
                    VideoPlayEpisode(name: '第1集', url: 'https://d.example/1.m3u8', index: 0),
                    VideoPlayEpisode(name: '第2集', url: 'https://d.example/2.m3u8', index: 1),
                  ],
                ),
              ],
            ),
          ),
          directPlayerBuilder: (_, source, onFailure) {
            seenSources.add(source);
            triggerFailure = onFailure;
            return Text('player:$source');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(seenSources, <String>['https://a.example/2.m3u8']);

    triggerFailure!();
    await tester.pumpAndSettle();

    expect(seenSources.last, 'https://d.example/2.m3u8');
    expect(seenSources, isNot(contains('https://b.example/1.m3u8')));
    expect(seenSources, isNot(contains('https://blocked.example/2.m3u8')));
  });

  testWidgets('VideoPlayerPage resets saved position when historical episode was removed (B-06)', (
    tester,
  ) async {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    JoyDatabase.migrateCore(db);
    final history = VideoHistoryHelper(db);
    history.upsert(
      const VideoHistoryRecord(
        sourceKey: 'picacg',
        videoId: 'b06-check',
        title: 'B06 Removed Ep',
        lineIndex: 0,
        episodeIndex: 2,
        episodeName: '第3集',
        positionMs: 120000,
        durationMs: 240000,
        updatedAt: 1000,
      ),
    );

    Duration? receivedInitialPosition;
    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerPage(
          videoId: 'b06-check',
          sourceKey: 'picacg',
          historyHelper: history,
          remoteUriChecker: (_) async => true,
          macCmsLoader: (_) async => Res(
            UnifiedVideoDetail(
              source: VideoSourceType.picacg,
              id: 'b06-check',
              title: 'B06 Removed Ep',
              description: '',
              coverUrl: '',
              lines: <VideoPlayLine>[
                VideoPlayLine(
                  name: 'main',
                  episodes: const <VideoPlayEpisode>[
                    VideoPlayEpisode(name: '第1集', url: 'https://cdn.example/1.m3u8', index: 0),
                    VideoPlayEpisode(name: '第2集', url: 'https://cdn.example/2.m3u8', index: 1),
                  ],
                ),
              ],
            ),
          ),
          mediaKitBuilder: (_, __, ___, initialPos, ____, _____, ______) {
            receivedInitialPosition = initialPos;
            return const Text('mk');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(receivedInitialPosition, Duration.zero);
    final saved = history.find('picacg', 'b06-check')!;
    expect(saved.episodeIndex, 2);
    expect(saved.episodeName, '第3集');
    expect(saved.positionMs, 120000);
  });

  testWidgets('VideoPlayerPage skips line whose episode at same index has different name (B-05)', (
    tester,
  ) async {
    final seenSources = <String>[];
    VoidCallback? triggerFailure;

    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerPage(
          videoId: 'b05-reordered-skip',
          sourceKey: 'picacg',
          initialLineIndex: 0,
          initialEpisodeIndex: 1,
          remoteUriChecker: (_) async => true,
          macCmsLoader: (_) async => Res(
            UnifiedVideoDetail(
              source: VideoSourceType.picacg,
              id: 'b05-reordered-skip',
              title: 'B05 Strict Episode Match',
              description: '',
              coverUrl: '',
              lines: <VideoPlayLine>[
                VideoPlayLine(
                  name: 'LineA',
                  episodes: const <VideoPlayEpisode>[
                    VideoPlayEpisode(name: '第1集', url: 'https://a.example/1.m3u8', index: 0),
                    VideoPlayEpisode(name: '第2集', url: 'https://a.example/2.m3u8', index: 1),
                    VideoPlayEpisode(name: '第3集', url: 'https://a.example/3.m3u8', index: 2),
                  ],
                ),
                VideoPlayLine(
                  name: 'LineB_MissingEp2',
                  episodes: const <VideoPlayEpisode>[
                    VideoPlayEpisode(name: '第1集', url: 'https://b.example/1.m3u8', index: 0),
                    VideoPlayEpisode(name: '第3集', url: 'https://b.example/3.m3u8', index: 1),
                  ],
                ),
                VideoPlayLine(
                  name: 'LineC_HasEp2',
                  episodes: const <VideoPlayEpisode>[
                    VideoPlayEpisode(name: '第2集', url: 'https://c.example/2.m3u8', index: 0),
                  ],
                ),
              ],
            ),
          ),
          directPlayerBuilder: (_, source, onFailure) {
            seenSources.add(source);
            triggerFailure = onFailure;
            return Text('player:$source');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(seenSources, <String>['https://a.example/2.m3u8']);

    triggerFailure!();
    await tester.pumpAndSettle();

    expect(seenSources.last, 'https://c.example/2.m3u8');
    expect(seenSources, isNot(contains('https://b.example/3.m3u8')));
  });

  testWidgets('VideoPlayerPage manual line switch matches episode by name and prompts when missing (B-05)', (
    tester,
  ) async {
    final seenCalls = <({String source, Duration initialPos})>[];
    void Function(String mediaKey, Duration position, Duration duration)? reportProgress;

    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerPage(
          videoId: 'b05-manual-switch',
          sourceKey: 'picacg',
          initialLineIndex: 0,
          initialEpisodeIndex: 1,
          remoteUriChecker: (_) async => true,
          macCmsLoader: (_) async => Res(
            UnifiedVideoDetail(
              source: VideoSourceType.picacg,
              id: 'b05-manual-switch',
              title: 'B05 Manual Line Switch',
              description: '',
              coverUrl: '',
              lines: <VideoPlayLine>[
                VideoPlayLine(
                  name: 'LineA',
                  episodes: const <VideoPlayEpisode>[
                    VideoPlayEpisode(name: '第1集', url: 'https://a.example/1.m3u8', index: 0),
                    VideoPlayEpisode(name: '第2集', url: 'https://a.example/2.m3u8', index: 1),
                  ],
                ),
                VideoPlayLine(
                  name: 'LineB_Swapped',
                  episodes: const <VideoPlayEpisode>[
                    VideoPlayEpisode(name: '第2集', url: 'https://b.example/2.m3u8', index: 0),
                    VideoPlayEpisode(name: '第1集', url: 'https://b.example/1.m3u8', index: 1),
                  ],
                ),
                VideoPlayLine(
                  name: 'LineC_NoEp2',
                  episodes: const <VideoPlayEpisode>[
                    VideoPlayEpisode(name: '第1集', url: 'https://c.example/1.m3u8', index: 0),
                    VideoPlayEpisode(name: '第3集', url: 'https://c.example/3.m3u8', index: 1),
                  ],
                ),
              ],
            ),
          ),
          mediaKitBuilder: (
            _,
            source,
            mediaKey,
            initialPos,
            onProgress,
            __,
            ___,
          ) {
            seenCalls.add((source: source, initialPos: initialPos));
            reportProgress = onProgress;
            return Text('mk:$source:$mediaKey');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(seenCalls.last.source, 'https://a.example/2.m3u8');

    reportProgress!(
      '0:1',
      const Duration(seconds: 75),
      const Duration(minutes: 5),
    );
    await tester.tap(find.byKey(const ValueKey<String>('video-line-1')));
    await tester.pumpAndSettle();

    expect(seenCalls.last.source, 'https://b.example/2.m3u8');
    expect(seenCalls.last.initialPos, const Duration(seconds: 75));

    await tester.tap(find.byKey(const ValueKey<String>('video-line-2')));
    await tester.pumpAndSettle();

    // Does not silently switch to LineC 第1集/第3集; shows episode picker sheet instead.
    expect(seenCalls.last.source, 'https://b.example/2.m3u8');
    expect(find.textContaining('未找到「第2集」'), findsOneWidget);
  });

  testWidgets('VideoPlayerPage resumes by episode name across reordered episode lists (B-06)', (
    tester,
  ) async {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    JoyDatabase.migrateCore(db);
    final history = VideoHistoryHelper(db);
    history.upsert(
      const VideoHistoryRecord(
        sourceKey: 'picacg',
        videoId: 'b06-reordered',
        title: 'B06 Reordered',
        lineIndex: 0,
        episodeIndex: 1,
        episodeName: '第2集',
        positionMs: 120000,
        durationMs: 240000,
        updatedAt: 1000,
      ),
    );

    String? receivedSource;
    Duration? receivedInitialPosition;
    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerPage(
          videoId: 'b06-reordered',
          sourceKey: 'picacg',
          historyHelper: history,
          remoteUriChecker: (_) async => true,
          macCmsLoader: (_) async => Res(
            UnifiedVideoDetail(
              source: VideoSourceType.picacg,
              id: 'b06-reordered',
              title: 'B06 Reordered',
              description: '',
              coverUrl: '',
              lines: <VideoPlayLine>[
                VideoPlayLine(
                  name: 'main',
                  episodes: const <VideoPlayEpisode>[
                    VideoPlayEpisode(name: '第2集', url: 'https://cdn.example/2.m3u8', index: 0),
                    VideoPlayEpisode(name: '第1集', url: 'https://cdn.example/1.m3u8', index: 1),
                  ],
                ),
              ],
            ),
          ),
          mediaKitBuilder: (_, source, __, initialPos, ___, ____, _____) {
            receivedSource = source;
            receivedInitialPosition = initialPos;
            return const Text('mk');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(receivedSource, 'https://cdn.example/2.m3u8');
    expect(receivedInitialPosition, const Duration(milliseconds: 120000));
  });

  testWidgets('VideoPlayerPage preserves playback position and history on automatic same-episode line failover', (
    tester,
  ) async {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    JoyDatabase.migrateCore(db);
    final history = VideoHistoryHelper(db);

    final seenCalls = <({String source, Duration initialPos})>[];
    void Function(String mediaKey, Duration position, Duration duration)? reportProgress;
    VoidCallback? triggerFailure;

    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerPage(
          videoId: 'failover-pos-keep',
          sourceKey: 'picacg',
          historyHelper: history,
          remoteUriChecker: (_) async => true,
          macCmsLoader: (_) async => Res(
            UnifiedVideoDetail(
              source: VideoSourceType.picacg,
              id: 'failover-pos-keep',
              title: 'Failover Pos Keep',
              description: '',
              coverUrl: '',
              lines: <VideoPlayLine>[
                VideoPlayLine(
                  name: 'LineA',
                  episodes: const <VideoPlayEpisode>[
                    VideoPlayEpisode(name: '第1集', url: 'https://a.example/1.m3u8', index: 0),
                  ],
                ),
                VideoPlayLine(
                  name: 'LineB',
                  episodes: const <VideoPlayEpisode>[
                    VideoPlayEpisode(name: '第1集', url: 'https://b.example/1.m3u8', index: 0),
                  ],
                ),
              ],
            ),
          ),
          mediaKitBuilder: (
            _,
            source,
            __,
            initialPos,
            onProgress,
            ___,
            onFailure,
          ) {
            seenCalls.add((source: source, initialPos: initialPos));
            reportProgress = onProgress;
            triggerFailure = onFailure;
            return Text('mk:$source');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(seenCalls.last.source, 'https://a.example/1.m3u8');

    reportProgress!(
      '0:0',
      const Duration(minutes: 2),
      const Duration(minutes: 10),
    );
    triggerFailure!();
    await tester.pumpAndSettle();

    expect(seenCalls.last.source, 'https://b.example/1.m3u8');
    expect(seenCalls.last.initialPos, const Duration(minutes: 2));
    final saved = history.find('picacg', 'failover-pos-keep')!;
    expect(saved.lineIndex, 1);
    expect(saved.episodeIndex, 0);
    expect(saved.positionMs, 120000);
  });

  testWidgets('VideoPlayerPage preserves exact player State identity across fullscreen transitions (B-02)', (
    tester,
  ) async {
    final createdStates = <State<StatefulWidget>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerPage(
          videoId: 'b02-check',
          sourceKey: 'picacg',
          remoteUriChecker: (_) async => true,
          restoreOrientations: const <DeviceOrientation>[DeviceOrientation.portraitUp],
          macCmsLoader: (_) async => Res(
            UnifiedVideoDetail(
              source: VideoSourceType.picacg,
              id: 'b02-check',
              title: 'B02 Fullscreen',
              description: '',
              coverUrl: '',
              lines: <VideoPlayLine>[
                VideoPlayLine(
                  name: 'main',
                  episodes: const <VideoPlayEpisode>[
                    VideoPlayEpisode(name: '第1集', url: 'https://cdn.example/1.m3u8', index: 0),
                  ],
                ),
              ],
            ),
          ),
          mediaKitBuilder: (_, __, ___, ____, _____, onToggleFullscreen, ______) =>
              _StatefulProbePlayer(
                onCreate: createdStates.add,
                onToggleFullscreen: onToggleFullscreen,
              ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(createdStates, hasLength(1));

    await tester.tap(find.byKey(const Key('probe-fullscreen-btn')));
    await tester.pumpAndSettle();
    expect(createdStates, hasLength(1));

    await tester.tap(find.byKey(const Key('probe-fullscreen-btn')));
    await tester.pumpAndSettle();
    expect(createdStates, hasLength(1));
  });

  testWidgets('VideoPlayerPage skips auto-numbered bare-URL lines on failover and prompts on manual switch (B-05 补充)', (
    tester,
  ) async {
    final parsedLines = parseMacCmsPlayLines(
      playFrom: r'LineA$$$LineB_MissingEp2$$$LineC_Named',
      playUrl:
          r'https://a.example/1.m3u8#https://a.example/2.m3u8#https://a.example/3.m3u8'
          r'$$$https://b.example/1.m3u8#https://b.example/3.m3u8'
          r'$$$第1集$https://c.example/1.m3u8#第2集$https://c.example/2.m3u8',
    );
    expect(parsedLines[0].episodes[1].hasExplicitName, isFalse);

    final seenSources = <String>[];
    VoidCallback? triggerFailure;
    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerPage(
          videoId: 'b05-bare-url',
          sourceKey: 'picacg',
          initialLineIndex: 0,
          initialEpisodeIndex: 1,
          remoteUriChecker: (_) async => true,
          macCmsLoader: (_) async => Res(
            UnifiedVideoDetail(
              source: VideoSourceType.picacg,
              id: 'b05-bare-url',
              title: 'B05 Bare URLs',
              description: '',
              coverUrl: '',
              lines: parsedLines,
            ),
          ),
          directPlayerBuilder: (_, source, onFailure) {
            seenSources.add(source);
            triggerFailure = onFailure;
            return Text('player:$source');
          },
          directHlsWebViewBuilder: (_, source, __) => Text('hls-web:$source'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(seenSources, <String>['https://a.example/2.m3u8']);

    // Manual switch to LineB (which only has auto-numbered 第2集 at index 1) should prompt instead of jumping.
    await tester.tap(find.byKey(const ValueKey<String>('video-line-1')));
    await tester.pumpAndSettle();
    expect(find.textContaining('未找到「第2集」'), findsOneWidget);
    expect(seenSources, <String>['https://a.example/2.m3u8']);

    // Close picker sheet before testing automatic failover on native failure.
    Navigator.of(tester.element(find.textContaining('未找到「第2集」'))).pop();
    await tester.pumpAndSettle();

    // Auto failover cannot match anonymous episode identity, so it falls through to WebView without playing LineB or LineC.
    triggerFailure!();
    await tester.pumpAndSettle();
    expect(seenSources, <String>['https://a.example/2.m3u8']);
    expect(seenSources, isNot(contains('https://b.example/3.m3u8')));
    expect(find.text('hls-web:https://a.example/2.m3u8'), findsOneWidget);
  });

  testWidgets('VideoPlayerPage manual line switch reads live position after async URI validation (V-03)', (
    tester,
  ) async {
    final allowCheck = Completer<bool>();
    final seenCalls = <({String source, Duration initialPos})>[];
    void Function(String mediaKey, Duration position, Duration duration)?
        reportProgress;

    await tester.pumpWidget(
      MaterialApp(
        home: VideoPlayerPage(
          videoId: 'v03-live-pos',
          sourceKey: 'picacg',
          initialLineIndex: 0,
          initialEpisodeIndex: 0,
          remoteUriChecker: (uri) {
            if (uri.host == 'b.example') return allowCheck.future;
            return Future<bool>.value(true);
          },
          macCmsLoader: (_) async => Res(
            UnifiedVideoDetail(
              source: VideoSourceType.picacg,
              id: 'v03-live-pos',
              title: 'V03 Live Position',
              description: '',
              coverUrl: '',
              lines: <VideoPlayLine>[
                VideoPlayLine(
                  name: 'LineA',
                  episodes: const <VideoPlayEpisode>[
                    VideoPlayEpisode(
                      name: '第1集',
                      url: 'https://a.example/1.m3u8',
                      index: 0,
                    ),
                  ],
                ),
                VideoPlayLine(
                  name: 'LineB',
                  episodes: const <VideoPlayEpisode>[
                    VideoPlayEpisode(
                      name: '第1集',
                      url: 'https://b.example/1.m3u8',
                      index: 0,
                    ),
                  ],
                ),
              ],
            ),
          ),
          mediaKitBuilder: (
            _,
            source,
            mediaKey,
            initialPos,
            onProgress,
            __,
            ___,
          ) {
            seenCalls.add((source: source, initialPos: initialPos));
            reportProgress = onProgress;
            return Text('mk:$source');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(seenCalls.last.source, 'https://a.example/1.m3u8');

    // Progress is at 30s when user requests switching to LineB.
    reportProgress!(
      '0:0',
      const Duration(seconds: 30),
      const Duration(minutes: 5),
    );
    await tester.tap(find.byKey(const ValueKey<String>('video-line-1')));
    await tester.pump();

    // While URI validation is still pending, LineA continues playing to 50s.
    reportProgress!(
      '0:0',
      const Duration(seconds: 50),
      const Duration(minutes: 5),
    );
    allowCheck.complete(true);
    await tester.pumpAndSettle();

    expect(seenCalls.last.source, 'https://b.example/1.m3u8');
    expect(seenCalls.last.initialPos, const Duration(seconds: 50));
  });

  testWidgets('VideoPlayerPage preserves exact episode across line swaps and guards ambiguous legacy rows (B-06 线路换序回归)', (
    tester,
  ) async {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);
    JoyDatabase.migrateCore(db);
    final history = VideoHistoryHelper(db);

    final bareLine = parseMacCmsPlayLines(
      playFrom: r'LineA_Bare',
      playUrl: r'https://a.example/1.m3u8#https://a.example/2.m3u8',
    ).single;
    final explicitLine = parseMacCmsPlayLines(
      playFrom: r'LineB_Explicit',
      playUrl: r'第1集$https://b.example/1.m3u8#第2集$https://b.example/2.m3u8',
    ).single;
    expect(bareLine.episodes[1].hasExplicitName, isFalse);
    expect(explicitLine.episodes[1].hasExplicitName, isTrue);

    Future<({String? source, Duration? initialPos, void Function(String, Duration, Duration)? onProgress})>
    pumpWith({
      required String videoId,
      required List<VideoPlayLine> lines,
    }) async {
      String? resumedSource;
      Duration? resumedPosition;
      void Function(String mediaKey, Duration position, Duration duration)?
          reportProgress;
      await tester.pumpWidget(
        MaterialApp(
          home: VideoPlayerPage(
            videoId: videoId,
            sourceKey: 'picacg',
            historyHelper: history,
            remoteUriChecker: (_) async => true,
            macCmsLoader: (_) async => Res(
              UnifiedVideoDetail(
                source: VideoSourceType.picacg,
                id: videoId,
                title: 'B06 Mixed Lines Swap',
                description: '',
                coverUrl: '',
                lines: lines,
              ),
            ),
            mediaKitBuilder: (
              _,
              source,
              __,
              initialPos,
              onProgress,
              ___,
              ____,
            ) {
              resumedSource = source;
              resumedPosition = initialPos;
              reportProgress = onProgress;
              return Text('mk:$source');
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      return (
        source: resumedSource,
        initialPos: resumedPosition,
        onProgress: reportProgress,
      );
    }

    // Scenario 1 & 3: Watch bare-URL LineA at index 0 -> reload same order AND swapped order [LineB, LineA].
    var run = await pumpWith(
      videoId: 'b06-bare-swap',
      lines: <VideoPlayLine>[bareLine, explicitLine],
    );
    await tester.tap(find.text('第2集').first);
    await tester.pumpAndSettle();
    run.onProgress!(
      '0:1',
      const Duration(minutes: 2),
      const Duration(minutes: 5),
    );
    final savedBare = history.find('picacg', 'b06-bare-swap')!;
    expect(savedBare.episodeName, '');
    expect(savedBare.episodeNameExplicit, isFalse);
    expect(savedBare.lineName, 'LineA_Bare');
    expect(savedBare.episodeUrl, 'https://a.example/2.m3u8');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    run = await pumpWith(
      videoId: 'b06-bare-swap',
      lines: <VideoPlayLine>[explicitLine, bareLine],
    );
    expect(run.source, 'https://a.example/2.m3u8');
    expect(run.initialPos, const Duration(minutes: 2));

    // Scenario 2: Watch explicit LineB at index 0 -> upstream swaps [LineA_Bare, LineB_Explicit] -> still resumes LineB!
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    run = await pumpWith(
      videoId: 'b06-explicit-swap',
      lines: <VideoPlayLine>[explicitLine, bareLine],
    );
    await tester.tap(find.text('第2集').first);
    await tester.pumpAndSettle();
    run.onProgress!(
      '0:1',
      const Duration(minutes: 2),
      const Duration(minutes: 5),
    );
    final savedExplicit = history.find('picacg', 'b06-explicit-swap')!;
    expect(savedExplicit.episodeNameExplicit, isTrue);
    expect(savedExplicit.episodeName, '第2集');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    run = await pumpWith(
      videoId: 'b06-explicit-swap',
      lines: <VideoPlayLine>[bareLine, explicitLine],
    );
    expect(run.source, 'https://b.example/2.m3u8');
    expect(run.initialPos, const Duration(minutes: 2));

    // Scenario 4: Ambiguous legacy record (no URL, no lineName, episodeNameExplicit == null) avoids misapplying 2m.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    history.upsert(
      const VideoHistoryRecord(
        sourceKey: 'picacg',
        videoId: 'b06-legacy-ambiguous',
        title: 'Legacy Ambiguous',
        lineIndex: 0,
        episodeIndex: 1,
        episodeName: '第2集',
        positionMs: 120000,
        durationMs: 240000,
        updatedAt: 1000,
      ),
    );
    run = await pumpWith(
      videoId: 'b06-legacy-ambiguous',
      lines: <VideoPlayLine>[bareLine, explicitLine],
    );
    expect(run.source, 'https://a.example/2.m3u8');
    expect(run.initialPos, Duration.zero);
    expect(history.find('picacg', 'b06-legacy-ambiguous')!.positionMs, 120000);
  });
}

class _StatefulProbePlayer extends StatefulWidget {
  const _StatefulProbePlayer({
    required this.onCreate,
    required this.onToggleFullscreen,
  });

  final ValueChanged<State<StatefulWidget>> onCreate;
  final VoidCallback onToggleFullscreen;

  @override
  State<_StatefulProbePlayer> createState() => _StatefulProbePlayerState();
}

class _StatefulProbePlayerState extends State<_StatefulProbePlayer> {
  @override
  void initState() {
    super.initState();
    widget.onCreate(this);
  }

  @override
  Widget build(BuildContext context) => ElevatedButton(
    key: const Key('probe-fullscreen-btn'),
    onPressed: widget.onToggleFullscreen,
    child: const Text('toggle'),
  );
}
