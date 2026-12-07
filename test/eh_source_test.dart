import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:joycomic/comic_source/built_in/eh.dart';
import 'package:joycomic/comic_source/built_in/native_adapters.dart';
import 'package:joycomic/comic_source/comic_source.dart';
import 'package:joycomic/foundation/source_credential_store.dart';
import 'package:joycomic/network/eh/eh_network.dart';
import 'package:joycomic/network/eh/eh_parsing.dart';
import 'package:joycomic/network/res.dart';
import 'package:joycomic/views/common/source_content_models.dart';
import 'package:joycomic/views/detail/detail_navigation.dart';
import 'package:joycomic/views/detail/detail_view_model.dart';

class _InMemorySecretStore implements SecretKeyValueStore {
  final Map<String, String> _values = <String, String>{};

  @override
  Future<void> delete(String key) async {
    _values.remove(key);
  }

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async {
    _values[key] = value;
  }
}

class _MockEhAdapter implements HttpClientAdapter {
  _MockEhAdapter(this._responder);

  final String Function(RequestOptions options) _responder;
  final List<RequestOptions> requests = <RequestOptions>[];

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody.fromString(
      _responder(options),
      200,
      headers: const <String, List<String>>{
        Headers.contentTypeHeader: <String>['text/html; charset=utf-8'],
      },
    );
  }
}

const _sampleCompactListHtml = '''
<html><body>
  <table class="itg gltc">
    <tbody>
      <tr><th>Cat</th><th>Published</th><th>Name</th><th>Uploader</th></tr>
      <tr>
        <td class="gl1c glcat"><div class="cn">Doujinshi</div></td>
        <td class="gl2c">
          <div class="glthumb"><div><img data-src="https://ehgt.org/t/01/cover1.jpg" src="data:image/gif;base64,R0lGOD" /></div></div>
          <div><div id="posted_301122">2026-11-28 18:30</div><div class="ir" style="background-position:0px -21px"></div></div>
        </td>
        <td class="gl3c glname">
          <a href="https://e-hentai.org/g/301122/abcdef1234/">
            <div class="glink">[C106] Winter Sketchbook [Chinese]</div>
            <div><div class="gt" title="language:chinese">chinese</div><div class="gtl" title="female:kimono">kimono</div></div>
          </a>
        </td>
        <td class="gl4c glhide">
          <div><a href="https://e-hentai.org/uploader/atelier">atelier</a></div>
          <div>36 pages</div>
        </td>
      </tr>
    </tbody>
  </table>
  <a id="dnext" href="https://e-hentai.org/?next=301122">Next &gt;</a>
</body></html>
''';

const _sampleToplistHtml = '''
<html><body>
  <table class="itg gltc">
    <tbody>
      <tr>
        <td class="glrank">#1</td>
        <td class="gl1c glcat"><div class="cn">Manga</div></td>
        <td class="gl2c">
          <div class="glthumb"><div><img src="https://ehgt.org/t/02/cover2.jpg" /></div></div>
          <div><div id="posted_402233">2026-12-01 09:00</div><div class="ir" style="background-position:0px -1px"></div></div>
        </td>
        <td class="gl3c glname">
          <a href="https://e-hentai.org/g/402233/fedcba9876/">
            <div class="glink">Midnight Library</div>
            <div><div class="gt" title="artist:minato">minato</div></div>
          </a>
        </td>
        <td class="gl4c glhide">
          <div><a href="https://e-hentai.org/uploader/editor">editor</a></div>
          <div>48 pages</div>
        </td>
      </tr>
    </tbody>
  </table>
</body></html>
''';

const _sampleThumbnailModeHtml = '''
<html><body>
  <div class="itg gld">
    <div class="gl1t">
      <a href="https://e-hentai.org/g/503344/1122334455/"><div class="glink">Thumb Gallery</div></a>
      <div class="gl3t"><a href="https://e-hentai.org/g/503344/1122334455/"><img src="https://ehgt.org/t/03/thumb.jpg" /></a></div>
      <div class="gl5t">
        <div><div class="cs">Artist CG</div><div>2026-12-02 10:15</div></div>
        <div><div class="ir" style="background-position:-16px -1px"></div><div>18 pages</div></div>
      </div>
    </div>
  </div>
</body></html>
''';

