import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:joycomic/comic_source/built_in/native_adapters.dart';
import 'package:joycomic/comic_source/built_in/picacg.dart';
import 'package:joycomic/comic_source/comic_source.dart';
import 'package:joycomic/comic_source/domain_discovery.dart';
import 'package:joycomic/comic_source/source_adapter.dart';
import 'package:joycomic/comic_source/source_speed_test.dart';
import 'package:joycomic/network/base_comic.dart';
import 'package:joycomic/network/doh_resolver.dart';
import 'package:joycomic/network/jm/jm_headers.dart';
import 'package:joycomic/network/picacg/picacg_media.dart';
import 'package:joycomic/network/picacg/picacg_network.dart';
import 'package:joycomic/network/res.dart';
import 'package:joycomic/network/source_state.dart';
import 'package:joycomic/views/common/source_content_models.dart';
import 'package:joycomic/views/common/widgets/comic_cover.dart';
import 'package:joycomic/views/home/home_page.dart';
import 'package:joycomic/views/reader/utils/reader_image_provider.dart';
import 'package:joycomic/views/settings/source_settings_page.dart';
import 'package:pointycastle/api.dart';
import 'package:pointycastle/block/aes.dart';
import 'package:pointycastle/block/modes/ecb.dart';

String _encryptAes256EcbBase64(String plaintext, String secretKey) {
  final raw = utf8.encode(plaintext);
  final padLen = 16 - (raw.length % 16);
  final padded = Uint8List(raw.length + padLen)
    ..setAll(0, raw)
    ..fillRange(raw.length, raw.length + padLen, padLen);
  final keyHex = md5.convert(utf8.encode(secretKey)).toString();
  final cipher = ECBBlockCipher(AESEngine())
    ..init(true, KeyParameter(Uint8List.fromList(utf8.encode(keyHex))));
  final out = Uint8List(padded.length);
  for (var i = 0; i < padded.length; i += 16) {
    cipher.processBlock(padded, i, out, i);
  }
  return base64Encode(out);
}

