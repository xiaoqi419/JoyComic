/// Network client for nHentai (REST API v2 primary, HTML fallback).
library;

import 'dart:convert';

import 'package:dio/dio.dart';

import '../doh_resolver.dart';
import '../res.dart';
import 'nhentai_models.dart';
import 'nhentai_parsing.dart';

const String nhentaiDefaultBaseUrl = 'https://nhentai.net';

const List<String> nhentaiBuiltInDomains = <String>[
  nhentaiDefaultBaseUrl,
];

const String _nhentaiUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/138.0.0.0 Safari/537.36';

const String nhentaiCloudflareMessage =
    'nHentai 触发了 Cloudflare 人机验证，请在浏览器/WebView 中手动完成验证后同步 Cookie 重试';

const List<String> nhentaiDefaultImageServers = <String>[
  'https://i1.nhentai.net',
  'https://i2.nhentai.net',
  'https://i3.nhentai.net',
  'https://i4.nhentai.net',
];

const List<String> nhentaiDefaultThumbServers = <String>[
  'https://t1.nhentai.net',
  'https://t2.nhentai.net',
  'https://t3.nhentai.net',
  'https://t4.nhentai.net',
];

class NhentaiNetwork {
  NhentaiNetwork({Dio? dio, String? baseUrl})
    : _usesDefaultDio = dio == null,
      _baseUrl = _normalizeBase(baseUrl ?? nhentaiDefaultBaseUrl),
      _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 15),
              sendTimeout: const Duration(seconds: 15),
              headers: const <String, String>{'User-Agent': _nhentaiUserAgent},
            ),
          ) {
    attachResilientDns(_dio);
  }

  static final NhentaiNetwork instance = NhentaiNetwork();

  final Dio _dio;
  final bool _usesDefaultDio;
  String _baseUrl;
  String _cookieHeader = '';
  String _userAgent = _nhentaiUserAgent;
  List<String> _imageServers = List<String>.of(nhentaiDefaultImageServers);
  List<String> _thumbServers = List<String>.of(nhentaiDefaultThumbServers);
  bool _cdnLoaded = false;
  final Map<String, int> _tagIdCache = <String, int>{
    'language/chinese': 29963,
    'language/japanese': 6346,
    'language/english': 12227,
  };
  final Map<String, List<String>> _pageUrlsCache = <String, List<String>>{};

  String get baseUrl => _baseUrl;

  bool get hasCookies => _cookieHeader.isNotEmpty;

  String get userAgent => _userAgent;

  void setBaseUrl(String url) {
    final next = _normalizeBase(url);
    if (next.isNotEmpty) {
      _baseUrl = next;
    }
  }

  void setCookieHeader(String cookie) {
    _cookieHeader = cookie.trim();
  }

  void setUserAgent(String ua) {
    final trimmed = ua.trim();
    if (trimmed.isNotEmpty) {
      _userAgent = trimmed;
    }
  }

  void clearCookies() {
    _cookieHeader = '';
  }

  static String _normalizeBase(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return nhentaiDefaultBaseUrl;
    return trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
  }

  Map<String, String> imageHeaders() => <String, String>{
    'User-Agent': _userAgent,
    'Referer': '$_baseUrl/',
    if (_cookieHeader.isNotEmpty) 'Cookie': _cookieHeader,
  };

  /// Host-agnostic cache key so CDN mirrors (`i1..i4`, `t1..t4`) share cache.
  String mediaCacheKey(String url) {
    final trimmed = url.trim();
    final parsed = Uri.tryParse(trimmed);
    final path = (parsed != null && parsed.path.isNotEmpty)
        ? parsed.path
        : trimmed;
    return 'nh_img|$path';
  }

  /// Alternate CDN mirror URLs for a given nHentai image/thumbnail URL.
  List<String> mediaFallbackUrls(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || uri.host.isEmpty) return const <String>[];
    final lowerHost = uri.host.toLowerCase();
    if (!lowerHost.endsWith('.nhentai.net')) return const <String>[];
    final servers = lowerHost.startsWith('t') ? _thumbServers : _imageServers;
    final currentOrigin = '${uri.scheme}://${uri.host}';
    final fallbacks = <String>[];
    for (final base in servers) {
      if (base == currentOrigin) continue;
      final parsedBase = Uri.tryParse(base);
      if (parsedBase == null || parsedBase.host.isEmpty) continue;
      fallbacks.add(uri.replace(scheme: parsedBase.scheme, host: parsedBase.host).toString());
    }
    return fallbacks;
  }

  Future<void> _ensureCdnServers() async {
    if (_cdnLoaded) return;
    _cdnLoaded = true;
    final payload = await _getV2Json('$_baseUrl/api/v2/cdn');
    if (payload is! Map) return;
    final imgs = (payload['image_servers'] as List?)
        ?.map((e) => e.toString().trim())
        .where((e) => e.startsWith('http'))
        .toList(growable: false);
    if (imgs != null && imgs.isNotEmpty) _imageServers = imgs;
    final thumbs = (payload['thumb_servers'] as List?)
        ?.map((e) => e.toString().trim())
        .where((e) => e.startsWith('http'))
        .toList(growable: false);
    if (thumbs != null && thumbs.isNotEmpty) _thumbServers = thumbs;
  }

  Future<dynamic> _getV2Json(String url) async {
    try {
      final response = await DomainDnsResolver.instance.runWithDohRetry(
        Uri.parse(url),
        () => _dio.get<String>(
          url,
          options: Options(
            responseType: ResponseType.plain,
            headers: <String, String>{
              'User-Agent': _userAgent,
              'Accept': 'application/json',
              'Referer': '$_baseUrl/',
              if (_cookieHeader.isNotEmpty) 'Cookie': _cookieHeader,
            },
          ),
        ),
        enabled: _usesDefaultDio,
      );
      final body = (response.data ?? '').trim();
      if (body.isEmpty || (!body.startsWith('{') && !body.startsWith('['))) {
        return null;
      }
      return jsonDecode(body);
    } catch (_) {
      return null;
    }
  }

  Future<Res<String>> _get(String url) async {
    try {
      final response = await DomainDnsResolver.instance.runWithDohRetry(
        Uri.parse(url),
        () => _dio.get<String>(
          url,
          options: Options(
            responseType: ResponseType.plain,
            headers: <String, String>{
              'User-Agent': _userAgent,
              'Referer': '$_baseUrl/',
              'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
              if (_cookieHeader.isNotEmpty) 'Cookie': _cookieHeader,
            },
          ),
        ),
        enabled: _usesDefaultDio,
      );
      final body = response.data ?? '';
      if (isNhentaiCloudflareChallenge(response.statusCode, body)) {
        return const Res.error(nhentaiCloudflareMessage);
      }
      if (body.isEmpty) {
        return const Res.error('nHentai 响应内容为空');
      }
      return Res(body);
    } on DioException catch (e) {
      final statusCode = e.response?.statusCode;
      final body = e.response?.data?.toString() ?? '';
      if (isNhentaiCloudflareChallenge(statusCode, body) ||
          statusCode == 403 ||
          statusCode == 503) {
        return const Res.error(nhentaiCloudflareMessage);
      }
      return Res.error(e.message ?? e.type.name);
    } catch (e) {
      return Res.error(e.toString());
    }
  }

  Future<Res<NhentaiHomeData>> getHomePage({int page = 1}) async {
    final results = await Future.wait([
      _getV2Json('$_baseUrl/api/v2/galleries/popular'),
      _getV2Json('$_baseUrl/api/v2/galleries?page=$page'),
    ]);
    final popularJson = results[0];
    final latestJson = results[1];
    if (latestJson is Map<String, dynamic>) {
      final popular = popularJson is List
          ? parseNhentaiV2BriefList(
              popularJson,
              thumbBaseUrl: _thumbServers.first,
            )
          : const <NhentaiComicBrief>[];
      final parsedLatest = parseNhentaiV2PaginatedList(
        latestJson,
        thumbBaseUrl: _thumbServers.first,
      );
      return Res(
        NhentaiHomeData(
          popular: popular,
          latest: parsedLatest.comics,
          maxPage: parsedLatest.maxPage,
        ),
      );
    }

    final url = page <= 1 ? _baseUrl : '$_baseUrl/?page=$page';
    final res = await _get(url);
    if (res.error) return Res.fromErrorRes(res);
    try {
      return Res(parseNhentaiHomePage(res.data));
    } catch (e) {
      return Res.error('nHentai 首页解析失败: $e');
    }
  }

  Future<int?> _resolveTagId(String cleanPath) async {
    final normalized = cleanPath.replaceAll(RegExp(r'^/+|/+$'), '');
    if (normalized.isEmpty) return null;
    final cached = _tagIdCache[normalized];
    if (cached != null) return cached;
    final parts = normalized.split('/');
    if (parts.length != 2) return null;
    final type = Uri.encodeComponent(parts[0]);
    final slug = Uri.encodeComponent(parts[1]);
    final payload = await _getV2Json('$_baseUrl/api/v2/tags/$type/$slug');
    if (payload is Map && payload['id'] is num) {
      final id = (payload['id'] as num).toInt();
      _tagIdCache[normalized] = id;
      return id;
    }
    return null;
  }

  Future<Res<List<NhentaiComicBrief>>> getCategoryComics(
    String path,
    int page, {
    String sort = '',
  }) async {
    final cleanPath = path.startsWith('/') ? path : '/$path';
    final effectivePath = cleanPath == '/' ? '' : cleanPath;

    if (effectivePath.isEmpty) {
      final latestJson = await _getV2Json('$_baseUrl/api/v2/galleries?page=$page');
      if (latestJson is Map<String, dynamic>) {
        final parsed = parseNhentaiV2PaginatedList(
          latestJson,
          thumbBaseUrl: _thumbServers.first,
        );
        return Res(parsed.comics, subData: parsed.maxPage);
      }
    } else {
      final tagId = await _resolveTagId(effectivePath);
      if (tagId != null) {
        final sortValue = sort.replaceFirst(RegExp(r'^&?sort='), '');
        final sortQuery = sortValue.isEmpty
            ? ''
            : '&sort=${Uri.encodeQueryComponent(sortValue)}';
        final taggedJson = await _getV2Json(
          '$_baseUrl/api/v2/galleries/tagged?tag_id=$tagId&page=$page$sortQuery',
        );
        if (taggedJson is Map<String, dynamic>) {
          final parsed = parseNhentaiV2PaginatedList(
            taggedJson,
            thumbBaseUrl: _thumbServers.first,
          );
          return Res(parsed.comics, subData: parsed.maxPage);
        }
      }
    }

    final url = '$_baseUrl$effectivePath/?page=$page$sort';
    final res = await _get(url);
    if (res.error) return Res.fromErrorRes(res);
    try {
      final parsed = parseNhentaiListPage(res.data);
      return Res(parsed.comics, subData: parsed.maxPage);
    } catch (e) {
      return Res.error('nHentai 分类解析失败: $e');
    }
  }

  Future<Res<List<NhentaiComicBrief>>> search(
    String keyword,
    int page, {
    String sort = '',
  }) async {
    final trimmed = keyword.trim();
    if (page == 1 && trimmed.isNotEmpty) {
      final directPattern = RegExp(
        r'^(?:nh|nhentai|#)?\s*(\d+)$',
        caseSensitive: false,
      ).firstMatch(trimmed);
      if (directPattern != null) {
        final directId = directPattern.group(1)!;
        final detailRes = await getComicInfo(directId);
        if (!detailRes.error) {
          final info = detailRes.data;
          final lang = (info.tags['Languages'] ?? const <String>[]).join('/');
          return Res(<NhentaiComicBrief>[
            NhentaiComicBrief(
              id: info.id,
              title: info.title,
              cover: info.cover,
              tags: <String>[
                for (final entry in info.tags.entries) ...entry.value,
              ],
              language: lang,
            ),
          ], subData: 1);
        }
      }
    }

    final effectiveQuery = trimmed.isEmpty ? 'pages:>0' : trimmed;
    final sortValue = sort.replaceFirst(RegExp(r'^&?sort='), '');
    final sortQuery = sortValue.isEmpty
        ? ''
        : '&sort=${Uri.encodeQueryComponent(sortValue)}';
    final v2Search = await _getV2Json(
      '$_baseUrl/api/v2/search?query=${Uri.encodeQueryComponent(effectiveQuery)}&page=$page$sortQuery',
    );
    if (v2Search is Map<String, dynamic>) {
      final parsed = parseNhentaiV2PaginatedList(
        v2Search,
        thumbBaseUrl: _thumbServers.first,
      );
      return Res(parsed.comics, subData: parsed.maxPage);
    }

    final url =
        '$_baseUrl/search/?q=${Uri.encodeComponent(trimmed)}&page=$page$sort';
    final res = await _get(url);
    if (res.error) return Res.fromErrorRes(res);
    try {
      final parsed = parseNhentaiListPage(res.data);
      return Res(parsed.comics, subData: parsed.maxPage);
    } catch (e) {
      return Res.error('nHentai 搜索解析失败: $e');
    }
  }

  Future<Res<NhentaiComicDetail>> getComicInfo(String id) async {
    final cleanId = normalizeNhentaiId(id);
    if (cleanId.isEmpty) {
      return const Res.error('无效的 nHentai 编号');
    }
    await _ensureCdnServers();
    final results = await Future.wait([
      _getV2Json('$_baseUrl/api/v2/galleries/$cleanId'),
      _getV2Json('$_baseUrl/api/v2/galleries/$cleanId/related'),
    ]);
    final detailJson = results[0];
    final relatedJson = results[1];
    if (detailJson is Map<String, dynamic>) {
      final recommendations =
          (relatedJson is Map && relatedJson['result'] is List)
          ? parseNhentaiV2BriefList(
              relatedJson['result'] as List<dynamic>,
              thumbBaseUrl: _thumbServers.first,
            )
          : const <NhentaiComicBrief>[];
      final parsed = parseNhentaiV2Detail(
        detailJson,
        fallbackId: cleanId,
        recommendations: recommendations,
        thumbBaseUrl: _thumbServers.first,
        imageBaseUrl: _imageServers.first,
      );
      if (parsed.pageUrls.isNotEmpty) {
        _pageUrlsCache[cleanId] = List<String>.unmodifiable(parsed.pageUrls);
      }
      return Res(parsed.detail);
    }

    final res = await _get('$_baseUrl/g/$cleanId/');
    if (res.error) return Res.fromErrorRes(res);
    try {
      return Res(parseNhentaiDetailPage(res.data, cleanId));
    } catch (e) {
      return Res.error('nHentai 详情解析失败: $e');
    }
  }

  Future<Res<List<String>>> getImages(String id) async {
    final cleanId = normalizeNhentaiId(id);
    if (cleanId.isEmpty) {
      return const Res.error('无效的 nHentai 编号');
    }
    final cached = _pageUrlsCache[cleanId];
    if (cached != null && cached.isNotEmpty) {
      return Res(cached);
    }
    await _ensureCdnServers();
    final detailJson = await _getV2Json('$_baseUrl/api/v2/galleries/$cleanId');
    if (detailJson is Map<String, dynamic>) {
      final parsed = parseNhentaiV2Detail(
        detailJson,
        fallbackId: cleanId,
        thumbBaseUrl: _thumbServers.first,
        imageBaseUrl: _imageServers.first,
      );
      if (parsed.pageUrls.isNotEmpty) {
        _pageUrlsCache[cleanId] = List<String>.unmodifiable(parsed.pageUrls);
        return Res(parsed.pageUrls);
      }
    }

    final res = await _get('$_baseUrl/g/$cleanId/1/');
    if (res.error) return Res.fromErrorRes(res);
    try {
      final images = parseNhentaiReaderImages(res.data);
      if (images.isEmpty) {
        return const Res.error('未解析到 nHentai 阅读图片列表');
      }
      return Res(images);
    } catch (e) {
      return Res.error('nHentai 图片解析失败: $e');
    }
  }

  Future<Res<List<NhentaiComment>>> getComments(String id) async {
    final cleanId = normalizeNhentaiId(id);
    if (cleanId.isEmpty) {
      return const Res.error('无效的 nHentai 编号');
    }
    final v2Comments = await _getV2Json(
      '$_baseUrl/api/v2/galleries/$cleanId/comments',
    );
    if (v2Comments != null) {
      try {
        return Res(parseNhentaiCommentsJson(jsonEncode(v2Comments)));
      } catch (_) {}
    }

    final res = await _get('$_baseUrl/api/gallery/$cleanId/comments');
    if (res.error) return Res.fromErrorRes(res);
    try {
      return Res(parseNhentaiCommentsJson(res.data));
    } catch (e) {
      return Res.error('nHentai 评论解析失败: $e');
    }
  }
}