const _sampleDetailHtml = '''
<html><body>
  <h1 id="gn">[C106] Winter Sketchbook [Chinese]</h1>
  <h1 id="gj">[C106] 冬のスケッチブック</h1>
  <div id="gleft"><div id="gd1"><div style="width:250px;background:transparent url(https://ehgt.org/cover/301122.jpg) 0 0 no-repeat"></div></div></div>
  <div id="gdn"><a href="#">atelier</a></div>
  <div class="cs">Doujinshi</div>
  <div id="rating_image" style="background-position:0px -21px"></div>
  <div id="rating_label">Average: 4.65</div>
  <a id="favoritelink" href="#"> Add to Favorites</a>
  <div id="gdd">
    <table><tbody>
      <tr><td class="gdt1">Posted:</td><td class="gdt2">2026-11-28 18:30</td></tr>
      <tr><td class="gdt1">Length:</td><td class="gdt2">36 pages</td></tr>
    </tbody></table>
  </div>
  <div id="taglist">
    <table><tbody>
      <tr><td>language:</td><td><div><a href="#" onclick="return toggle_tagmenu('language:chinese',this)">chinese</a></div></td></tr>
      <tr><td>artist:</td><td><div><a href="#" onclick="return toggle_tagmenu('artist:kuroba',this)">kuroba</a></div></td></tr>
    </tbody></table>
  </div>
  <table class="ptt"><tbody><tr><td><a>1</a></td><td><a>2</a></td></tr></tbody></table>
  <div id="gdt">
    <a href="https://e-hentai.org/s/aaaa1111/301122-1"><div style="width:100px;background:transparent url(https://ehgt.org/t/page1.jpg)"></div></a>
    <a href="https://e-hentai.org/s/bbbb2222/301122-2"><div style="width:100px;background:transparent url(https://ehgt.org/t/page2.jpg)"></div></a>
  </div>
  <a name="c9001"></a>
  <div class="c1">
    <div class="c3">Posted on 01 December 2026, 12:00 by <a href="#">reader01</a></div>
    <div class="c5">Score <span>+12</span></div>
    <div class="c6">Great brushwork and translation!</div>
  </div>
</body></html>
''';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('joycomic_eh_test_');
    ComicSource.dataPathProvider = () => tempDir.path;
  });

  tearDown(() async {
    ComicSource.dataPathProvider = null;
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('extractEhGidToken and parseEhStars handle URLs, IDs, and star CSS', () {
    expect(
      extractEhGidToken('https://e-hentai.org/g/301122/abcdef1234/'),
      (gid: '301122', token: 'abcdef1234'),
    );
    expect(
      extractEhGidToken('https://exhentai.org/g/998877/aabbccdd11'),
      (gid: '998877', token: 'aabbccdd11'),
    );
    expect(extractEhGidToken('301122/abcdef1234'), (
      gid: '301122',
      token: 'abcdef1234',
    ));

    expect(parseEhStars('background-position:0px -1px;'), 5.0);
    expect(parseEhStars('background-position:0px -21px;'), 4.5);
    expect(parseEhStars('background-position:-16px -1px;'), 4.0);
    expect(parseEhStars('background-position:-64px -21px;'), 0.5);
  });

  test('parseEhGalleryList supports compact and thumbnail layouts', () {
    final compact = parseEhGalleryList(_sampleCompactListHtml);
    expect(compact.galleries, hasLength(1));
    expect(compact.galleries.first.id, '301122/abcdef1234');
    expect(compact.galleries.first.cover, 'https://ehgt.org/t/01/cover1.jpg');
    expect(compact.galleries.first.pages, 36);
    expect(compact.galleries.first.stars, 4.5);
    expect(compact.nextUrl, 'https://e-hentai.org/?next=301122');

    final thumb = parseEhGalleryList(_sampleThumbnailModeHtml);
    expect(thumb.galleries, hasLength(1));
    expect(thumb.galleries.first.id, '503344/1122334455');
    expect(thumb.galleries.first.type, 'Artist CG');
    expect(thumb.galleries.first.stars, 4.0);
    expect(thumb.galleries.first.pages, 18);
  });

  test(
    'buildEhSource loads home, toplist, search, detail, pages, comments, and cookie auth',
    () async {
      final dio = Dio();
      final mock = _MockEhAdapter((options) {
        final url = options.uri.toString();
        if (url.contains('toplist.php')) return _sampleToplistHtml;
        if (url.contains('/s/aaaa1111/')) {
          return '<html><body><div id="i3"><a href="#"><img id="img" src="https://hath.network/h/1.jpg" /></a></div></body></html>';
        }
        if (url.contains('/s/bbbb2222/')) {
          return '<html><body><div id="i3"><a href="#"><img id="img" src="https://hath.network/h/2.jpg" /></a></div></body></html>';
        }
        if (url.contains('/g/301122/')) return _sampleDetailHtml;
        return _sampleCompactListHtml;
      });
      dio.httpClientAdapter = mock;

      final store = SourceCredentialStore(_InMemorySecretStore());
      final network = EhNetwork(dio: dio);
      final source = buildEhSource(network: network, credentialStore: store);

      final home = await source.loadHomeSections!();
      expect(home.error, isFalse);
      expect(home.data, hasLength(2));
      expect(home.data.first.title, '热门画廊');
      expect(mock.requests.first.headers['Cookie'].toString(), contains('nw=1'));

      final toplist = await source.loadSourceContent!(
        const SourceContentQuery(
          categoryKey: '/toplist.php?tl=15',
          param: '/toplist.php?tl=15',
        ),
      );
      expect(toplist.error, isFalse);
      expect(toplist.data.comics.single.title, 'Midnight Library');

      final search = await source.searchPageData!.loadPage!(
        '301122/abcdef1234',
        1,
        const <String>[],
      );
      expect(search.error, isFalse);
      expect(search.data.single.id, '301122/abcdef1234');

      final info = await source.loadComicInfo!('301122/abcdef1234');
      expect(info.error, isFalse);
      expect(info.data.title, '[C106] Winter Sketchbook [Chinese]');
      expect(info.data.authors, <String>['kuroba']);
      expect(info.data.chapterList, hasLength(2));
      expect(info.data.thumbnails, hasLength(2));

      final pages = await source.loadComicPages!('301122/abcdef1234', '1');
      expect(pages.error, isFalse);
      expect(pages.data, <String>[
        'https://hath.network/h/1.jpg',
        'https://hath.network/h/2.jpg',
      ]);

      final comments = await source.commentsLoader!(
        '301122/abcdef1234',
        null,
        1,
        null,
      );
      expect(comments.error, isFalse);
      expect(comments.data.comments.single.userName, 'reader01');
      expect(comments.data.comments.single.likeCount, 12);

      final loginRes = await source.account!.login!('123456', 'deadbeef');
      expect(loginRes.error, isFalse);
      expect(source.isLogin, isTrue);
      expect(network.imageHeaders()['Cookie'], contains('ipb_member_id=123456'));

      await source.account!.logout!();
      expect(source.isLogin, isFalse);
      expect(network.hasAuthCookies, isFalse);
    },
  );

  test('EhSourceAdapter hides exhentai without cookies and detailComicRoute encodes slashes', () {
    EhNetwork.instance.logout();
    const adapter = EhSourceAdapter();
    expect(
      adapter.endpointCandidates.map((e) => e.url),
      <String>['https://e-hentai.org'],
    );
    final eh = buildEhSource();
    adapter.applyFastestEndpoints(eh, apiUrl: 'https://exhentai.org');
    expect(EhNetwork.instance.baseUrl, 'https://e-hentai.org');

    expect(
      detailComicRoute(sourceKey: 'eh', comicId: '4384105/dcb0f714da'),
      '/detail/eh/4384105%2Fdcb0f714da',
    );
    expect(eh.supportsChapterThumbnailFallback, isFalse);
  });

  test('DetailViewModel skips multi-page scraping for chapter thumbs when fallback disabled', () async {
    var pageCalls = 0;
    const ch1 = ComicChapter(id: '1', title: '第 1 组', order: 1);
    const ch2 = ComicChapter(id: '2', title: '第 2 组', order: 2);
    final source = ComicSource.named(
      name: 'EH Mock',
      key: 'eh-thumb-guard',
      filePath: 'test',
      supportsChapterThumbnailFallback: false,
      loadComicInfo: (_) async => Res<ComicInfoData>(
        ComicInfoData.snapshot(
          title: 'EH Test',
          subTitle: 'Uploader',
          cover: 'https://ehgt.org/w/cover.webp',
          description: 'desc',
          tags: const <String, List<String>>{},
          chapters: const <String, String>{'1': '第 1 组', '2': '第 2 组'},
          thumbnails: const <String>['https://ehgt.org/m/sprite.webp'],
          sourceKey: 'eh-thumb-guard',
          comicId: '100/abc',
          chapterList: const <ComicChapter>[ch1, ch2],
        ),
      ),
      loadComicPages: (_, __) async {
        pageCalls++;
        return const Res<List<String>>(<String>['https://hath.network/1.webp']);
      },
    );
    ComicSource.sources.add(source);
    addTearDown(() => ComicSource.sources.remove(source));

    final vm = DetailViewModel(sourceKey: source.key, comicId: '100/abc');
    addTearDown(vm.dispose);
    await vm.load();

    final desc2 = await vm.loadChapterThumbnailDescriptor(ch2);
    expect(pageCalls, 0);
    expect(desc2?.url, 'https://ehgt.org/w/cover.webp');
  });
}
