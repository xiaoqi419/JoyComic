import 'package:flutter_test/flutter_test.dart';
import 'package:joycomic/comic_source/built_in/native_adapters.dart';
import 'package:joycomic/comic_source/built_in/registrar.dart';
import 'package:joycomic/comic_source/comic_source.dart';
import 'package:joycomic/comic_source/source_registry.dart';
import 'package:joycomic/comic_source/source_speed_test.dart';
import 'package:joycomic/network/jm/jm_image.dart';
import 'package:joycomic/network/picacg/picacg_media.dart';

void main() {
  setUp(() {
    SourceRegistry.clearForTest();
    ComicSource.sources.clear();
    SourceSpeedTester.instance.latestReports.clear();
    picacgPreferredMediaDomain = 'go2778';
    jmBaseUrl = jmDefaultImageBaseUrl;
  });

  tearDown(() {
    SourceRegistry.clearForTest();
    ComicSource.sources.clear();
    SourceSpeedTester.instance.latestReports.clear();
    picacgPreferredMediaDomain = 'go2778';
    jmBaseUrl = jmDefaultImageBaseUrl;
  });

  test('classifyEndpointLatency maps smooth, normal, laggy, and unreachable tiers', () {
    expect(
      classifyEndpointLatency(120, reachable: true),
      EndpointQuality.smooth,
    );
    expect(
      classifyEndpointLatency(349, reachable: true),
      EndpointQuality.smooth,
    );
    expect(
      classifyEndpointLatency(350, reachable: true),
      EndpointQuality.normal,
    );
    expect(
      classifyEndpointLatency(900, reachable: true),
      EndpointQuality.normal,
    );
    expect(
      classifyEndpointLatency(901, reachable: true),
      EndpointQuality.laggy,
    );
    expect(
      classifyEndpointLatency(100, reachable: false),
      EndpointQuality.unreachable,
    );
    expect(
      classifyEndpointLatency(null, reachable: true),
      EndpointQuality.unreachable,
    );
  });

  test('PicACG and JM native adapters expose built-in and reverse-engineered candidates', () {
    const picacg = PicacgSourceAdapter();
    const jm = JmSourceAdapter();

    final picacgUrls = picacg.endpointCandidates.map((c) => c.url).toList();
    expect(
      picacgUrls,
      containsAll(<String>[
        'https://picaapi.go2778.com',
        'https://picaapi.picacomic.com',
        'https://storage1.go2778.com',
        'https://storage1.picacomic.com',
      ]),
    );

    final jmUrls = jm.endpointCandidates.map((c) => c.url).toList();
    expect(
      jmUrls,
      containsAll(<String>[
        'https://www.cdnutc.club',
        'https://www.cdnutc.cc',
        'https://cdn-msp2.jmapiproxy3.cc',
        'https://cdn-msp2.comic18j-fufi.com',
      ]),
    );
  });

  test('SourceSpeedTester selects fastest reachable API/image hosts and applies to adapters', () async {
    registerBuiltInSources();
    final jmSource = ComicSource.named(key: 'jm', name: '禁漫', filePath: '');
    final picacgSource = ComicSource.named(
      key: 'picacg',
      name: '哔咔',
      filePath: '',
    );

    final tester = SourceSpeedTester(
      probe: (candidate) async {
        final host = Uri.parse(candidate.url).host;
        return switch (host) {
          'www.cdnutc.cc' => (
            reachable: true,
            latencyMs: 95,
            statusCode: 200,
            error: null,
          ),
          'www.cdnutc.club' => (
            reachable: false,
            latencyMs: null,
            statusCode: null,
            error: 'timeout',
          ),
          'cdn-msp2.comic18j-fufi.com' => (
            reachable: true,
            latencyMs: 110,
            statusCode: 200,
            error: null,
          ),
          'picaapi.picacomic.com' => (
            reachable: true,
            latencyMs: 140,
            statusCode: 401,
            error: null,
          ),
          'picaapi.go2778.com' => (
            reachable: true,
            latencyMs: 420,
            statusCode: 200,
            error: null,
          ),
          'storage1.picacomic.com' => (
            reachable: true,
            latencyMs: 160,
            statusCode: 200,
            error: null,
          ),
          _ => (
            reachable: true,
            latencyMs: 650,
            statusCode: 200,
            error: null,
          ),
        };
      },
    );

    final jmReport = await tester.testSource(
      const JmSourceAdapter(),
      liveSource: jmSource,
      applyFastest: true,
    );
    expect(jmReport.fastestApi?.candidate.url, 'https://www.cdnutc.cc');
    expect(
      jmReport.fastestImage?.candidate.url,
      'https://cdn-msp2.comic18j-fufi.com',
    );
    expect(jmSource.data['apiBaseUrl'], 'https://www.cdnutc.cc');
    expect(jmSource.data['preferredDomain'], 'www.cdnutc.cc');
    expect(jmSource.data['imageBaseUrl'], 'https://cdn-msp2.comic18j-fufi.com');
    expect(jmBaseUrl, 'https://cdn-msp2.comic18j-fufi.com');

    final picacgReport = await tester.testSource(
      const PicacgSourceAdapter(),
      liveSource: picacgSource,
      applyFastest: true,
    );
    expect(
      picacgReport.fastestApi?.candidate.url,
      'https://picaapi.picacomic.com',
    );
    expect(
      picacgReport.fastestImage?.candidate.url,
      'https://storage1.picacomic.com',
    );
    expect(picacgSource.data['apiBaseUrl'], 'https://picaapi.picacomic.com');
    expect(picacgSource.data['preferredMediaDomain'], 'picacomic');
    expect(picacgPreferredMediaDomain, 'picacomic');
    expect(
      normalizePicacgMediaUrl('https://storage1.go2778.com/static/a.jpg'),
      'https://storage1.picacomic.com/static/a.jpg',
    );
  });

  test('testAllEnabledSources benchmarks both picacg and jm concurrently', () async {
    registerBuiltInSources();
    ComicSource.sources.addAll(<ComicSource>[
      ComicSource.named(key: 'picacg', name: '哔咔', filePath: ''),
      ComicSource.named(key: 'jm', name: '禁漫', filePath: ''),
    ]);

    final tester = SourceSpeedTester(
      probe: (candidate) async => (
        reachable: true,
        latencyMs: 180,
        statusCode: 200,
        error: null,
      ),
    );

    final reports = await tester.testAllEnabledSources(applyFastest: true);
    expect(reports.map((r) => r.sourceKey), containsAll(<String>['picacg', 'jm']));
    expect(tester.latestReports.keys, containsAll(<String>['picacg', 'jm']));
  });
}
