import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:joycomic/comic_source/built_in/registrar.dart';
import 'package:joycomic/comic_source/comic_source.dart';
import 'package:joycomic/comic_source/rule_engine/declarative_rule_source.dart';
import 'package:joycomic/comic_source/source_adapter.dart';
import 'package:joycomic/comic_source/source_registry.dart';
import 'package:joycomic/views/reader/utils/image_transformer_registry.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockJsonHttpAdapter implements HttpClientAdapter {
  _MockJsonHttpAdapter(this._handler);

  final Map<String, dynamic> Function(RequestOptions options) _handler;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final payload = _handler(options);
    return ResponseBody.fromString(
      jsonEncode(payload),
      200,
      headers: const <String, List<String>>{
        Headers.contentTypeHeader: <String>[Headers.jsonContentType],
      },
    );
  }
}

const _sampleRuleJson = '''
{
  "key": "demo_rule",
  "name": "示例规则源",
  "version": "1.2.0",
  "baseUrl": "https://api.example.com",
  "headers": {
    "Referer": "https://api.example.com/"
  },
  "home": {
    "path": "/v1/home",
    "itemsPath": "data.items",
    "fieldMap": {
      "id": "comic_id",
      "title": "name",
      "subTitle": "author",
      "cover": "thumb",
      "tags": "labels"
    }
  },
  "search": {
    "path": "/v1/search?q={keyword}&page={page}",
    "itemsPath": "results",
    "fieldMap": {
      "id": "id",
      "title": "title",
      "cover": "cover"
    }
  },
  "detail": {
    "path": "/v1/comics/{id}",
    "itemsPath": "data",
    "fieldMap": {
      "title": "name",
      "author": "writer",
      "cover": "cover",
      "description": "summary",
      "tags": "tags",
      "chapters": "episodes",
      "chapterId": "ep_id",
      "chapterTitle": "ep_name"
    }
  },
  "pages": {
    "path": "/v1/comics/{id}/chapters/{ep}",
    "itemsPath": "pages",
    "fieldMap": {
      "url": "src"
    }
  },
  "imageTransform": {
    "type": "rule_xor",
    "key": 7
  }
}
''';

