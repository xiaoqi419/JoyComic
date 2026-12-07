import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:joycomic/comic_source/built_in/nhentai.dart';
import 'package:joycomic/comic_source/comic_source.dart';
import 'package:joycomic/network/nhentai/nhentai_network.dart';
import 'package:joycomic/network/nhentai/nhentai_parsing.dart';
import 'package:joycomic/views/common/source_content_models.dart';

class _MockNhentaiAdapter implements HttpClientAdapter {
  _MockNhentaiAdapter(this._responder);

  final ({int status, String body}) Function(RequestOptions options) _responder;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final res = _responder(options);
    return ResponseBody.fromString(
      res.body,
      res.status,
      headers: const <String, List<String>>{
        Headers.contentTypeHeader: <String>['text/html; charset=utf-8'],
      },
    );
  }
}

const _sampleNhHomeHtml = '''
<html><body>
  <div class="container index-container index-popular">
    <div class="gallery" data-tags="29963 6346">
      <a href="/g/512345/" class="cover">
        <img data-src="//t.nhentai.net/galleries/2900001/thumb.jpg" src="data:image/gif;base64,R0lGOD" />
        <div class="caption">[汉化] Starlight Atelier</div>
      </a>
    </div>
  </div>
  <div class="container index-container">
    <div class="gallery" data-tags="6346">
      <a href="/g/512346/" class="cover">
        <img src="https://t.nhentai.net/galleries/2900002/thumb.jpg" />
        <div class="caption">Evening Tea Time</div>
      </a>
    </div>
  </div>
  <section class="pagination"><a class="last" href="?page=12">Last</a></section>
</body></html>
''';

const _sampleNhDetailHtml = '''
<html><body>
  <h3 id="gallery_id">#512345</h3>
  <div id="cover"><a href="/g/512345/1/"><img data-src="//t.nhentai.net/galleries/2900001/cover.jpg" /></a></div>
  <h1 class="title"><span class="before">[汉化] </span><span class="pretty">Starlight Atelier</span></h1>
  <h2 class="title"><span class="pretty">星光画室</span></h2>
  <section id="tags">
    <div class="tag-container">
      Artists:
      <span class="tags"><a class="tag"><span class="name">atelier_k</span></a></span>
    </div>
    <div class="tag-container">
      Languages:
      <span class="tags"><a class="tag"><span class="name">chinese</span></a></span>
    </div>
    <div class="tag-container">
      Categories:
      <span class="tags"><a class="tag"><span class="name">doujinshi</span></a></span>
    </div>
    <div class="tag-container">
      Pages:
      <span class="tags"><a class="tag"><span class="name">3</span></a></span>
    </div>
  </section>
  <button id="favorite"><span class="text">Favorite</span></button>
  <div id="thumbnail-container">
    <a class="gallerythumb" href="/g/512345/1/"><img data-src="//t.nhentai.net/galleries/2900001/1t.jpg" /></a>
    <a class="gallerythumb" href="/g/512345/2/"><img data-src="//t.nhentai.net/galleries/2900001/2t.jpg" /></a>
  </div>
  <div id="related-container">
    <div class="gallery" data-tags="29963">
      <a href="/g/512999/" class="cover">
        <img src="https://t.nhentai.net/galleries/2900999/thumb.jpg" />
        <div class="caption">Related One</div>
      </a>
    </div>
  </div>
  <script>var opts = { csrf_token: "token_abc_123" };</script>
</body></html>
''';

const _sampleNhReaderModernHtml = r'''
<html><body>
  <div id="image-container"><a href="#"><img src="https://i5.nhentai.net/galleries/2900001/1.jpg" /></a></div>
  <script type="application/json">
    {"body": "{\"media_id\":\"2900001\",\"pages\":[{\"path\":\"galleries/2900001/1.jpg\"},{\"path\":\"galleries/2900001/2.png\"}]}"}
  </script>
</body></html>
''';

const _sampleNhReaderClassicHtml = r'''
<html><body>
  <div id="image-container"><a href="#"><img src="https://i.nhentai.net/galleries/2900002/1.jpg" /></a></div>
  <script>
    window._gallery = JSON.parse("{\"id\":512346,\"media_id\":\"2900002\",\"images\":{\"pages\":[{\"t\":\"j\"},{\"t\":\"p\"},{\"t\":\"w\"}]}}");
  </script>
</body></html>
''';

