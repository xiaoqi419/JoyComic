import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:joycomic/network/htmanga/htmanga_network.dart';
import 'package:joycomic/network/htmanga/htmanga_parsing.dart';
import 'package:joycomic/comic_source/built_in/htmanga.dart';
import 'package:joycomic/views/common/source_content_models.dart';

class _MockHtmlAdapter implements HttpClientAdapter {
  _MockHtmlAdapter(this._responder);

  final String Function(RequestOptions options) _responder;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(
      _responder(options),
      200,
      headers: const <String, List<String>>{
        Headers.contentTypeHeader: <String>['text/html; charset=utf-8'],
      },
    );
  }
}

const _sampleHomeHtml = '''
<html><body>
  <div class="title_sort">
    <div class="title_h2">同人志</div>
    <div class="r"><a href="/albums-index-cate-5.html">更多</a></div>
  </div>
  <div class="bodywrap">
    <div class="gallary_wrap">
      <ul class="cc">
        <li>
          <div class="pic_box"><a href="/photos-index-aid-298410.html"><img src="//img.example.com/298410.jpg" /></a></div>
          <div class="info">
            <div class="title"><a href="/photos-index-aid-298410.html" title="月下旧书店">月下旧书店</a></div>
            <div class="info_col">32張照片，2026-12-01</div>
          </div>
        </li>
      </ul>
    </div>
  </div>
</body></html>
''';

const _sampleListHtml = '''
<html><body>
  <div class="grid">
    <div class="gallary_wrap">
      <ul class="cc">
        <li>
          <div class="pic_box"><a href="/photos-index-aid-298410.html"><img src="//img.example.com/298410.jpg" /></a></div>
          <div class="info">
            <div class="title"><a href="/photos-index-aid-298410.html"><em>月下</em>旧书店</a></div>
            <div class="info_col">32張照片，2026-12-01</div>
          </div>
        </li>
      </ul>
    </div>
  </div>
  <div class="f_left paginator"><a href="?p=1">1</a><a href="?p=2">2</a><a href="?p=8">8</a></div>
</body></html>
''';

const _sampleDetailHtml = '''
<html><body>
  <div class="userwrap">
    <h2>月下旧书店 [汉化]</h2>
    <div class="asTB">
      <div class="asTBcell uwthumb"><img src="////img.example.com/data/298410/cover.jpg" /></div>
      <div class="asTBcell uwconn">
        <label>分類：同人志 / 汉化</label>
        <label>頁數：24P</label>
        <a class="tagshow" href="/search/1">纯爱</a>
        <a class="tagshow" href="/search/2">全彩</a>
        <p>簡介：温馨手写画风短篇。</p>
      </div>
      <div class="asTBcell uwuinfo"><a href="#"><p>汉化组A</p></a></div>
    </div>
  </div>
  <div class="pic_box tb"><a href="#"><img src="//img.example.com/t1.jpg" /></a></div>
  <div class="pic_box tb"><a href="#"><img src="//img.example.com/t2.jpg" /></a></div>
</body></html>
''';

const _sampleGalleryHtml = '''
<script>
  var fast_img_host = "";
  document.writeln("url: //cdn.example.com/img/001.jpg");
  document.writeln("url: //cdn.example.com/img/002.png");
  document.writeln("url: //cdn.example.com/assets/app.js");
</script>
''';