void main() {
  setUp(() {
    SourceRegistry.clearForTest();
    ComicSource.sources.clear();
    ImageTransformerRegistry.resetToBuiltIns();
  });

  tearDown(() {
    SourceRegistry.clearForTest();
    ComicSource.sources.clear();
    ImageTransformerRegistry.resetToBuiltIns();
  });

  test('registerBuiltInSources populates native adapters and capabilities in SourceRegistry', () {
    registerBuiltInSources();

    final descriptors = SourceRegistry.allDescriptors;
    expect(
      descriptors.map((d) => d.key),
      containsAll(<String>[
        'picacg',
        'jm',
        'htmanga',
        'hitomi',
        'eh',
        'nhentai',
      ]),
    );

    final picacg = SourceRegistry.findDescriptor('picacg')!;
    expect(picacg.name, '哔咔');
    expect(picacg.kind, SourceAdapterKind.native);
    expect(picacg.removable, isFalse);
    expect(picacg.capabilities.requiresLogin, isTrue);
    expect(picacg.capabilities.supportsHome, isTrue);

    final jm = SourceRegistry.findDescriptor('jm')!;
    expect(jm.name, '禁漫');
    expect(jm.kind, SourceAdapterKind.native);
    expect(jm.removable, isFalse);
    expect(jm.capabilities.hasImageTransform, isTrue);
  });

  test('ComicSourceRule validates key format and baseUrl scheme', () {
    final parsed = ComicSourceRule.fromJsonString(_sampleRuleJson);
    expect(parsed.key, 'demo_rule');
    expect(parsed.name, '示例规则源');
    expect(parsed.home?.path, '/v1/home');

    expect(
      () => ComicSourceRule.fromJsonString(
        '{"key":"Bad Key!","name":"X","baseUrl":"https://a.com"}',
      ),
      throwsFormatException,
    );
    expect(
      () => ComicSourceRule.fromJsonString(
        '{"key":"valid_key","name":"X","baseUrl":"ftp://a.com"}',
      ),
      throwsFormatException,
    );
  });

  test('DeclarativeRuleSourceAdapter executes home, search, detail, pages and transforms', () async {
    ImageTransformerRegistry.register('rule_xor', (params, {traceId}) {
      final xorKey = (params['key'] as int?) ?? 0;
      return (bytes) async => Uint8List.fromList(
            <int>[for (final b in bytes) b ^ xorKey],
          );
    });

    final rule = ComicSourceRule.fromJsonString(_sampleRuleJson);
    final dio = Dio(BaseOptions(baseUrl: rule.baseUrl))
      ..httpClientAdapter = _MockJsonHttpAdapter((options) {
        final uri = options.uri.toString();
        if (options.path.startsWith('/v1/home')) {
          return <String, dynamic>{
            'data': <String, dynamic>{
              'items': <Map<String, dynamic>>[
                <String, dynamic>{
                  'comic_id': 'c1',
                  'name': '异世界漫画',
                  'author': '作者甲',
                  'thumb': '/covers/c1.jpg',
                  'labels': <String>['奇幻', '连载'],
                },
              ],
            },
          };
        }
        if (uri.contains('/v1/search')) {
          return <String, dynamic>{
            'results': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'c2',
                'title': '星际漫游',
                'cover': 'https://img.example.com/c2.png',
              },
            ],
          };
        }
        if (options.path == '/v1/comics/c1') {
          return <String, dynamic>{
            'data': <String, dynamic>{
              'name': '异世界漫画',
              'writer': '作者甲',
              'cover': '/covers/c1.jpg',
              'summary': '简介文本',
              'tags': <String>['奇幻'],
              'episodes': <Map<String, dynamic>>[
                <String, dynamic>{'ep_id': 'ep-10', 'ep_name': '第 1 话'},
              ],
            },
          };
        }
        return <String, dynamic>{
          'pages': <Map<String, dynamic>>[
            <String, dynamic>{'src': '/pages/001.png'},
            <String, dynamic>{'src': 'https://img.example.com/002.png'},
          ],
        };
      });

    final adapter = DeclarativeRuleSourceAdapter(rule, dio: dio);
    final source = adapter.buildSource();

    final homeRes = await source.loadHomeSections!();
    expect(homeRes.success, isTrue);
    expect(homeRes.data.single.comics.single.title, '异世界漫画');
    expect(
      homeRes.data.single.comics.single.cover,
      'https://api.example.com/covers/c1.jpg',
    );

    final searchRes = await source.searchPageData!.loadPage!('星际', 1, const []);
    expect(searchRes.success, isTrue);
    expect(searchRes.data.single.id, 'c2');

    final detailRes = await source.loadComicInfo!('c1');
    expect(detailRes.success, isTrue);
    expect(detailRes.data.chapters, containsPair('ep-10', '第 1 话'));

    final pagesRes = await source.loadComicPages!('c1', 'ep-10');
    expect(pagesRes.success, isTrue);
    expect(pagesRes.data, <String>[
      'https://api.example.com/pages/001.png',
      'https://img.example.com/002.png',
    ]);

    final imgConfig = source.getImageLoadingConfig!(
      pagesRes.data.first,
      'c1',
      'ep-10',
    );
    final transformer = ImageTransformerRegistry.resolve(imgConfig['transform']);
    expect(transformer, isNotNull);
    final decoded = await transformer!(Uint8List.fromList(<int>[0x10 ^ 7]));
    expect(decoded, Uint8List.fromList(<int>[0x10]));
  });

  test('SourceRegistry persists, reloads, and removes custom rule sources while protecting native ones', () async {
    registerBuiltInSources();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();

    await expectLater(
      () => SourceRegistry.registerRuleJson(
        '{"key":"jm","name":"Fake JM","baseUrl":"https://bad.example.com"}',
        prefs: prefs,
      ),
      throwsStateError,
    );

    await SourceRegistry.registerRuleJson(_sampleRuleJson, prefs: prefs);
    expect(SourceRegistry.findDescriptor('demo_rule')?.removable, isTrue);
    expect(prefs.getStringList(SourceRegistry.prefsKey), hasLength(1));

    // Simulate app restart and restore persisted custom rules.
    SourceRegistry.clearForTest();
    registerBuiltInSources();
    await SourceRegistry.loadPersistedRules(prefs);
    expect(SourceRegistry.findDescriptor('demo_rule')?.name, '示例规则源');

    await SourceRegistry.removeRuleSource('demo_rule', prefs: prefs);
    expect(SourceRegistry.findDescriptor('demo_rule'), isNull);
    expect(prefs.getStringList(SourceRegistry.prefsKey), isEmpty);

    await expectLater(
      () => SourceRegistry.removeRuleSource('picacg', prefs: prefs),
      throwsStateError,
    );
  });

  test('DownloadManager contains no hardcoded jm branch and delegates via ImageTransformerRegistry', () {
    final source = File('lib/foundation/download_manager.dart').readAsStringSync();
    expect(source, contains('ImageTransformerRegistry.resolve('));
    expect(source.toLowerCase(), isNot(contains("sourcekey.tolowercase() == 'jm'")));
  });
}