void main() {
  setUp(() {
    picacgPreferredMediaDomain = 'go2778';
    SourceDomainRegistry.instance.apiHealth('picacg').clear();
    SourceDomainRegistry.instance.apiHealth('jm').clear();
  });

  test('DomainDnsResolver enforces hint->doh->system->builtin priority and polluted IP filtering', () async {
    final resolver = DomainDnsResolver(
      builtinIpv4: const <String, List<String>>{
        'blocked.example': <String>['10.0.0.99'],
      },
      builtinIpv6: const <String, List<String>>{
        'blocked.example': <String>['2606:4700::1'],
      },
      dohFetcher: (provider, host, {recordType = 'A'}) async =>
          provider.name == '1.1.1.1' ? <String>['1.1.1.2', '10.0.0.1'] : const <String>[],
      systemLookup: (host) async => <InternetAddress>[
        InternetAddress('10.0.0.1'), // poisoned
        InternetAddress('198.51.100.5'),
      ],
    );

    final updated = resolver.ingestSmartDnsPayload(<String, dynamic>{
      'code': 200,
      'data': <String, dynamic>{
        'lines': <String, dynamic>{
          'blocked.example': <String, dynamic>{
            'status': 'ok',
            'ips': <String>['10.0.0.1', '203.0.113.10'],
            'pollutedIps': <String>['10.0.0.1'],
          },
        },
      },
    });
    expect(updated, 1);

    final result = await resolver.resolve('blocked.example');
    expect(result.ips, <String>[
      '203.0.113.10', // hint (polluted 10.0.0.1 stripped)
      '1.1.1.2',      // DoH (polluted 10.0.0.1 stripped)
      '198.51.100.5', // system (polluted 10.0.0.1 stripped)
      '10.0.0.99',    // builtin IPv4 (IPv6 excluded when allowIpv6 is false)
    ]);

    resolver.markIpFailed('blocked.example', '203.0.113.10');
    expect(resolver.peekPreferredIp('blocked.example'), '1.1.1.2');
  });

  test('DifferentialBlockChecker distinguishes domain block from network down', () async {
    final domainBlockedChecker = DifferentialBlockChecker(
      controlUrls: const <String>['https://ctrl.example/trace'],
      probe: (url) async => url.contains('ctrl.example')
          ? (ok: true, latencyMs: 40, error: null)
          : (ok: false, latencyMs: null, error: 'TLS RST'),
    );
    final blockedResult = await domainBlockedChecker.check('https://target.example');
    expect(blockedResult.status, BlockCheckStatus.domainBlocked);
    expect(blockedResult.controlLatencyMs, 40);

    final offlineChecker = DifferentialBlockChecker(
      controlUrls: const <String>['https://ctrl.example/trace'],
      probe: (_) async => (ok: false, latencyMs: null, error: 'socket closed'),
    );
    final offlineResult = await offlineChecker.check('https://target.example');
    expect(offlineResult.status, BlockCheckStatus.networkDown);
  });

  test('EncryptedBootstrapDiscovery decrypts AES-256-ECB routes and merges into registry', () async {
    final cipherB64 = _encryptAes256EcbBase64(
      jsonEncode(<String, dynamic>{
        'Setting': <String>['www.dynamic-route1.club'],
        'Server': <String>['www.dynamic-route1.club', 'www.dynamic-route2.me'],
        'jm3_Server': <List<String>>[
          <String>['www.dynamic-route3.net', '线路'],
        ],
      }),
      domainSecretString,
    );
    final encrypted = '\ufeff$cipherB64';
    final discovery = EncryptedBootstrapDiscovery(
      fetcher: (_) async => encrypted,
    );

    final discovered = await discovery.discover(
      sourceKey: 'jm',
      urls: const <String>['https://bootstrap.example/newsvr-2025.txt'],
      keySecret: domainSecretString,
      forceRefresh: true,
    );
    expect(discovered, <String>[
      'https://www.dynamic-route1.club',
      'https://www.dynamic-route2.me',
      'https://www.dynamic-route3.net',
    ]);

    const jmAdapter = JmSourceAdapter();
    expect(
      jmAdapter.endpointCandidates.map((e) => e.url),
      containsAll(<String>[
        'https://www.dynamic-route1.club',
        'https://www.dynamic-route2.me',
        'https://www.dynamic-route3.net',
      ]),
    );
  });

  test('PicacgSourceAdapter API probes include accept header and GET method', () {
    const adapter = PicacgSourceAdapter();
    final apiCandidates = adapter.endpointCandidates
        .where((c) => c.kind == EndpointKind.api)
        .toList();
    expect(apiCandidates, hasLength(7));
    for (final c in apiCandidates) {
      expect(c.probeMethod, 'GET');
      expect(c.probePath, '/init');
      expect(c.headers['accept'], 'application/vnd.picacomic.com.v1+json');
    }
  });

  test('Picacg exposes all 7 routes, fails over automatically, and generates 7-domain media fallbacks', () async {
    expect(picacgApiHosts.keys, containsAll(<String>[
      'go2778',
      'picacomic',
      'part26_art',
      'part26_click',
      'part26_help',
      'part26_sbs',
      'part26_top',
    ]));

    picacgPreferredMediaDomain = 'part26_art';
    const rawMedia = 'https://storage1.picacomic.com/static/picacomic/cover.jpg';
    final primary = normalizePicacgMediaUrl(rawMedia);
    expect(primary, 'https://storage1.part26.art/static/picacomic/cover.jpg');
    final fallbacks = picacgMediaFallbackUrls(rawMedia, excludeUrl: primary);
    expect(fallbacks, hasLength(6));
    expect(fallbacks, contains('https://storage1.go2778.com/static/picacomic/cover.jpg'));
    expect(fallbacks, contains('https://storage1.part26.top/static/picacomic/cover.jpg'));

    final attemptedHosts = <String>[];
    final state = _FakePicacgState('https://picaapi.go2778.com');
    final network = PicacgNetwork(
      dioFactory: (options) => Dio(options)
        ..httpClientAdapter = _FailoverAdapter((request) {
          attemptedHosts.add(request.uri.host);
          if (request.uri.host != 'picaapi.part26.top') {
            throw DioException(
              requestOptions: request,
              type: DioExceptionType.connectionTimeout,
              message: 'timeout',
            );
          }
          return ResponseBody.fromString(
            jsonEncode(<String, dynamic>{
              'code': 200,
              'message': 'success',
              'data': <String, dynamic>{'keywords': <String>['纯爱']},
            }),
            200,
            headers: <String, List<String>>{
              Headers.contentTypeHeader: <String>['application/json'],
            },
          );
        }),
    )..state = state;

    final res = await network.getHotTags();
    expect(res.error, isFalse);
    expect(res.data, <String>['纯爱']);
    expect(attemptedHosts, contains('picaapi.go2778.com'));
    expect(attemptedHosts.last, 'picaapi.part26.top');
    expect(state.apiBaseUrl, 'https://picaapi.part26.top');
    expect(network.endpointHealth.isCoolingDown('picaapi.go2778.com'), isTrue);
    expect(network.endpointHealth.hasKnownSuccess('picaapi.part26.top'), isTrue);
  });

  test('SourceSpeedTester triggers adapter discoverEndpoints and updates shared health', () async {
    var discoveredCalled = false;
    final adapter = _DiscoverableAdapter(onDiscover: () async {
      discoveredCalled = true;
    });
    final tester = SourceSpeedTester(
      probe: (candidate) async => (
        reachable: candidate.url.contains('fast'),
        latencyMs: candidate.url.contains('fast') ? 45 : null,
        statusCode: candidate.url.contains('fast') ? 200 : null,
        error: candidate.url.contains('fast') ? null : 'timeout',
      ),
    );

    final report = await tester.testSource(adapter, runDiscovery: true);
    expect(discoveredCalled, isTrue);
    expect(report.fastestApi?.candidate.url, 'https://fast.example');
    expect(
      SourceDomainRegistry.instance
          .apiHealth('custom_test')
          .hasKnownSuccess('https://fast.example'),
      isTrue,
    );
    expect(
      SourceDomainRegistry.instance
          .apiHealth('custom_test')
          .isCoolingDown('https://dead.example'),
      isTrue,
    );
  });

  testWidgets('SourceSettingsPage lists and selects all 7 PicACG routes', (tester) async {
    final state = _FakePicacgState('https://picaapi.go2778.com');
    await tester.pumpWidget(
      MaterialApp(
        home: SourceSettingsPage(sourceKey: 'picacg', picacgState: state),
      ),
    );

    expect(find.text('API 接入线路（7 条）'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('part26.art 分流 2'),
      160,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('part26.art 分流 2'));
    await tester.pump();

    expect(state.apiBaseUrl, 'https://picaapi.part26.art');
    expect(
      find.byKey(const Key('pica-domain-selected-part26_art')),
      findsOneWidget,
    );

    await tester.scrollUntilVisible(
      find.byKey(const Key('pica-speed-test-button')),
      160,
      scrollable: find.byType(Scrollable).last,
    );
    expect(
      find.byKey(const Key('pica-speed-test-button')),
      findsOneWidget,
    );
  });

  test('attachResilientDns initiates TLS ClientHello (0x16 0x03) on HTTPS ports, never plaintext HTTP', () async {
    Future<List<int>> captureFirstBytes({required bool useBypass}) async {
      return HttpOverrides.runWithHttpOverrides(() async {
        final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final captured = Completer<List<int>>();
        final sub = server.listen((client) async {
          try {
            final chunk = await client.first;
            if (!captured.isCompleted) {
              captured.complete(chunk.take(4).toList());
            }
          } catch (_) {
            if (!captured.isCompleted) captured.complete(const <int>[]);
          } finally {
            await client.close();
          }
        });

        final resolver = DomainDnsResolver();
        if (useBypass) {
          resolver.setHints('bypass.example', ips: const <String>['127.0.0.1']);
        }
        final dio = Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 2),
            receiveTimeout: const Duration(seconds: 2),
          ),
        );
        attachResilientDns(dio, resolver: resolver);

        final targetHost = useBypass ? 'bypass.example' : '127.0.0.1';
        try {
          await dio.get<String>('https://$targetHost:${server.port}/ping');
        } catch (_) {
          // Expected because plain TCP ServerSocket doesn't speak TLS ServerHello.
        }
        final bytes = await captured.future.timeout(
          const Duration(seconds: 2),
          onTimeout: () => const <int>[],
        );
        dio.close(force: true);
        await sub.cancel();
        await server.close();
        return bytes;
      }, _RealHttpOverrides());
    }

    final directBytes = await captureFirstBytes(useBypass: false);
    expect(directBytes.length, greaterThanOrEqualTo(2));
    expect(directBytes[0], 0x16); // TLS Handshake record
    expect(directBytes[1], 0x03); // TLS major version 3.x

    final bypassBytes = await captureFirstBytes(useBypass: true);
    expect(bypassBytes.length, greaterThanOrEqualTo(2));
    expect(bypassBytes[0], 0x16);
    expect(bypassBytes[1], 0x03);
  });

  testWidgets('HomePage reloads automatically when background speed test switches active source endpoint', (
    tester,
  ) async {
    final prevSources = List<ComicSource>.of(ComicSource.sources);
    addTearDown(() {
      ComicSource.sources
        ..clear()
        ..addAll(prevSources);
    });

    var currentUrl = 'https://slow.example';
    final adapter = _SwitchableAdapter(onApply: (url) => currentUrl = url);
    final source = ComicSource.named(
      key: 'custom_test',
      name: 'TestSource',
      filePath: '',
      loadHomeSections: () async {
        if (currentUrl == 'https://slow.example') {
          return const Res<List<SourceContentSection>>.error('timeout');
        }
        return Res<List<SourceContentSection>>(<SourceContentSection>[
          SourceContentSection(
            key: 'rec',
            title: '推荐',
            comics: const <BaseComic>[_FakeComic()],
          ),
        ]);
      },
    )..data['apiBaseUrl'] = 'https://slow.example';
    ComicSource.sources
      ..clear()
      ..add(source);

    await tester.pumpWidget(const MaterialApp(home: HomePage()));
    await tester.pumpAndSettle();
    expect(find.text('内容加载失败'), findsOneWidget);

    final speedTester = SourceSpeedTester(
      probe: (candidate) async => (
        reachable: candidate.url == 'https://fast.example',
        latencyMs: candidate.url == 'https://fast.example' ? 25 : null,
        statusCode: candidate.url == 'https://fast.example' ? 200 : null,
        error: candidate.url == 'https://fast.example' ? null : 'timeout',
      ),
    );
    // Notify through the singleton instance HomePage observes.
    final prevLast = SourceSpeedTester.instance;
    await speedTester.testSource(adapter, liveSource: source, applyFastest: true);
    prevLast.latestReports['custom_test'] = speedTester.latestReports['custom_test']!;
    expect(source.data['apiBaseUrl'], 'https://fast.example');
    expect(currentUrl, 'https://fast.example');
    prevLast.markEndpointsUpdated(<String>{'custom_test'});
    await tester.pumpAndSettle();
    expect(find.text('内容加载失败'), findsNothing);
    expect(find.text('Test Comic Title'), findsOneWidget);
  });

  test('extractCoverHttpHeaders unwraps nested source loading configs cleanly', () {
    final nestedConfig = <String, dynamic>{
      'url': 'https://ehgt.org/t/123.jpg',
      'cacheKey': 'eh_cover|123',
      'fallbackUrls': <String>['https://exhentai.org/t/123.jpg'],
      'headers': <String, dynamic>{
        'Referer': 'https://e-hentai.org/',
        'User-Agent': 'CustomUA',
        'nested': <String, String>{'ignore': 'map'},
      },
    };
    final unwrapped = extractCoverHttpHeaders(nestedConfig);
    expect(unwrapped, <String, String>{
      'Referer': 'https://e-hentai.org/',
      'User-Agent': 'CustomUA',
    });

    final flatHeaders = extractCoverHttpHeaders(<String, dynamic>{
      'url': 'https://example.com/a.jpg',
      'Referer': 'https://hitomi.la/',
      'Accept': 'image/webp',
    });
    expect(flatHeaders, <String, String>{
      'Referer': 'https://hitomi.la/',
      'Accept': 'image/webp',
    });

    final provider = resolveCoverImageProvider(
      url: 'https://ehgt.org/t/123.jpg',
      configOrHeaders: nestedConfig,
    );
    expect(provider, isA<ReaderNetworkImageProvider>());
    final readerProvider = provider as ReaderNetworkImageProvider;
    expect(readerProvider.url, 'https://ehgt.org/t/123.jpg');
    expect(readerProvider.cacheKey, 'eh_cover|123');
    expect(readerProvider.fallbackUrls, <String>['https://exhentai.org/t/123.jpg']);
    expect(readerProvider.headers, <String, String>{
      'Referer': 'https://e-hentai.org/',
      'User-Agent': 'CustomUA',
    });
  });

  test('PicACG cover config and ReaderNetworkImageProvider keep cache key across mirror shifts', () {
    final picacg = buildPicacgSource();
    const rawCoverUrl = 'https://storage1.picacomic.com/static/abc123.jpg';
    final config = picacg.getThumbnailLoadingConfig!(rawCoverUrl);

    expect(config['cacheKey'], 'picacg_cover|/static/abc123.jpg');
    expect(config['headers'], picacgImageHeaders());
    final fallbacks = config['fallbackUrls'] as List<String>;
    expect(fallbacks.length, picacgRouteFamilies.length - 1);
    expect(fallbacks.any((u) => u.contains('part26.art/static/abc123.jpg')), isTrue);

    final before = resolveCoverImageProvider(
      url: rawCoverUrl,
      configOrHeaders: config,
    ) as ReaderNetworkImageProvider;

    // Simulate reader switching preferred shared-media mirror while reading chapters.
    final sharedHealth = SourceDomainRegistry.instance.imageHealth('shared-media');
    sharedHealth.recordSuccess('https://storage1.part26.art/static/chapter_page.jpg');

    final after = resolveCoverImageProvider(
      url: 'https://storage1.part26.art/static/abc123.jpg',
      configOrHeaders: config,
    ) as ReaderNetworkImageProvider;

    expect(after.cacheKey, before.cacheKey);
    expect(after, equals(before));
    expect(after.hashCode, before.hashCode);
  });
}

