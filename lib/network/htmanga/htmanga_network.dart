/// Network client for 绅士漫画 (Htmanga / Wnacg).
library;

import 'dart:convert';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';

import '../doh_resolver.dart';
import '../res.dart';
import 'htmanga_models.dart';
import 'htmanga_parsing.dart';

const String htmangaDefaultBaseUrl = 'https://www.wnacg.com';

const List<String> htmangaBuiltInDomains = <String>[
  'https://www.wnacg.com',
];

const String _htmangaUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/138.0.0.0 Safari/537.36';

class HtmangaNetwork {
  HtmangaNetwork({Dio? dio, String? baseUrl})
    : _usesDefaultDio = dio == null,
      _baseUrl = _normalizeBase(baseUrl ?? htmangaDefaultBaseUrl),
      _cookieJar = dio == null ? CookieJar() : null,
      _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 15),
              sendTimeout: const Duration(seconds: 15),
              headers: const <String, String>{'User-Agent': _htmangaUserAgent},
            ),
          ) {
    if (_cookieJar != null) {
      _dio.interceptors.add(CookieManager(_cookieJar));
    }
    attachResilientDns(_dio);
  }

  static final HtmangaNetwork instance = HtmangaNetwork();

  final Dio _dio;
  final bool _usesDefaultDio;
  final CookieJar? _cookieJar;
  String _baseUrl;

  String get baseUrl => _baseUrl;

  void setBaseUrl(String url) {
    final next = _normalizeBase(url);
    if (next.isNotEmpty) _baseUrl = next;
  }

  static String _normalizeBase(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return htmangaDefaultBaseUrl;
    return trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
  }

  Map<String, String> imageHeaders() => <String, String>{
    'User-Agent': _htmangaUserAgent,
    'Referer': '$_baseUrl/',
  };

  Future<Res<String>> _get(String url) async {
    try {
      final response = await DomainDnsResolver.instance.runWithDohRetry(
        Uri.parse(url),
        () => _dio.get<String>(
          url,
          options: Options(
            responseType: ResponseType.plain,
            headers: <String, String>{'User-Agent': _htmangaUserAgent},
          ),
        ),
        enabled: _usesDefaultDio,
      );
      final body = response.data;
      if (body == null) return const Res.error('响应内容为空');
      final realPath = response.realUri.toString();
      if (realPath.contains('users-login')) {
        return const Res.error('未登录或登录已过期');
      }
      return Res(body);
    } on DioException catch (e) {
      return Res.error(e.message ?? e.type.name);
    } catch (e) {
      return Res.error(e.toString());
    }
  }

  Future<Res<bool>> login(String account, String password) async {
    try {
      final response = await _dio.post<String>(
        '$_baseUrl/users-check_login.html',
        data:
            'login_name=${Uri.encodeComponent(account)}&login_pass=${Uri.encodeComponent(password)}',
        options: Options(
          responseType: ResponseType.plain,
          contentType: 'application/x-www-form-urlencoded; charset=UTF-8',
          headers: const <String, String>{'User-Agent': _htmangaUserAgent},
        ),
      );
      final raw = response.data ?? '';
      final jsonMap = jsonDecode(raw);
      if (jsonMap is Map && jsonMap['html'] is String) {
        final htmlText = jsonMap['html'] as String;
        if (htmlText.contains('登錄成功') || htmlText.contains('登录成功')) {
          return const Res(true);
        }
        return Res.error(htmlText);
      }
      return const Res.error('登录响应格式异常');
    } on DioException catch (e) {
      return Res.error(e.message ?? e.type.name);
    } catch (e) {
      return Res.error(e.toString());
    }
  }

  Future<void> logout() async {
    await _cookieJar?.delete(Uri.parse(_baseUrl));
  }

  Future<Res<HtHomePageData>> getHomePage() async {
    final res = await _get(_baseUrl);
    if (res.error) return Res.fromErrorRes(res);
    try {
      return Res(parseHtHomePage(res.data, _baseUrl));
    } catch (e) {
      return Res.error('绅士漫画首页解析失败: $e');
    }
  }

  Future<Res<List<HtComicBrief>>> getComicList(
    String pathOrUrl,
    int page, {
    bool searchPage = false,
  }) async {
    var target = pathOrUrl.startsWith('http')
        ? pathOrUrl
        : normalizeHtUrl(pathOrUrl, _baseUrl);
    if (page > 1) {
      if (target.contains('search')) {
        target = '$target&p=$page';
      } else if (target.contains('ranking')) {
        target = target.replaceAll('ranking', 'ranking-page-$page');
      } else if (target.contains('albums-')) {
        if (!target.contains('-')) {
          target = target.replaceAll('.html', '-.html');
        }
        target = target.replaceAll('index', '');
        final parts = target.split('albums-');
        if (parts.length == 2) {
          target = '${parts[0]}albums-index-page-$page${parts[1]}';
        }
      }
    }
    final res = await _get(target);
    if (res.error) return Res.fromErrorRes(res);
    try {
      final parsed = parseHtComicList(
        res.data,
        baseUrl: _baseUrl,
        searchPage: searchPage,
      );
      return Res(parsed.comics, subData: parsed.maxPage);
    } catch (e) {
      return Res.error('绅士漫画列表解析失败: $e');
    }
  }

  Future<Res<List<HtComicBrief>>> search(String keyword, int page) {
    final queryUrl =
        '$_baseUrl/search/?q=${Uri.encodeComponent(keyword)}&f=_all&s=create_time_DESC&syn=yes';
    return getComicList(queryUrl, page, searchPage: true);
  }

  Future<Res<HtComicInfo>> getComicInfo(String id) async {
    final cleanId = id.trim();
    final res = await _get('$_baseUrl/photos-index-page-1-aid-$cleanId.html');
    if (res.error) return Res.fromErrorRes(res);
    try {
      return Res(parseHtComicInfo(res.data, cleanId, _baseUrl));
    } catch (e) {
      return Res.error('绅士漫画详情解析失败: $e');
    }
  }

  Future<Res<List<String>>> getImages(String id) async {
    final cleanId = id.trim();
    final res = await _get('$_baseUrl/photos-gallery-aid-$cleanId.html');
    if (res.error) return Res.fromErrorRes(res);
    try {
      return Res(parseHtGalleryImages(res.data));
    } catch (e) {
      return Res.error('绅士漫画图片解析失败: $e');
    }
  }
}
