import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:joycomic/comic_source/built_in/hitomi.dart';
import 'package:joycomic/network/hitomi/hitomi_models.dart';
import 'package:joycomic/network/hitomi/hitomi_network.dart';
import 'package:joycomic/network/hitomi/hitomi_parsing.dart';
import 'package:joycomic/network/hitomi/hitomi_search.dart';
import 'package:joycomic/views/common/source_content_models.dart';

class _MockHitomiAdapter implements HttpClientAdapter {
  _MockHitomiAdapter({
    required this.nozomiBytes,
    required this.galleryBlockHtml,
    required this.galleryInfoJs,
    required this.ggJs,
  });

  final Uint8List nozomiBytes;
  final String galleryBlockHtml;
  final String galleryInfoJs;
  final String ggJs;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final url = options.uri.toString();
    if (url.endsWith('.nozomi')) {
      return ResponseBody.fromBytes(
        nozomiBytes,
        200,
        headers: const <String, List<String>>{
          'content-range': <String>['bytes 0-7/160'],
        },
      );
    }
    if (url.contains('/galleryblock/')) {
      return ResponseBody.fromString(galleryBlockHtml, 200);
    }
    if (url.contains('/galleries/')) {
      return ResponseBody.fromString(galleryInfoJs, 200);
    }
    if (url.contains('/gg.js')) {
      return ResponseBody.fromString(ggJs, 200);
    }
    return ResponseBody.fromString('', 404);
  }
}

const _sampleHashA =
    '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcd0a';
const _sampleHashB =
    'fedcba9876543210fedcba9876543210fedcba9876543210fedcba987654320f';

const _sampleGalleryBlock = '''
<div class="dj-img1">
  <picture>
    <source data-srcset="//tn.gold-usergeneratedcontent.net/avifbigtn/0/0a/$_sampleHashA.avif 1x, //tn.gold-usergeneratedcontent.net/avifbigtn/0/0a/$_sampleHashA.avif 2x" />
  </picture>
</div>
<h1 class="lillie"><a href="/doujinshi/winter-rooftop-3104821.html">Winter Rooftop</a></h1>
<div class="artist-list"><ul><li><a href="/artist/aoi-all.html">Aoi K.</a></li></ul></div>
<div class="dj-content">
  <table class="dj-desc">
    <tbody>
      <tr><td>Series</td><td><ul><li><a href="/series/original-all.html">Original</a></li></ul></td></tr>
      <tr><td>Type</td><td>doujinshi</td></tr>
      <tr><td>Language</td><td>chinese</td></tr>
      <tr><td>Tags</td><td><ul><li><a href="/tag/full%20color-all.html">full color ♀</a></li></ul></td></tr>
    </tbody>
  </table>
  <p>2026-12-01 20:00:00-05</p>
</div>
''';

const _sampleGalleryJs = '''
var galleryinfo = {
  "id": 3104821,
  "title": "Winter Rooftop",
  "type": "doujinshi",
  "language": "chinese",
  "artists": [{"artist": "Aoi K."}],
  "parodys": [{"parody": "Original", "url": "/series/original.html"}],
  "characters": [],
  "tags": [{"tag": "full color", "female": "1", "url": "/tag/fc.html"}],
  "files": [
    {"name": "001.png", "hash": "$_sampleHashA", "haswebp": 1, "hasavif": 1, "width": 1200, "height": 1800},
    {"name": "002.jpg", "hash": "$_sampleHashB", "haswebp": 0, "hasavif": 0, "width": 1200, "height": 1800}
  ]
}
''';

const _sampleGgJs = '''
function gg() {
  var o = 0;
  switch (g) {
    case 2623:
      o = 1;
      break;
  }
  return { b: '1733200000/', s: s };
}
''';