const _sampleNhCommentsJson = '''
[
  {
    "id": 987,
    "poster": {"username": "momo", "avatar_url": "avatars/momo.jpg"},
    "body": "Translated very cleanly.",
    "post_date": 1733011200
  }
]
''';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('joycomic_nh_test_');
    ComicSource.dataPathProvider = () => tempDir.path;
  });

  tearDown(() async {
    ComicSource.dataPathProvider = null;
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('normalizeNhentaiId and parseNhentaiReaderImages handle both payload formats', () {
    expect(normalizeNhentaiId('nh512345'), '512345');
    expect(normalizeNhentaiId('nhentai512345'), '512345');
    expect(normalizeNhentaiId('#512345'), '512345');

    expect(parseNhentaiReaderImages(_sampleNhReaderModernHtml), <String>[
      'https://i5.nhentai.net/galleries/2900001/1.jpg',
      'https://i5.nhentai.net/galleries/2900001/2.png',
    ]);

    expect(parseNhentaiReaderImages(_sampleNhReaderClassicHtml), <String>[
      'https://i.nhentai.net/galleries/2900002/1.jpg',
      'https://i.nhentai.net/galleries/2900002/2.png',
      'https://i.nhentai.net/galleries/2900002/3.webp',
    ]);
  });

  test(
    'buildNhentaiSource loads home, category, search, detail, pages, and comments',
    () async {
      final dio = Dio();
      dio.httpClientAdapter = _MockNhentaiAdapter((options) {
        final url = options.uri.toString();
        if (url.contains('/api/gallery/') && url.endsWith('/comments')) {
          return (status: 200, body: _sampleNhCommentsJson);
        }
        if (url.endsWith('/g/512345/1/')) {
          return (status: 200, body: _sampleNhReaderModernHtml);
        }
        if (url.endsWith('/g/512345/')) {
          return (status: 200, body: _sampleNhDetailHtml);
        }
        return (status: 200, body: _sampleNhHomeHtml);
      });

      final source = buildNhentaiSource(network: NhentaiNetwork(dio: dio));

      final home = await source.loadHomeSections!();
      expect(home.error, isFalse);
      expect(home.data, hasLength(2));
      expect(home.data.first.comics.single.id, '512345');
      expect(home.data.first.comics.single.subTitle, '中文');
      expect(home.data.last.comics.single.id, '512346');

      final cat = await source.loadSourceContent!(
        const SourceContentQuery(
          categoryKey: '/language/chinese',
          param: '/language/chinese',
        ),
      );
      expect(cat.error, isFalse);
      expect(cat.data.maxPage, 12);

      final directSearch = await source.searchPageData!.loadPage!(
        'nh512345',
        1,
        const <String>[],
      );
      expect(directSearch.error, isFalse);
      expect(directSearch.data.single.id, '512345');

      final info = await source.loadComicInfo!('512345');
      expect(info.error, isFalse);
      expect(info.data.authors, <String>['atelier_k']);
      expect(info.data.categories, <String>['doujinshi', 'chinese']);
      expect(info.data.suggestions, hasLength(1));
      expect(info.data.suggestions!.single.id, '512999');
      expect(info.data.thumbnails, hasLength(2));

      final pages = await source.loadComicPages!('512345', '1');
      expect(pages.error, isFalse);
      expect(pages.data, hasLength(2));

      final comments = await source.commentsLoader!('512345', null, 1, null);
      expect(comments.error, isFalse);
      expect(comments.data.comments.single.userName, 'momo');
      expect(
        comments.data.comments.single.avatar,
        'https://i3.nhentai.net/avatars/momo.jpg',
      );
    },
  );

  test('NhentaiNetwork reports Cloudflare 403/503 challenge cleanly', () async {
    final dio = Dio();
    dio.httpClientAdapter = _MockNhentaiAdapter((options) {
      return (
        status: 403,
        body: '<html><title>Just a moment...</title><div>Cloudflare</div></html>',
      );
    });

    final source = buildNhentaiSource(network: NhentaiNetwork(dio: dio));
    final home = await source.loadHomeSections!();
    expect(home.error, isTrue);
    expect(home.errorMessageWithoutNull, contains('Cloudflare'));
  });

  test('Nhentai v2 REST API parses home, tagged categories, search, detail, pages, comments, and CDN mirrors', () async {
    final dio = Dio();
    dio.httpClientAdapter = _MockNhentaiAdapter((options) {
      final path = options.uri.path;
      final query = options.uri.queryParameters;
      if (path == '/api/v2/cdn') {
        return (
          status: 200,
          body: '{"image_servers":["https://i1.nhentai.net","https://i2.nhentai.net"],"thumb_servers":["https://t1.nhentai.net","https://t2.nhentai.net"]}',
        );
      }
      if (path == '/api/v2/galleries/popular') {
        return (
          status: 200,
          body: '[{"id":700001,"english_title":"Pop One","japanese_title":"","thumbnail":"galleries/111/thumb.webp","tag_ids":[29963]}]',
        );
      }
      if (path == '/api/v2/galleries') {
        return (
          status: 200,
          body: '{"result":[{"id":700002,"english_title":"Latest Two","japanese_title":"","thumbnail":"galleries/222/thumb.jpg","tag_ids":[6346]}],"num_pages":42}',
        );
      }
      if (path == '/api/v2/galleries/tagged') {
        expect(query['tag_id'], '29963');
        return (
          status: 200,
          body: '{"result":[{"id":700003,"english_title":"CN Gallery","japanese_title":"","thumbnail":"galleries/333/thumb.webp","tag_ids":[29963]}],"num_pages":15}',
        );
      }
      if (path == '/api/v2/search') {
        expect(query['query'], 'pages:>0');
        expect(query['sort'], 'popular-today');
        return (
          status: 200,
          body: '{"result":[{"id":700004,"english_title":"Hot Today","japanese_title":"","thumbnail":"galleries/444/thumb.webp","tag_ids":[]}],"num_pages":5}',
        );
      }
      if (path == '/api/v2/galleries/700001') {
        return (
          status: 200,
          body: '{"id":700001,"title":{"english":"Pop One","japanese":"人気一","pretty":"Pop One"},"cover":{"path":"galleries/111/cover.jpg"},"upload_date":1733011200,"num_pages":2,"tags":[{"id":1,"type":"artist","name":"kuro"},{"id":2,"type":"language","name":"chinese"},{"id":3,"type":"category","name":"doujinshi"}],"pages":[{"number":1,"path":"galleries/111/1.webp","thumbnail":"galleries/111/1t.jpg"},{"number":2,"path":"galleries/111/2.png","thumbnail":"galleries/111/2t.jpg"}]}',
        );
      }
      if (path == '/api/v2/galleries/700001/related') {
        return (
          status: 200,
          body: '{"result":[{"id":700099,"english_title":"Rel 99","japanese_title":"","thumbnail":"galleries/999/thumb.webp","tag_ids":[]}]}',
        );
      }
      if (path == '/api/v2/galleries/700001/comments') {
        return (
          status: 200,
          body: '{"result":[{"id":88,"poster":{"username":"alice","avatar_url":"avatars/alice.png"},"body":"Nice v2!","post_date":1733011200}]}',
        );
      }
      return (status: 404, body: '{}');
    });

    final source = buildNhentaiSource(network: NhentaiNetwork(dio: dio));
    final home = await source.loadHomeSections!();
    expect(home.error, isFalse);
    expect(home.data, hasLength(2));
    expect(home.data.first.comics.single.cover, 'https://t1.nhentai.net/galleries/111/thumb.webp');

    final cat = await source.loadSourceContent!(
      const SourceContentQuery(categoryKey: '/language/chinese', param: '/language/chinese'),
    );
    expect(cat.error, isFalse);
    expect(cat.data.maxPage, 15);
    expect(cat.data.comics.single.id, '700003');

    final hot = await source.loadSourceContent!(
      const SourceContentQuery(categoryKey: '/search/?q=&sort=popular-today', param: '/search/?q=&sort=popular-today'),
    );
    expect(hot.error, isFalse);
    expect(hot.data.comics.single.id, '700004');

    final info = await source.loadComicInfo!('700001');
    expect(info.error, isFalse);
    expect(info.data.cover, 'https://t1.nhentai.net/galleries/111/cover.jpg');
    expect(info.data.authors, <String>['kuro']);
    expect(info.data.suggestions!.single.id, '700099');

    final pages = await source.loadComicPages!('700001', '1');
    expect(pages.error, isFalse);
    expect(pages.data, <String>[
      'https://i1.nhentai.net/galleries/111/1.webp',
      'https://i1.nhentai.net/galleries/111/2.png',
    ]);

    final imgCfg = source.getImageLoadingConfig!(pages.data.first, '700001', '1');
    expect(imgCfg['cacheKey'], 'nh_img|/galleries/111/1.webp');
    expect(imgCfg['fallbackUrls'], <String>['https://i2.nhentai.net/galleries/111/1.webp']);

    final comments = await source.commentsLoader!('700001', null, 1, null);
    expect(comments.error, isFalse);
    expect(comments.data.comments.single.userName, 'alice');
  });
}