class _RealHttpOverrides extends HttpOverrides {
  @override
  String findProxyFromEnvironment(Uri url, Map<String, String>? environment) =>
      'DIRECT';
}

class _FakeComic extends BaseComic {
  const _FakeComic();

  @override
  String get cover => '';

  @override
  String get description => '';

  @override
  String get id => 'c-1';

  @override
  String get subTitle => 'Tester';

  @override
  List<String> get tags => const <String>[];

  @override
  String get title => 'Test Comic Title';
}

class _SwitchableAdapter extends ComicSourceAdapter {
  _SwitchableAdapter({required this.onApply});
  final void Function(String url) onApply;

  @override
  SourceDescriptor get descriptor => const SourceDescriptor(
    key: 'custom_test',
    name: 'TestSource',
    version: '1.0.0',
    kind: SourceAdapterKind.rule,
  );

  @override
  List<SourceEndpointCandidate> get endpointCandidates =>
      const <SourceEndpointCandidate>[
        SourceEndpointCandidate(
          url: 'https://slow.example',
          label: 'Slow',
          kind: EndpointKind.api,
        ),
        SourceEndpointCandidate(
          url: 'https://fast.example',
          label: 'Fast',
          kind: EndpointKind.api,
        ),
      ];

  @override
  void applyFastestEndpoints(
    ComicSource source, {
    String? apiUrl,
    String? imageUrl,
  }) {
    if (apiUrl != null) {
      source.data['apiBaseUrl'] = apiUrl;
      onApply(apiUrl);
    }
  }