void main() {
  test('parseHtHomePage parses sections and normalizes covers', () {
    final data = parseHtHomePage(_sampleHomeHtml, 'https://www.wnacg.com');

    expect(data.sections, hasLength(1));
    expect(data.sections.first.title, '同人志');
    expect(data.sections.first.morePath, '/albums-index-cate-5.html');
    final comic = data.sections.first.comics.single;
    expect(comic.id, '298410');
    expect(comic.title, '月下旧书店');
    expect(comic.pages, 32);
    expect(comic.cover, 'https://img.example.com/298410.jpg');
  });

  test('parseHtComicList parses list items and maxPage', () {
    final res = parseHtComicList(_sampleListHtml);

    expect(res.comics, hasLength(1));
    expect(res.comics.first.title, '月下旧书店');
    expect(res.maxPage, 8);
  });

  test('parseHtComicInfo and parseHtGalleryImages extract metadata and pages', () {
    final info = parseHtComicInfo(
      _sampleDetailHtml,
      '298410',
      'https://www.wnacg.com',
    );
    expect(info.title, '月下旧书店 [汉化]');
    expect(info.cover, 'https://img.example.com/data/298410/cover.jpg');
    expect(info.category, '同人志 / 汉化');
    expect(info.pages, 24);
    expect(info.tags, <String>['纯爱', '全彩']);
    expect(info.description, '温馨手写画风短篇。');
    expect(info.uploader, '汉化组A');
    expect(info.photos, <String>[
      'https://img.example.com/t1.jpg',
      'https://img.example.com/t2.jpg',
    ]);

    final pages = parseHtGalleryImages(_sampleGalleryHtml);
    expect(pages, <String>[
      'https://cdn.example.com/img/001.jpg',
      'https://cdn.example.com/img/002.png',
    ]);
  });

  test('buildHtmangaSource loads home, content, detail, and pages end-to-end', () async {
    final dio = Dio();
    dio.httpClientAdapter = _MockHtmlAdapter((options) {
      final url = options.uri.toString();
      if (url.contains('photos-gallery-aid-')) return _sampleGalleryHtml;
      if (url.contains('photos-index-page-')) return _sampleDetailHtml;
      if (url.contains('albums-') || url.contains('search')) {
        return _sampleListHtml;
      }
      return _sampleHomeHtml;
    });
    final source = buildHtmangaSource(network: HtmangaNetwork(dio: dio));

    final home = await source.loadHomeSections!();
    expect(home.error, isFalse);
    expect(home.data.single.comics.single.id, '298410');

    final content = await source.loadSourceContent!(
      const SourceContentQuery(
        categoryKey: '/albums-index-cate-5.html',
        param: '/albums-index-cate-5.html',
      ),
    );
    expect(content.error, isFalse);
    expect(content.data.maxPage, 8);

    final info = await source.loadComicInfo!('298410');
    expect(info.error, isFalse);
    expect(info.data.comicId, '298410');
    expect(info.data.authors, <String>['汉化组A']);
    expect(info.data.labels, <String>['纯爱', '全彩']);

    final pages = await source.loadComicPages!('298410', '1');
    expect(pages.error, isFalse);
    expect(pages.data, hasLength(2));
  });

  test('parseHtGalleryImages preserves verify query tokens and fast_img_host', () {
    const escapedVerifyHtml = r'''
<script type="text/javascript">
document.writeln("		var fast_img_host=\"\";");
document.writeln("		var imglist = [{ url: fast_img_host+\"//img5.qy0.ru/data/4107/98/01.jpg?verify=1796623200-l2jP_085f\", caption: \"[01]\"},{ url: fast_img_host+\"//img5.qy0.ru/data/4107/98/02.jpg?verify=1796623200-GHcqaS7B\", caption: \"[02]\"}];");
</script>
''';
    final urls = parseHtGalleryImages(escapedVerifyHtml);
    expect(urls, <String>[
      'https://img5.qy0.ru/data/4107/98/01.jpg?verify=1796623200-l2jP_085f',
      'https://img5.qy0.ru/data/4107/98/02.jpg?verify=1796623200-GHcqaS7B',
    ]);

    final src = buildHtmangaSource();
    final cfg = src.getImageLoadingConfig!(urls.first, '410798', '1');
    expect(cfg['cacheKey'], 'ht_img|410798|/data/4107/98/01.jpg');
  });

  test('parseHtComicList searchPage handles comma-formatted result count after notice p.result', () {
    final itemsHtml = List<String>.generate(
      24,
      (i) => '''
        <li class="li gallary_item">
          <div class="pic_box"><a href="/photos-index-aid-${411000 + i}.html"><img src="//img.example.com/$i.jpg" /></a></div>
          <div class="info">
            <div class="title"><a href="/photos-index-aid-${411000 + i}.html">Result $i</a></div>
            <div class="info_col">20張圖片，創建於2026-12-08</div>
          </div>
        </li>
      ''',
    ).join('\n');
    final searchHtml = '''
<html><body>
  <p class="result">紳士漫畫主域名: <a href="https://www.wnacg.com/">wnacg.com</a></p>
  <p class="result">大約有<b>9,886</b>項符合查詢結果，庫內數據總量為<b>351,123</b>項。</p>
  <div class="grid"><div class="gallary_wrap"><ul class="cc">$itemsHtml</ul></div></div>
  <div class="f_left paginator"><span class="thispage">1</span><a href="?p=10">10</a></div>
</body></html>
''';
    final res = parseHtComicList(searchHtml, searchPage: true);
    expect(res.comics, hasLength(24));
    expect(res.maxPage, 412);
  });
}
