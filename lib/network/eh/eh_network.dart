/// Network client for E-Hentai / ExHentai.
library;

import 'package:dio/dio.dart';

import '../doh_resolver.dart';
import '../res.dart';
import 'eh_models.dart';
import 'eh_parsing.dart';

const String ehDefaultBaseUrl = 'https://e-hentai.org';
const String exHentaiBaseUrl = 'https://exhentai.org';

const List<String> ehBuiltInDomains = <String>[
  ehDefaultBaseUrl,
  exHentaiBaseUrl,
];

const String _ehUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/138.0.0.0 Safari/537.36';

class EhNetwork {
  EhNetwork({Dio? dio, String? baseUrl})
    : _usesDefaultDio = dio == null,
      _baseUrl = _normalizeBase(baseUrl ?? ehDefaultBaseUrl),
      _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 15),
              sendTimeout: const Duration(seconds: 15),
              headers: const <String, String>{'User-Agent': _ehUserAgent},
            ),
          ) {
    attachResilientDns(_dio);
  }

  static final EhNetwork instance = EhNetwork();

  final Dio _dio;
  final bool _usesDefaultDio;
  String _baseUrl;

  final Map<String, String> _cookies = <String, String>{'nw': '1'};
  final Map<String, List<String>> _cursorCache = <String, List<String>>{};
  final Map<String, List<String>> _readerLinksCache = <String, List<String>>{};
  final Map<String, List<String>> _chapterImagesCache = <String, List<String>>{};

  String get baseUrl => _baseUrl;

  bool get hasAuthCookies =>
      (_cookies['ipb_member_id']?.isNotEmpty ?? false) &&
      (_cookies['ipb_pass_hash']?.isNotEmpty ?? false);

  String? get memberId => _cookies['ipb_member_id'];

  void setBaseUrl(String url) {
    final next = _normalizeBase(url);
    if (next.isNotEmpty) {
      _baseUrl = next;
    }
  }

  void setCookies({
    String? memberId,
    String? passHash,
    String? igneous,
  }) {
    _cookies['nw'] = '1';
    if (memberId != null && memberId.trim().isNotEmpty) {
      _cookies['ipb_member_id'] = memberId.trim();
    }
    if (passHash != null && passHash.trim().isNotEmpty) {
      _cookies['ipb_pass_hash'] = passHash.trim();
    }
    if (igneous != null && igneous.trim().isNotEmpty) {
      _cookies['igneous'] = igneous.trim();
    }
  }

  void setCookieHeader(String rawCookie) {
    _cookies.clear();
    _cookies['nw'] = '1';
    for (final part in rawCookie.split(';')) {
      final idx = part.indexOf('=');
      if (idx <= 0) continue;
      final name = part.substring(0, idx).trim();
      final value = part.substring(idx + 1).trim();
      if (name.isNotEmpty && value.isNotEmpty) {
        _cookies[name] = value;
      }
    }
  }

  void logout() {
    _cookies
      ..clear()
      ..['nw'] = '1';
    if (_baseUrl == exHentaiBaseUrl) {
      _baseUrl = ehDefaultBaseUrl;
    }
  }

  String _cookieHeaderValue() {
    final entries = <String>[
      for (final entry in _cookies.entries) '${entry.key}=${entry.value}',
    ];
    return entries.join('; ');
  }

  Map<String, String> imageHeaders() => <String, String>{
    'User-Agent': _ehUserAgent,
    'Referer': '$_baseUrl/',
    'Cookie': _cookieHeaderValue(),
  };

  static String _normalizeBase(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return ehDefaultBaseUrl;
    return trimmed.endsWith('/')
        ? trimmed.substring(0, trimmed.length - 1)
        : trimmed;
  }

  String _galleryUrlFor(String idOrUrl) {
    if (idOrUrl.startsWith('http://') || idOrUrl.startsWith('https://')) {
      return idOrUrl;
    }
    final parsed = extractEhGidToken(idOrUrl);
    if (parsed != null) {
      return '$_baseUrl/g/${parsed.gid}/${parsed.token}/';
    }
    return '$_baseUrl/g/$idOrUrl/';
  }

  Future<Res<String>> _getHtml(String url) async {
    try {
      final response = await DomainDnsResolver.instance.runWithDohRetry(
        Uri.parse(url),
        () => _dio.get<String>(
          url,
          options: Options(
            responseType: ResponseType.plain,
            headers: <String, String>{
              'User-Agent': _ehUserAgent,
              'Referer': '$_baseUrl/',
              'Cookie': _cookieHeaderValue(),
            },
          ),
        ),
        enabled: _usesDefaultDio,
      );
      final body = response.data;
      if (body == null || body.isEmpty) {
        return const Res.error('E-Hentai 响应内容为空');
      }
      if (body.contains('Your IP address has been temporarily banned')) {
        return const Res.error('E-Hentai 请求过于频繁，IP 已被临时限制');
      }
      return Res(body);
    } on DioException catch (e) {
      return Res.error(e.message ?? e.type.name);
    } catch (e) {
      return Res.error(e.toString());
    }
  }

  Future<Res<EhGalleriesPage>> getGalleries(
    String url, {
    bool leaderboard = false,
  }) async {
    final res = await _getHtml(url);
    if (res.error) return Res.fromErrorRes(res);
    try {
      return Res(parseEhGalleryList(res.data, leaderboard: leaderboard));
    } catch (e) {
      return Res.error('E-Hentai 列表解析失败: $e');
    }
  }

  Future<Res<({List<EhGalleryBrief> popular, List<EhGalleryBrief> latest})>>
  getHomePage() async {
    final popularFuture = getGalleries('$_baseUrl/popular');
    final latestFuture = getGalleries('$_baseUrl/');
    final results = await Future.wait([popularFuture, latestFuture]);
    final popularRes = results[0];
    final latestRes = results[1];

    if (popularRes.error && latestRes.error) {
      return Res.fromErrorRes(latestRes);
    }
    return Res((
      popular: popularRes.error
          ? const <EhGalleryBrief>[]
          : popularRes.data.galleries,
      latest: latestRes.error
          ? const <EhGalleryBrief>[]
          : latestRes.data.galleries,
    ));
  }

  Future<Res<List<EhGalleryBrief>>> getCategoryGalleries(
    String categoryPath,
    int page,
  ) async {
    final normalizedPath = categoryPath.startsWith('/')
        ? categoryPath
        : '/$categoryPath';
    final isLeaderboard = normalizedPath.startsWith('/toplist.php');

    String targetUrl;
    if (isLeaderboard) {
      final zeroPage = page > 1 ? page - 1 : 0;
      targetUrl = '$_baseUrl$normalizedPath&p=$zeroPage';
    } else if (page <= 1) {
      targetUrl = normalizedPath == '/'
          ? '$_baseUrl/'
          : '$_baseUrl$normalizedPath';
      _cursorCache[normalizedPath] = <String>[targetUrl];
    } else {
      final cached = _cursorCache[normalizedPath];
      if (cached == null || cached.length < page) {
        return const Res<List<EhGalleryBrief>>(
          <EhGalleryBrief>[],
          subData: 1,
        );
      }
      targetUrl = cached[page - 1];
    }

    final res = await getGalleries(targetUrl, leaderboard: isLeaderboard);
    if (res.error) return Res.fromErrorRes(res);

    if (!isLeaderboard && res.data.nextUrl != null) {
      final cursors = _cursorCache.putIfAbsent(
        normalizedPath,
        () => <String>[targetUrl],
      );
      if (cursors.length == page) {
        cursors.add(res.data.nextUrl!);
      }
    }

    final hasMore = isLeaderboard
        ? res.data.galleries.isNotEmpty && page < 200
        : res.data.nextUrl != null;
    return Res(
      res.data.galleries,
      subData: hasMore ? page + 1 : page,
    );
  }

  Future<Res<List<EhGalleryBrief>>> search(String keyword, int page) async {
    final trimmed = keyword.trim();
    if (page == 1) {
      final direct = extractEhGidToken(trimmed);
      if (direct != null) {
        final infoRes = await getGalleryInfo('${direct.gid}/${direct.token}');
        if (!infoRes.error) {
          final info = infoRes.data;
          return Res(<EhGalleryBrief>[
            EhGalleryBrief(
              gid: info.gid,
              token: info.token,
              galleryUrl: info.galleryUrl,
              title: info.title,
              type: info.type,
              time: info.time,
              uploader: info.uploader,
              cover: info.cover,
              stars: info.stars,
              tags: <String>[
                for (final entry in info.tags.entries) ...entry.value,
              ],
              pages: info.totalPages,
            ),
          ], subData: 1);
        }
      }
    }

    final cacheKey = 'search:$trimmed';
    String targetUrl;
    if (page <= 1) {
      final normalizedQuery = trimmed.replaceAll(RegExp(r'\s+'), ' ');
      targetUrl = '$_baseUrl/?f_search=${Uri.encodeComponent(normalizedQuery)}';
      _cursorCache[cacheKey] = <String>[targetUrl];
    } else {
      final cached = _cursorCache[cacheKey];
      if (cached == null || cached.length < page) {
        return const Res<List<EhGalleryBrief>>(
          <EhGalleryBrief>[],
          subData: 1,
        );
      }
      targetUrl = cached[page - 1];
    }

    final res = await getGalleries(targetUrl);
    if (res.error) return Res.fromErrorRes(res);

    if (res.data.nextUrl != null) {
      final cursors = _cursorCache.putIfAbsent(
        cacheKey,
        () => <String>[targetUrl],
      );
      if (cursors.length == page) {
        cursors.add(res.data.nextUrl!);
      }
    }

    return Res(
      res.data.galleries,
      subData: res.data.nextUrl != null ? page + 1 : page,
    );
  }

  Future<Res<EhGalleryDetail>> getGalleryInfo(String idOrUrl) async {
    final galleryUrl = _galleryUrlFor(idOrUrl);
    final res = await _getHtml(galleryUrl);
    if (res.error) return Res.fromErrorRes(res);
    if (res.data.contains('Content Warning') &&
        res.data.contains('Never Warn Me Again')) {
      return const Res.error('Content Warning: 需要开启 nw=1 Cookie 后访问');
    }
    try {
      final detail = parseEhGalleryDetail(res.data, galleryUrl: galleryUrl);
      if (detail.readerLinks.isNotEmpty) {
        _readerLinksCache[galleryUrl] = detail.readerLinks;
      }
      return Res(detail);
    } catch (e) {
      return Res.error('E-Hentai 画廊详情解析失败: $e');
    }
  }

  Future<Res<List<EhComment>>> getComments(String idOrUrl) async {
    final baseGallery = _galleryUrlFor(idOrUrl);
    final url = baseGallery.contains('?')
        ? '$baseGallery&hc=1'
        : '$baseGallery?hc=1';
    final res = await _getHtml(url);
    if (res.error) return Res.fromErrorRes(res);
    try {
      return Res(parseEhComments(res.data));
    } catch (e) {
      return Res.error('E-Hentai 评论解析失败: $e');
    }
  }

  Future<Res<List<String>>> getChapterImages(
    String idOrUrl, {
    int pageIndex = 0,
  }) async {
    final baseGallery = _galleryUrlFor(idOrUrl);
    final pageUrl = pageIndex <= 0
        ? baseGallery
        : (baseGallery.contains('?')
            ? '$baseGallery&p=$pageIndex'
            : '$baseGallery?p=$pageIndex');
    final cachedImages = _chapterImagesCache[pageUrl];
    if (cachedImages != null && cachedImages.isNotEmpty) {
      return Res(cachedImages);
    }

    var readerLinks = _readerLinksCache[pageUrl];
    if (readerLinks == null || readerLinks.isEmpty) {
      final galleryRes = await _getHtml(pageUrl);
      if (galleryRes.error) return Res.fromErrorRes(galleryRes);
      readerLinks = parseEhReaderLinks(galleryRes.data);
      if (readerLinks.isNotEmpty) {
        _readerLinksCache[pageUrl] = readerLinks;
      }
    }
    if (readerLinks.isEmpty) {
      return const Res.error('未找到画廊图片分页链接');
    }

    final resolved = List<String?>.filled(readerLinks.length, null);
    const concurrency = 8;
    for (var start = 0; start < readerLinks.length; start += concurrency) {
      final end = (start + concurrency).clamp(0, readerLinks.length);
      final batch = <Future<void>>[];
      for (var i = start; i < end; i++) {
        final index = i;
        final readerUrl = readerLinks[index];
        batch.add(() async {
          final pageRes = await _getHtml(readerUrl);
          if (!pageRes.error) {
            final imgUrl = parseEhImageUrl(pageRes.data);
            if (imgUrl != null && imgUrl.isNotEmpty) {
              resolved[index] = imgUrl;
            }
          }
        }());
      }
      await Future.wait(batch);
    }

    final images = <String>[
      for (final item in resolved)
        if (item != null && item.isNotEmpty) item,
    ];
    if (images.isEmpty) {
      return const Res.error('无法解析 E-Hentai 原图地址');
    }
    _chapterImagesCache[pageUrl] = List<String>.unmodifiable(images);
    return Res(images);
  }
}