void main() {
  test('parseNozomiIds and parseContentRangeTotal decode binary index', () {
    final byteData = ByteData(8)
      ..setInt32(0, 3104821, Endian.big)
      ..setInt32(4, 3104822, Endian.big);

    expect(
      parseNozomiIds(byteData.buffer.asUint8List()),
      <int>[3104821, 3104822],
    );
    expect(parseContentRangeTotal('bytes 0-7/160'), 160);
    expect(extractHitomiId('/doujinshi/sample-3104821.html'), '3104821');
  });

  test('HitomiGgResolver resolves gg.js subdomains and image URLs', () {
    // Last 3 chars of _sampleHashA = d0a -> int.parse('ad0', radix: 16) == 2768.
    final resolver = HitomiGgResolver.parse('''
var o = 0;
switch (g) {
  case 2768:
}
// b: '1733200000/'
''');
    const webpFile = HitomiFile(
      name: '001.png',
      hash: _sampleHashA,
      hasWebp: true,
      hasAvif: true,
      width: 1200,
      height: 1800,
    );
    const jpgFile = HitomiFile(
      name: '002.jpg',
      hash: _sampleHashB,
      hasWebp: false,
      hasAvif: false,
      width: 1200,
      height: 1800,
    );

    final url1 = resolver.urlFromHash(webpFile, hitomiDefaultBaseDomain);
    final url2 = resolver.urlFromHash(jpgFile, hitomiDefaultBaseDomain);

    expect(
      url1,
      'https://w2.gold-usergeneratedcontent.net/1733200000/2768/$_sampleHashA.webp',
    );
    expect(
      url2,
      'https://w1.gold-usergeneratedcontent.net/images/1733200000/3872/$_sampleHashB.jpg',
    );
  });

  test('buildHitomiSource decodes nozomi, detail js, and page urls end-to-end', () async {
    final nozomiData = ByteData(4)..setInt32(0, 3104821, Endian.big);
    final dio = Dio();
    dio.httpClientAdapter = _MockHitomiAdapter(
      nozomiBytes: nozomiData.buffer.asUint8List(),
      galleryBlockHtml: _sampleGalleryBlock,
      galleryInfoJs: _sampleGalleryJs,
      ggJs: _sampleGgJs.replaceFirst('2623', '2768'),
    );
    final source = buildHitomiSource(network: HitomiNetwork(dio: dio));

    final content = await source.loadSourceContent!(
      const SourceContentQuery(
        categoryKey: 'index-chinese.nozomi',
        param: 'index-chinese.nozomi',
      ),
    );
    expect(content.error, isFalse);
    expect(content.data.maxPage, 2);
    final brief = content.data.comics.single;
    expect(brief.id, '3104821');
    expect(brief.title, 'Winter Rooftop');
    expect(brief.cover, endsWith('/webpbigtn/0/0a/$_sampleHashA.webp'));

    final info = await source.loadComicInfo!('3104821');
    expect(info.error, isFalse);
    expect(info.data.authors, <String>['Aoi K.']);
    expect(info.data.labels, contains('full color ♀'));
    expect(info.data.chapterList.single.pageCount, 2);

    final pages = await source.loadComicPages!('3104821', '1');
    expect(pages.error, isFalse);
    expect(pages.data, hasLength(2));
    expect(pages.data.first, startsWith('https://w2.gold-usergeneratedcontent.net/'));
  });

  test('HitomiGgResolver handles modern hasavif-only galleries and format fallbacks', () {
    final resolver = HitomiGgResolver.parse('''
var o = 1;
switch (g) {
  case 2768:
    o = 0; break;
}
b: '1796630402/'
''');
    const avifOnly = HitomiFile(
      name: '01.jpg',
      hash: _sampleHashA,
      hasWebp: false,
      hasAvif: true,
      width: 1280,
      height: 1800,
    );
    final url = resolver.urlFromHash(avifOnly, hitomiDefaultBaseDomain);
    expect(
      url,
      'https://a1.gold-usergeneratedcontent.net/1796630402/2768/$_sampleHashA.avif',
    );

    final src = buildHitomiSource();
    final cfg = src.getImageLoadingConfig!(url, '4385733', '1');
    expect(
      cfg['fallbackUrls'],
      <String>[
        'https://w1.gold-usergeneratedcontent.net/1796630402/2768/$_sampleHashA.webp',
      ],
    );
  });

  test('HitomiSearchEngine resolves B-tree index words and intersects multi-word queries', () async {
    Uint8List encodeLeafNode(Map<String, ({int offset, int length})> entries) {
      final out = BytesBuilder();
      void writeInt32(int v) =>
          out.add((ByteData(4)..setInt32(0, v, Endian.big)).buffer.asUint8List());
      void writeUint64(int v) =>
          out.add((ByteData(8)..setUint64(0, v, Endian.big)).buffer.asUint8List());
      final sorted = entries.entries.toList()
        ..sort((a, b) {
          final ha = sha256.convert(utf8.encode(a.key)).bytes.sublist(0, 4);
          final hb = sha256.convert(utf8.encode(b.key)).bytes.sublist(0, 4);
          for (var i = 0; i < 4; i++) {
            if (ha[i] != hb[i]) return ha[i].compareTo(hb[i]);
          }
          return 0;
        });
      writeInt32(sorted.length);
      for (final e in sorted) {
        final hash = sha256.convert(utf8.encode(e.key)).bytes.sublist(0, 4);
        writeInt32(4);
        out.add(hash);
      }
      writeInt32(sorted.length);
      for (final e in sorted) {
        writeUint64(e.value.offset);
        writeInt32(e.value.length);
      }
      return out.toBytes();
    }

    Uint8List encodeIdList(List<int> ids) {
      final out = BytesBuilder();
      out.add((ByteData(4)..setInt32(0, ids.length, Endian.big)).buffer.asUint8List());
      for (final id in ids) {
        out.add((ByteData(4)..setInt32(0, id, Endian.big)).buffer.asUint8List());
      }
      return out.toBytes();
    }

    final blueData = encodeIdList(<int>[300, 200, 100]);
    final archiveData = encodeIdList(<int>[400, 200, 150, 100]);
    final rootNode = encodeLeafNode(<String, ({int offset, int length})>{
      'blue': (offset: 0, length: blueData.length),
      'archive': (offset: 100, length: archiveData.length),
    });

    final engine = HitomiSearchEngine(
      fetchPlain: (_) async => '1796691286',
      fetchRange: (url, start, end) async {
        if (url.endsWith('.index')) return rootNode;
        if (start == 0) return blueData;
        if (start == 100) return archiveData;
        return null;
      },
      fetchNozomi: (_) async => null,
    );

    final single = await engine.searchIds('blue', baseDomain: hitomiDefaultBaseDomain);
    expect(single, <int>[300, 200, 100]);

    final intersected = await engine.searchIds(
      'blue archive',
      baseDomain: hitomiDefaultBaseDomain,
    );
    expect(intersected, <int>[200, 100]);
  });

  test('HitomiSearchEngine handles non-monotonic B-tree subnodes and namespaced nozomi queries', () async {
    Uint8List encodeNode({
      required List<({List<int> key, int offset, int length})> entries,
      required List<int> subnodes,
    }) {
      final out = BytesBuilder();
      void writeInt32(int v) =>
          out.add((ByteData(4)..setInt32(0, v, Endian.big)).buffer.asUint8List());
      void writeUint64(int v) =>
          out.add((ByteData(8)..setUint64(0, v, Endian.big)).buffer.asUint8List());

      writeInt32(entries.length);
      for (final e in entries) {
        writeInt32(e.key.length);
        out.add(e.key);
      }
      writeInt32(entries.length);
      for (final e in entries) {
        writeUint64(e.offset);
        writeInt32(e.length);
      }
      for (var i = 0; i < 17; i++) {
        writeUint64(i < subnodes.length ? subnodes[i] : 0);
      }
      return out.toBytes();
    }

    Uint8List encodeIdList(List<int> ids) {
      final out = BytesBuilder();
      out.add((ByteData(4)..setInt32(0, ids.length, Endian.big)).buffer.asUint8List());
      for (final id in ids) {
        out.add((ByteData(4)..setInt32(0, id, Endian.big)).buffer.asUint8List());
      }
      return out.toBytes();
    }

    // Subnode at slot 1 is intentionally smaller than slot 0 (non-monotonic layout).
    final targetHash = sha256.convert(utf8.encode('kanna')).bytes.sublist(0, 4);
    final pivotLower = <int>[
      if (targetHash[0] > 0) targetHash[0] - 1 else 0,
      0,
      0,
      0,
    ];
    final pivotUpper = <int>[
      if (targetHash[0] < 255) targetHash[0] + 1 else 255,
      255,
      255,
      255,
    ];
    // Guarantee key sits strictly between pivotLower and pivotUpper.
    final rootNode = encodeNode(
      entries: [
        (key: pivotLower, offset: 0, length: 0),
        (key: pivotUpper, offset: 0, length: 0),
      ],
      subnodes: <int>[5000, 1200, 9000],
    );
    final kannaData = encodeIdList(<int>[888, 777]);
    final leafNode = encodeNode(
      entries: [(key: targetHash, offset: 300, length: kannaData.length)],
      subnodes: const <int>[],
    );

    final fetchedNozomiPaths = <String>[];
    final engine = HitomiSearchEngine(
      fetchPlain: (_) async => '1796694644',
      fetchRange: (url, start, end) async {
        if (url.endsWith('.index')) {
          if (start == 0) return rootNode;
          if (start == 1200) return leafNode;
          return null;
        }
        if (start == 300) return kannaData;
        return null;
      },
      fetchNozomi: (path) async {
        fetchedNozomiPaths.add(path);
        if (path == 'tag/female%3Abig%20breasts-all.nozomi') {
          return <int>[500, 400];
        }
        if (path == 'series/blue%20archive-all.nozomi') {
          return <int>[900, 800];
        }
        return null;
      },
    );

    expect(
      await engine.searchIds('kanna', baseDomain: hitomiDefaultBaseDomain),
      <int>[888, 777],
    );
    expect(
      await engine.searchIds('female:big breasts', baseDomain: hitomiDefaultBaseDomain),
      <int>[500, 400],
    );
    expect(
      await engine.searchIds('parody:blue archive', baseDomain: hitomiDefaultBaseDomain),
      <int>[900, 800],
    );
    expect(fetchedNozomiPaths, contains('tag/female%3Abig%20breasts-all.nozomi'));
    expect(fetchedNozomiPaths, contains('series/blue%20archive-all.nozomi'));

    // Non-404 transient error propagates rather than being cached as empty.
    var failNetwork = true;
    final dio = Dio();
    dio.httpClientAdapter = _FailingThenRecoveringNozomiAdapter(() => failNetwork);
    final hitomiClient = HitomiNetwork(dio: dio);

    final errRes = await hitomiClient.search('parody:blue archive', 1);
    expect(errRes.error, isTrue);

    failNetwork = false;
    final okRes = await hitomiClient.search('parody:blue archive', 1);
    expect(okRes.error, isFalse);
    expect(okRes.data.single.id, '900');
  });
}

class _FailingThenRecoveringNozomiAdapter implements HttpClientAdapter {
  _FailingThenRecoveringNozomiAdapter(this.shouldFail);

  final bool Function() shouldFail;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final url = options.uri.toString();
    if (shouldFail()) {
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.connectionTimeout,
        message: 'simulated network timeout',
      );
    }
    if (url.contains('galleriesindex/version')) {
      return ResponseBody.fromString('1796694644', 200);
    }
    if (url.contains('series/blue%20archive-all.nozomi')) {
      final bytes = ByteData(4)..setInt32(0, 900, Endian.big);
      return ResponseBody.fromBytes(bytes.buffer.asUint8List(), 200);
    }
    if (url.contains('galleryblock/900.html')) {
      return ResponseBody.fromString(_sampleGalleryBlock.replaceAll('3104821', '900'), 200);
    }
    return ResponseBody.fromString('', 404);
  }
}
