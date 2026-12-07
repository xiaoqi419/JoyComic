/// Network client for nHentai.
library;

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
    final url = page <= 1 ? _baseUrl : '$_baseUrl/?page=$page';
    final res = await _get(url);
    if (res.error) return Res.fromErrorRes(res);
    try {
      return Res(parseNhentaiHomePage(res.data));
    } catch (e) {
      return Res.error('nHentai 首页解析失败: $e');
    }
  }

  Future<Res<List<NhentaiComicBrief>>> getCategoryComics(
    String path,
    int page, {
    String sort = '',
  }) async {
    final cleanPath = path.startsWith('/') ? path : '/$path';
    final effectivePath = cleanPath == '/' ? '' : cleanPath;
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
    if (page == 1) {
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
    final res = await _get('$_baseUrl/api/gallery/$cleanId/comments');
    if (res.error) return Res.fromErrorRes(res);
    try {
      return Res(parseNhentaiCommentsJson(res.data));
    } catch (e) {
      return Res.error('nHentai 评论解析失败: $e');
    }
  }
}