  @override
  ComicSource buildSource() =>
      ComicSource.named(key: 'custom_test', name: 'TestSource', filePath: '');
}

class _FailoverAdapter implements HttpClientAdapter {
  _FailoverAdapter(this._handler);
  final ResponseBody Function(RequestOptions options) _handler;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => _handler(options);
}

class _DiscoverableAdapter extends ComicSourceAdapter {
  _DiscoverableAdapter({required this.onDiscover});
  final Future<void> Function() onDiscover;

  @override
  SourceDescriptor get descriptor => const SourceDescriptor(
    key: 'custom_test',
    name: 'TestSource',
    version: '1.0.0',
    kind: SourceAdapterKind.rule,
  );

  @override
  Future<void> discoverEndpoints() => onDiscover();

  @override
  List<SourceEndpointCandidate> get endpointCandidates =>
      const <SourceEndpointCandidate>[
        SourceEndpointCandidate(
          url: 'https://dead.example',
          label: 'Dead',
          kind: EndpointKind.api,
        ),
        SourceEndpointCandidate(
          url: 'https://fast.example',
          label: 'Fast',
          kind: EndpointKind.api,
        ),
      ];

  @override
  ComicSource buildSource() =>
      ComicSource.named(key: 'custom_test', name: 'TestSource', filePath: '');
}

class _FakePicacgState implements PicacgState {
  _FakePicacgState(this.apiBaseUrl);

  @override
  String apiBaseUrl;

  @override
  String get channel => '3';

  @override
  String get imageQuality => 'original';

  @override
  String get token => 'valid-token';

  @override
  void setApiBaseUrl(String url) => apiBaseUrl = url;

  @override
  List<String>? getAccount() => null;

  @override
  Future<bool> reLogin() async => false;
}
