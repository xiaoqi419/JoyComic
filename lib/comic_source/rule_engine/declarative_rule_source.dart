/// Declarative JSON rule source engine and [DeclarativeRuleSourceAdapter].
library;

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;

import '../../network/base_comic.dart';
import '../../network/res.dart';
import '../../views/common/source_content_models.dart';
import '../comic_source.dart';
import '../source_adapter.dart';
import '../source_speed_test.dart';

/// Lightweight dot/index path extractor for JSON payloads (`data.items[0].url`).
class JsonPathExtractor {
  JsonPathExtractor._();

  static final RegExp _segmentPattern = RegExp(r'^([^\[\]]+)(?:\[(\d+)\])?$');

  static Object? extract(Object? root, String path) {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return root;

    Object? current = root;
    for (final rawSegment in trimmed.split('.')) {
      final segment = rawSegment.trim();
      if (segment.isEmpty) continue;

      if (segment.startsWith('[') && segment.endsWith(']')) {
        final index = int.tryParse(segment.substring(1, segment.length - 1));
        if (index == null || current is! List || index < 0 || index >= current.length) {
          return null;
        }
        current = current[index];
        continue;
      }

      final match = _segmentPattern.firstMatch(segment);
      if (match == null) return null;

      final key = match.group(1)!;
      if (current is! Map) return null;
      current = current[key];

      final rawIndex = match.group(2);
      if (rawIndex != null) {
        final index = int.tryParse(rawIndex);
        if (index == null || current is! List || index < 0 || index >= current.length) {
          return null;
        }
        current = current[index];
      }
    }
    return current;
  }

  static List<dynamic> extractList(Object? root, String path) {
    final value = extract(root, path);
    if (value is List) return List<dynamic>.of(value);
    return const <dynamic>[];
  }

  static String extractString(
    Object? root,
    String path, {
    String fallback = '',
  }) {
    final value = extract(root, path);
    if (value == null) return fallback;
    final text = value.toString().trim();
    return text.isEmpty ? fallback : text;
  }
}

/// HTTP endpoint template and field extraction spec inside a [ComicSourceRule].
class RuleEndpointSpec {
  RuleEndpointSpec({
    required this.path,
    this.method = 'GET',
    this.itemsPath = '',
    Map<String, String> fieldMap = const <String, String>{},
    Map<String, String> headers = const <String, String>{},
  }) : fieldMap = Map<String, String>.unmodifiable(fieldMap),
       headers = Map<String, String>.unmodifiable(headers);

  final String path;
  final String method;
  final String itemsPath;
  final Map<String, String> fieldMap;
  final Map<String, String> headers;

  factory RuleEndpointSpec.fromJson(Map<String, dynamic> json) {
    final path = (json['path'] ?? '').toString().trim();
    if (path.isEmpty) {
      throw const FormatException('规则接口缺少 path 字段');
    }
    final method = (json['method'] ?? 'GET').toString().trim().toUpperCase();
    final itemsPath = (json['itemsPath'] ?? '').toString().trim();
    return RuleEndpointSpec(
      path: path,
      method: method.isEmpty ? 'GET' : method,
      itemsPath: itemsPath,
      fieldMap: _toStringMap(json['fieldMap']),
      headers: _toStringMap(json['headers']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'path': path,
        'method': method,
        if (itemsPath.isNotEmpty) 'itemsPath': itemsPath,
        if (fieldMap.isNotEmpty) 'fieldMap': fieldMap,
        if (headers.isNotEmpty) 'headers': headers,
      };
}

/// Declarative definition for a JSON-configured comic source.
class ComicSourceRule {
  ComicSourceRule({
    required this.key,
    required this.name,
    required this.baseUrl,
    this.version = '1.0.0',
    this.description = '',
    Map<String, String> headers = const <String, String>{},
    this.home,
    this.search,
    this.detail,
    this.pages,
    Map<String, dynamic>? imageTransform,
  }) : headers = Map<String, String>.unmodifiable(headers),
       imageTransform = imageTransform == null
           ? null
           : Map<String, dynamic>.unmodifiable(imageTransform);

  static final RegExp _keyPattern = RegExp(r'^[a-z0-9_-]{2,32}$');

  final String key;
  final String name;
  final String baseUrl;
  final String version;
  final String description;
  final Map<String, String> headers;
  final RuleEndpointSpec? home;
  final RuleEndpointSpec? search;
  final RuleEndpointSpec? detail;
  final RuleEndpointSpec? pages;
  final Map<String, dynamic>? imageTransform;

  factory ComicSourceRule.fromJsonString(String rawJson) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map) {
      throw const FormatException('规则配置顶层必须是 JSON 对象');
    }
    return ComicSourceRule.fromJson(Map<String, dynamic>.from(decoded));
  }

