/// Network client for Hitomi.la.
library;

import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../doh_resolver.dart';
import '../res.dart';
import 'hitomi_models.dart';
import 'hitomi_parsing.dart';
import 'hitomi_search.dart';

const String hitomiDefaultBaseDomain = 'gold-usergeneratedcontent.net';

const List<String> hitomiBuiltInDomains = <String>[
  'gold-usergeneratedcontent.net',
];

const String _hitomiUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/138.0.0.0 Safari/537.36';

class HitomiNetwork {
  HitomiNetwork({Dio? dio, String? baseDomain})
    : _usesDefaultDio = dio == null,
      _baseDomain = _normalizeDomain(baseDomain ?? hitomiDefaultBaseDomain),
      _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 10),
              sendTimeout: const Duration(seconds: 10),
              headers: const <String, String>{
                'User-Agent': _hitomiUserAgent,
                'Referer': 'https://hitomi.la/',
              },
            ),
          ) {
    attachResilientDns(_dio);
  }

  static final HitomiNetwork instance = HitomiNetwork();

  final Dio _dio;
  final bool _usesDefaultDio;
  String _baseDomain;
  HitomiGgResolver? _cachedGg;
  DateTime? _ggFetchedAt;
  HitomiSearchEngine? _searchEngine;

  String get baseDomain => _baseDomain;

  void setBaseDomain(String domain) {
    final clean = _normalizeDomain(domain);
    if (clean.isNotEmpty) {
      _baseDomain = clean;
      _cachedGg = null;
    }
  }

  static String _normalizeDomain(String raw) {
    var s = raw.trim();
    if (s.startsWith('https://') || s.startsWith('http://')) {
      s = Uri.tryParse(s)?.host ?? s;
    }
    if (s.startsWith('ltn.')) s = s.substring(4);
    return s.isEmpty ? hitomiDefaultBaseDomain : s;
  }

  Map<String, String> imageHeaders() => const <String, String>{
    'User-Agent': _hitomiUserAgent,
    'Referer': 'https://hitomi.la/',
  };

  Future<Response<T>> _resilientGet<T>(String url, Options options) =>
      DomainDnsResolver.instance.runWithDohRetry(
        Uri.parse(url),
        () => _dio.get<T>(url, options: options),
        enabled: _usesDefaultDio,
      );

  Future<Res<({List<int> ids, int maxPage})>> fetchNozomiIds(
    String path, {
    int page = 1,
    int pageSize = 20,
  }) async {
    final safePage = page < 1 ? 1 : page;
    final start = (safePage - 1) * pageSize * 4;
    final end = start + pageSize * 4 - 1;
    final url = path.startsWith('http')
        ? path
        : 'https://ltn.$_baseDomain/${path.startsWith('/') ? path.substring(1) : path}';
    try {
      final response = await _resilientGet<List<int>>(
        url,
        Options(
          responseType: ResponseType.bytes,
          headers: <String, String>{
            'User-Agent': _hitomiUserAgent,
            'Referer': 'https://hitomi.la/',
            'Range': 'bytes=$start-$end',
          },
        ),
      );
      final bytes = Uint8List.fromList(response.data ?? const <int>[]);
      final ids = parseNozomiIds(bytes);
      final totalBytes = parseContentRangeTotal(
        response.headers.value('content-range') ??
            response.headers.value('Content-Range'),
      );
      final maxPage = totalBytes == null || totalBytes <= 0
          ? (ids.isEmpty ? safePage : safePage + 1)
          : (totalBytes / (pageSize * 4)).ceil();
      return Res((ids: ids, maxPage: maxPage < 1 ? 1 : maxPage));
    } on DioException catch (e) {
      return Res.error(e.message ?? e.type.name);
    } catch (e) {
      return Res.error(e.toString());
    }
  }

  Future<Res<HitomiComicBrief>> getComicInfoBrief(String id) async {
    final cleanId = extractHitomiId(id);
    try {
      final response = await _resilientGet<String>(
        'https://ltn.$_baseDomain/galleryblock/$cleanId.html',
        Options(
          responseType: ResponseType.plain,
          headers: imageHeaders(),
        ),
      );
      final html = response.data;
      if (html == null || html.isEmpty) {
        return const Res.error('Hitomi 作品简介为空');
      }
      return Res(parseHitomiGalleryBlock(html, cleanId, _baseDomain));
    } on DioException catch (e) {
      return Res.error(e.message ?? e.type.name);
    } catch (e) {
      return Res.error(e.toString());
    }
  }

  Future<Res<List<HitomiComicBrief>>> fetchNozomiPage(
    String path, {
    int page = 1,
    int pageSize = 20,
  }) async {
    final idRes = await fetchNozomiIds(path, page: page, pageSize: pageSize);
    if (idRes.error) return Res.fromErrorRes(idRes);
    final ids = idRes.data.ids;
    final results = <HitomiComicBrief>[];
    for (var i = 0; i < ids.length; i += 5) {
      final batch = ids.skip(i).take(5);
      final loaded = await Future.wait([
        for (final id in batch) getComicInfoBrief(id.toString()),
      ]);
      for (final item in loaded) {
        if (!item.error) results.add(item.data);
      }
    }
    return Res(results, subData: idRes.data.maxPage);
  }

  Future<Res<HitomiComic>> getComicInfo(String target) async {
    final id = extractHitomiId(target);
    final briefRes = await getComicInfoBrief(id);
    if (briefRes.error) return Res.fromErrorRes(briefRes);
    try {
      final jsRes = await _resilientGet<String>(
        'https://ltn.$_baseDomain/galleries/$id.js',
        Options(
          responseType: ResponseType.plain,
          headers: imageHeaders(),
        ),
      );
      final payload = jsRes.data;
      if (payload == null || payload.isEmpty) {
        return const Res.error('Hitomi 画廊信息为空');
      }
      return Res(parseHitomiGalleryJs(payload, briefRes.data, _baseDomain));
    } on DioException catch (e) {
      return Res.error(e.message ?? e.type.name);
    } catch (e) {
      return Res.error(e.toString());
    }
  }

  Future<HitomiGgResolver> _resolveGg(String galleryId) async {
    final now = DateTime.now();
    if (_cachedGg != null &&
        _ggFetchedAt != null &&
        now.difference(_ggFetchedAt!).inMinutes < 10) {
      return _cachedGg!;
    }
    final response = await _resilientGet<String>(
      'https://ltn.$_baseDomain/gg.js',
      Options(
        responseType: ResponseType.plain,
        headers: <String, String>{
          'User-Agent': _hitomiUserAgent,
          'Referer': 'https://hitomi.la/reader/$galleryId.html',
        },
      ),
    );
    final parsed = HitomiGgResolver.parse(response.data ?? '');
    _cachedGg = parsed;
    _ggFetchedAt = now;
    return parsed;
  }

  Future<Res<List<String>>> getImageUrls(String target) async {
    final comicRes = await getComicInfo(target);
    if (comicRes.error) return Res.fromErrorRes(comicRes);
    try {
      final gg = await _resolveGg(comicRes.data.id);
      final urls = <String>[
        for (final file in comicRes.data.files)
          gg.urlFromHash(file, _baseDomain),
      ];
      return Res(urls);
    } catch (e) {
      return Res.error('Hitomi 图片地址解析失败: $e');
    }
  }

  HitomiSearchEngine get _search => _searchEngine ??= HitomiSearchEngine(
    fetchPlain: (url) async {
      try {
        final r = await _resilientGet<String>(
          url,
          Options(
            responseType: ResponseType.plain,
            headers: const <String, String>{
              'User-Agent': _hitomiUserAgent,
              'Referer': 'https://hitomi.la/search.html',
            },
          ),
        );
        return r.data;
      } on DioException catch (e) {
        if (e.response?.statusCode == 404) return null;
        rethrow;
      }
    },
    fetchRange: (url, start, end) async {
      try {
        final r = await _resilientGet<List<int>>(
          url,
          Options(
            responseType: ResponseType.bytes,
            headers: <String, String>{
              'User-Agent': _hitomiUserAgent,
              'Referer': 'https://hitomi.la/search.html',
              'Origin': 'https://hitomi.la',
              'Range': 'bytes=$start-$end',
            },
          ),
        );
        final data = r.data;
        if (data == null || data.isEmpty) return null;
        return data is Uint8List ? data : Uint8List.fromList(data);
      } on DioException catch (e) {
        if (e.response?.statusCode == 404) return null;
        rethrow;
      }
    },
    fetchNozomi: (path) async {
      DioException? lastError;
      final normalized = path.startsWith('/') ? path.substring(1) : path;
      final candidates = normalized.startsWith('n/')
          ? <String>[normalized]
          : <String>['n/$normalized', normalized];
      for (final candidate in candidates) {
        try {
          final url = 'https://ltn.$_baseDomain/$candidate';
          final response = await _resilientGet<List<int>>(
            url,
            Options(
              responseType: ResponseType.bytes,
              headers: const <String, String>{
                'User-Agent': _hitomiUserAgent,
                'Referer': 'https://hitomi.la/',
              },
            ),
          );
          final bytes = Uint8List.fromList(response.data ?? const <int>[]);
          final ids = parseNozomiIds(bytes);
          if (ids.isNotEmpty) return ids;
        } on DioException catch (e) {
          if (e.response?.statusCode == 404) {
            continue;
          }
          lastError = e;
        }
      }
      if (lastError != null) {
        throw lastError;
      }
      return null;
    },
  );

  Future<Res<List<HitomiComicBrief>>> search(String keyword, int page) async {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) {
      return fetchNozomiPage('index-chinese.nozomi', page: page);
    }
    final lower = trimmed.toLowerCase();
    if (trimmed == '中文' || trimmed == '汉化' || trimmed == '漢化' || lower == 'chinese') {
      return fetchNozomiPage('index-chinese.nozomi', page: page);
    }
    if (trimmed == '日语' || trimmed == '日語' || trimmed == '日本語' || lower == 'japanese') {
      return fetchNozomiPage('index-japanese.nozomi', page: page);
    }
    if (trimmed == '英语' || trimmed == '英語' || lower == 'english') {
      return fetchNozomiPage('index-english.nozomi', page: page);
    }
    if (RegExp(r'^\d+$').hasMatch(trimmed) ||
        trimmed.contains('hitomi.la')) {
      final brief = await getComicInfoBrief(trimmed);
      if (brief.error) return Res.fromErrorRes(brief);
      return Res(<HitomiComicBrief>[brief.data], subData: 1);
    }

    try {
      const pageSize = 20;
      final safePage = page < 1 ? 1 : page;
      final allIds = await _search.searchIds(trimmed, baseDomain: _baseDomain);
      if (allIds.isEmpty) {
        return const Res<List<HitomiComicBrief>>(<HitomiComicBrief>[], subData: 1);
      }
      final maxPage = ((allIds.length + pageSize - 1) ~/ pageSize).clamp(
        1,
        1 << 30,
      );
      if (safePage > maxPage) {
        return Res<List<HitomiComicBrief>>(const <HitomiComicBrief>[], subData: maxPage);
      }
      final start = (safePage - 1) * pageSize;
      final pageIds = allIds.skip(start).take(pageSize).toList(growable: false);
      final results = <HitomiComicBrief>[];
      String? firstBriefError;
      for (var i = 0; i < pageIds.length; i += 10) {
        final batch = pageIds.skip(i).take(10);
        final loaded = await Future.wait([
          for (final id in batch) getComicInfoBrief(id.toString()),
        ]);
        for (final item in loaded) {
          if (item.error) {
            firstBriefError ??= item.errorMessage;
          } else {
            results.add(item.data);
          }
        }
      }
      if (pageIds.isNotEmpty && results.isEmpty && firstBriefError != null) {
        return Res.error(firstBriefError);
      }
      return Res(results, subData: maxPage);
    } on DioException catch (e) {
      return Res.error(e.message ?? e.type.name);
    } catch (e) {
      return Res.error(e.toString());
    }
  }
}