  factory ComicSourceRule.fromJson(Map<String, dynamic> json) {
    final key = (json['key'] ?? '').toString().trim();
    if (!_keyPattern.hasMatch(key)) {
      throw FormatException(
        '规则源 key 不合法（需 2-32 位小写字母/数字/下划线/连字符）：$key',
      );
    }

    final name = (json['name'] ?? '').toString().trim();
    if (name.isEmpty) {
      throw const FormatException('规则源缺少 name 字段');
    }

    final baseUrl = (json['baseUrl'] ?? '').toString().trim();
    final uri = Uri.tryParse(baseUrl);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) {
      throw FormatException('规则源 baseUrl 必须是有效的 http/https 地址：$baseUrl');
    }

    final version = (json['version'] ?? '1.0.0').toString().trim();
    final description = (json['description'] ?? '').toString().trim();

    Map<String, dynamic>? transform;
    final rawTransform = json['imageTransform'];
    if (rawTransform is Map) {
      transform = Map<String, dynamic>.from(rawTransform);
    }

    return ComicSourceRule(
      key: key,
      name: name,
      baseUrl: baseUrl,
      version: version.isEmpty ? '1.0.0' : version,
      description: description,
      headers: _toStringMap(json['headers']),
      home: _parseEndpoint(json['home']),
      search: _parseEndpoint(json['search']),
      detail: _parseEndpoint(json['detail']),
      pages: _parseEndpoint(json['pages']),
      imageTransform: transform,
    );
  }

  static RuleEndpointSpec? _parseEndpoint(Object? raw) {
    if (raw == null) return null;
    if (raw is! Map) {
      throw const FormatException('接口规则必须是 JSON 对象');
    }
    return RuleEndpointSpec.fromJson(Map<String, dynamic>.from(raw));
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'key': key,
        'name': name,
        'baseUrl': baseUrl,
        'version': version,
        if (description.isNotEmpty) 'description': description,
        if (headers.isNotEmpty) 'headers': headers,
        if (home != null) 'home': home!.toJson(),
        if (search != null) 'search': search!.toJson(),
        if (detail != null) 'detail': detail!.toJson(),
        if (pages != null) 'pages': pages!.toJson(),
        if (imageTransform != null) 'imageTransform': imageTransform,
      };

  String toJsonString() => jsonEncode(toJson());
}

class _RuleBaseComic extends BaseComic {
  const _RuleBaseComic({
    required this.id,
    required this.title,
    required this.subTitle,
    required this.cover,
    required this.tags,
    required this.description,
  });

  @override
  final String id;

  @override
  final String title;

  @override
  final String subTitle;

  @override
  final String cover;

  @override
  final List<String> tags;

  @override
  final String description;

  @override
  bool get enableTagsTranslation => false;
}

/// Executes a [ComicSourceRule] and adapts its endpoints into a [ComicSource].
class DeclarativeRuleSourceAdapter extends ComicSourceAdapter {
  DeclarativeRuleSourceAdapter(this.rule, {Dio? dio})
    : _dio = dio ??
          Dio(
            BaseOptions(
              baseUrl: rule.baseUrl,
              headers: rule.headers,
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 20),
            ),
          );

  final ComicSourceRule rule;
  final Dio _dio;

  @override
  List<SourceEndpointCandidate> get endpointCandidates =>
      <SourceEndpointCandidate>[
        SourceEndpointCandidate(
          url: rule.baseUrl,
          label: rule.name,
          kind: EndpointKind.api,
          headers: rule.headers,
        ),
      ];

  @override
  SourceDescriptor get descriptor => SourceDescriptor(
        key: rule.key,
        name: rule.name,
        version: rule.version,
        kind: SourceAdapterKind.rule,
        description: rule.description.isEmpty
            ? 'JSON 声明式规则源（${rule.baseUrl}）'
            : rule.description,
        capabilities: SourceCapabilities(
          supportsHome: rule.home != null,
          supportsSearch: rule.search != null,
          hasImageTransform: rule.imageTransform != null,
        ),
        removable: true,
      );

  @override
  ComicSource buildSource() {
    return ComicSource.named(
      key: rule.key,
      name: rule.name,
      version: rule.version,
      filePath: 'rule:${rule.key}',
      url: rule.baseUrl,
      loadHomeSections: rule.home != null ? _loadHomeSections : null,
      searchPageData: rule.search != null
          ? SearchPageData.named(loadPage: _search)
          : null,
      loadComicInfo: rule.detail != null ? _loadDetail : null,
      loadComicPages: rule.pages != null ? _loadPages : null,
      getImageLoadingConfig: _buildImageConfig,
      getThumbnailLoadingConfig: rule.headers.isEmpty
          ? null
          : (_) => Map<String, dynamic>.from(rule.headers),
    );
  }

  Future<Res<List<SourceContentSection>>> _loadHomeSections() async {
    final spec = rule.home;
    if (spec == null) return const Res.error('未配置首页规则');
    try {
      final payload = await _requestJson(spec, const <String, String>{});
      final comics = _parseComicList(payload, spec);
      return Res(<SourceContentSection>[
        SourceContentSection(
          key: 'home',
          title: '${rule.name} 推荐',
          comics: comics,
        ),
      ]);
    } catch (error) {
      return Res.error('规则源首页加载失败：$error');
    }
  }

  Future<Res<List<BaseComic>>> _search(
    String keyword,
    int page,
    List<String> options,
  ) async {
    final spec = rule.search;
    if (spec == null) return const Res.error('未配置搜索规则');
    try {
      final payload = await _requestJson(spec, <String, String>{
        'keyword': Uri.encodeQueryComponent(keyword),
        'page': page.toString(),
      });
      final comics = _parseComicList(payload, spec);
      return Res(comics);
    } catch (error) {
      return Res.error('规则源搜索失败：$error');
    }
  }

  Future<Res<ComicInfoData>> _loadDetail(String id) async {
    final spec = rule.detail;
    if (spec == null) return const Res.error('未配置详情规则');
    try {
      final payload = await _requestJson(spec, <String, String>{
        'id': Uri.encodeComponent(id),
      });
      final root = spec.itemsPath.isEmpty
          ? payload
          : JsonPathExtractor.extract(payload, spec.itemsPath);
      if (root is! Map) {
        return const Res.error('规则源详情返回格式不正确');
      }

      final fields = spec.fieldMap;
      final title = JsonPathExtractor.extractString(
        root,
        fields['title'] ?? 'title',
        fallback: id,
      );
      final subTitle = JsonPathExtractor.extractString(
        root,
        fields['subTitle'] ?? fields['author'] ?? 'author',
      );
      final cover = _resolveUrl(
        JsonPathExtractor.extractString(root, fields['cover'] ?? 'cover'),
      );
      final description = JsonPathExtractor.extractString(
        root,
        fields['description'] ?? 'description',
      );

      final rawTags = JsonPathExtractor.extract(root, fields['tags'] ?? 'tags');
      final tags = _parseTags(rawTags);

      final rawChapters = JsonPathExtractor.extract(
        root,
        fields['chapters'] ?? 'chapters',
      );
      final chapterMap = <String, String>{};
      final chapterList = <ComicChapter>[];
      _parseChapters(
        rawChapters,
        idField: fields['chapterId'] ?? 'id',
        titleField: fields['chapterTitle'] ?? 'title',
        outMap: chapterMap,
        outList: chapterList,
      );

      return Res(
        ComicInfoData.snapshot(
          title: title,
          subTitle: subTitle,
          cover: cover,
          description: description,
          tags: tags,
          chapters: chapterMap.isEmpty ? null : chapterMap,
          thumbnails: null,
          sourceKey: rule.key,
          comicId: id,
          chapterList: chapterList,
        ),
      );
    } catch (error) {
      return Res.error('规则源详情加载失败：$error');
    }
  }

  Future<Res<List<String>>> _loadPages(String id, String? ep) async {
    final spec = rule.pages;
    if (spec == null) return const Res.error('未配置章节图片规则');
    try {
      final payload = await _requestJson(spec, <String, String>{
        'id': Uri.encodeComponent(id),
        'ep': Uri.encodeComponent(ep ?? ''),
      });
      final items = JsonPathExtractor.extractList(payload, spec.itemsPath);
      final urlPath = spec.fieldMap['url'] ?? '';
      final urls = <String>[];
      for (final item in items) {
        final rawUrl = item is String
            ? item.trim()
            : JsonPathExtractor.extractString(item, urlPath.isEmpty ? 'url' : urlPath);
        final resolved = _resolveUrl(rawUrl);
        if (resolved.isNotEmpty) {
          urls.add(resolved);
        }
      }
      return Res(urls);
    } catch (error) {
      return Res.error('规则源图片列表加载失败：$error');
    }
  }

  Map<String, dynamic> _buildImageConfig(
    String imageKey,
    String comicId,
    String epId,
  ) {
    final resolvedUrl = _resolveUrl(imageKey);
    final config = <String, dynamic>{
      'url': resolvedUrl,
      'cacheKey': '${rule.key}|$comicId|$epId|$resolvedUrl',
      if (rule.headers.isNotEmpty) 'headers': rule.headers,
    };

    final transform = rule.imageTransform;
    if (transform != null && transform.isNotEmpty) {
      final pathSegments = Uri.tryParse(resolvedUrl)?.pathSegments;
      final imageName = (pathSegments != null && pathSegments.isNotEmpty)
          ? p.basenameWithoutExtension(pathSegments.last)
          : p.basenameWithoutExtension(resolvedUrl);
      config['transform'] = <String, dynamic>{
        ...transform,
        'episodeId': epId,
        'imageName': imageName,
      };
    }
    return config;
  }

  Future<Object?> _requestJson(
    RuleEndpointSpec spec,
    Map<String, String> vars,
  ) async {
    var path = spec.path;
    vars.forEach((key, value) {
      path = path.replaceAll('{$key}', value);
    });

    final mergedHeaders = <String, dynamic>{
      ...rule.headers,
      ...spec.headers,
    };
    final response = await _dio.request<dynamic>(
      path,
      options: Options(
        method: spec.method,
        headers: mergedHeaders.isEmpty ? null : mergedHeaders,
        responseType: ResponseType.json,
      ),
    );
    final data = response.data;
    if (data is String && data.trim().isNotEmpty) {
      return jsonDecode(data);
    }
    return data;
  }

  List<BaseComic> _parseComicList(Object? payload, RuleEndpointSpec spec) {
    final rawItems = JsonPathExtractor.extractList(payload, spec.itemsPath);
    final fields = spec.fieldMap;
    final idPath = fields['id'] ?? 'id';
    final titlePath = fields['title'] ?? 'title';
    final subTitlePath = fields['subTitle'] ?? fields['author'] ?? 'subTitle';
    final coverPath = fields['cover'] ?? 'cover';
    final descPath = fields['description'] ?? 'description';
    final tagsPath = fields['tags'] ?? 'tags';

    final comics = <BaseComic>[];
    for (final raw in rawItems) {
      if (raw is! Map) continue;
      final comicId = JsonPathExtractor.extractString(raw, idPath);
      final title = JsonPathExtractor.extractString(raw, titlePath);
      if (comicId.isEmpty || title.isEmpty) continue;
      final tagsRaw = JsonPathExtractor.extract(raw, tagsPath);
      final tags = tagsRaw is List
          ? tagsRaw.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList()
          : const <String>[];
      comics.add(
        _RuleBaseComic(
          id: comicId,
          title: title,
          subTitle: JsonPathExtractor.extractString(raw, subTitlePath),
          cover: _resolveUrl(JsonPathExtractor.extractString(raw, coverPath)),
          tags: tags,
          description: JsonPathExtractor.extractString(raw, descPath),
        ),
      );
    }
    return comics;
  }

  Map<String, List<String>> _parseTags(Object? raw) {
    if (raw is List) {
      final list = raw
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList(growable: false);
      return list.isEmpty ? const <String, List<String>>{} : {'标签': list};
    }
    if (raw is Map) {
      final out = <String, List<String>>{};
      for (final entry in raw.entries) {
        final key = entry.key.toString().trim();
        if (key.isEmpty || entry.value is! List) continue;
        final values = (entry.value as List)
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList(growable: false);
        if (values.isNotEmpty) out[key] = values;
      }
      return out;
    }
    return const <String, List<String>>{};
  }

  void _parseChapters(
    Object? raw, {
    required String idField,
    required String titleField,
    required Map<String, String> outMap,
    required List<ComicChapter> outList,
  }) {
    if (raw is List) {
      var order = 1;
      for (final item in raw) {
        if (item is Map) {
          final id = JsonPathExtractor.extractString(item, idField);
          final title = JsonPathExtractor.extractString(
            item,
            titleField,
            fallback: '第 $order 话',
          );
          if (id.isEmpty) continue;
          outMap[id] = title;
          outList.add(ComicChapter(id: id, title: title, order: order));
          order++;
        } else if (item is String && item.trim().isNotEmpty) {
          final id = item.trim();
          outMap[id] = id;
          outList.add(ComicChapter(id: id, title: id, order: order));
          order++;
        }
      }
      return;
    }

    if (raw is Map) {
      var order = 1;
      for (final entry in raw.entries) {
        final id = entry.key.toString().trim();
        final title = entry.value?.toString().trim() ?? id;
        if (id.isEmpty) continue;
        outMap[id] = title.isEmpty ? id : title;
        outList.add(ComicChapter(id: id, title: outMap[id]!, order: order));
        order++;
      }
    }
  }

  String _resolveUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final parsed = Uri.tryParse(trimmed);
    if (parsed != null && (parsed.scheme == 'http' || parsed.scheme == 'https')) {
      return trimmed;
    }
    return Uri.parse(rule.baseUrl).resolve(trimmed).toString();
  }
}

Map<String, String> _toStringMap(Object? raw) {
  if (raw is! Map) return const <String, String>{};
  final map = <String, String>{};
  for (final entry in raw.entries) {
    if (entry.key == null || entry.value == null) continue;
    final k = entry.key.toString().trim();
    if (k.isNotEmpty) {
      map[k] = entry.value.toString();
    }
  }
  return map;
}
