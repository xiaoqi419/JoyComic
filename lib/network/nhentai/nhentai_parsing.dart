/// Pure HTML/JSON parsers for nHentai.
library;

import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import 'nhentai_models.dart';

final RegExp _nhDigitsReg = RegExp(r'\d+');
final RegExp _nhWindowGalleryReg = RegExp(
  r'window\._gallery\s*=\s*JSON\.parse\(\s*"((?:\\.|[^"\\])*)"\s*\)',
);
final RegExp _nhCsrfReg = RegExp(r'''csrf_token\s*:\s*["']([^"']+)["']''');

/// Detects Cloudflare challenge responses (HTTP 403/503 or challenge markup).
bool isNhentaiCloudflareChallenge(int? statusCode, String body) {
  final lower = body.toLowerCase();
  final hasMarker =
      lower.contains('just a moment') ||
      lower.contains('cf-browser-verification') ||
      lower.contains('challenge-platform') ||
      lower.contains('cf_chl_opt');
  if (hasMarker) return true;
  if ((statusCode == 403 || statusCode == 503) &&
      (lower.contains('cloudflare') || lower.contains('attention required'))) {
    return true;
  }
  return false;
}

/// Normalizes inputs like `nh123456`, `nhentai123456`, `#123456`, `/g/123456/` -> `123456`.
String normalizeNhentaiId(String raw) {
  final trimmed = raw.trim();
  final match = _nhDigitsReg.firstMatch(trimmed);
  return match?.group(0) ?? '';
}

String _normalizeNhImageUrl(String url) {
  final trimmed = url.trim();
  if (trimmed.isEmpty) return '';
  if (trimmed.startsWith('//')) return 'https:$trimmed';
  return trimmed;
}

String _resolveNhImgSrc(dom.Element? img) {
  if (img == null) return '';
  final dataSrc = (img.attributes['data-src'] ?? '').trim();
  final src = (img.attributes['src'] ?? '').trim();
  if (src.isEmpty || src.startsWith('data:')) {
    return _normalizeNhImageUrl(dataSrc.isNotEmpty ? dataSrc : src);
  }
  return _normalizeNhImageUrl(src);
}

String _languageFromDataTags(String rawTags) {
  final tagTokens = rawTags.split(RegExp(r'\s+')).toSet();
  if (tagTokens.contains('29963')) return '中文';
  if (tagTokens.contains('6346')) return '日本語';
  if (tagTokens.contains('12227')) return 'English';
  return '';
}

int _extractMaxPage(dom.Document document) {
  final lastHref = document
      .querySelector('section.pagination > a.last')
      ?.attributes['href'];
  if (lastHref != null) {
    final parsed = int.tryParse(normalizeNhentaiId(lastHref));
    if (parsed != null && parsed > 0) return parsed;
  }
  var maxPage = 1;
  for (final a in document.querySelectorAll('section.pagination a.page')) {
    final parsed = int.tryParse(a.text.trim());
    if (parsed != null && parsed > maxPage) {
      maxPage = parsed;
    }
  }
  return maxPage;
}

/// Parses a single `div.gallery` card element.
NhentaiComicBrief? parseNhentaiGalleryCard(dom.Element element) {
  final anchor = element.querySelector('a.cover[href]') ?? element.querySelector('a[href]');
  final href = anchor?.attributes['href'] ?? '';
  final id = normalizeNhentaiId(href);
  if (id.isEmpty) return null;

  final cover = _resolveNhImgSrc(element.querySelector('img'));
  final title = (element.querySelector('div.caption')?.text ?? '').trim();
  if (title.isEmpty) return null;

  final dataTags = element.attributes['data-tags'] ?? '';
  final language = _languageFromDataTags(dataTags);
  final tags = <String>[
    if (language.isNotEmpty) language,
  ];
  return NhentaiComicBrief(
    id: id,
    title: title,
    cover: cover,
    tags: tags,
    language: language,
  );
}

/// Parses the nHentai home page (`popular` + `latest` + `maxPage`).
NhentaiHomeData parseNhentaiHomePage(String html) {
  final document = html_parser.parse(html);
  final popular = <NhentaiComicBrief>[];
  for (final el in document.querySelectorAll(
    'div.container.index-container.index-popular div.gallery',
  )) {
    final item = parseNhentaiGalleryCard(el);
    if (item != null) popular.add(item);
  }

  final popularIds = <String>{for (final item in popular) item.id};
  final latest = <NhentaiComicBrief>[];
  for (final el in document.querySelectorAll(
    'div.container.index-container:not(.index-popular) div.gallery',
  )) {
    final item = parseNhentaiGalleryCard(el);
    if (item != null && !popularIds.contains(item.id)) {
      latest.add(item);
    }
  }
  if (latest.isEmpty) {
    for (final el in document.querySelectorAll('div.gallery')) {
      final item = parseNhentaiGalleryCard(el);
      if (item != null && !popularIds.contains(item.id)) {
        latest.add(item);
      }
    }
  }

  return NhentaiHomeData(
    popular: popular,
    latest: latest,
    maxPage: _extractMaxPage(document),
  );
}

/// Parses a search or category gallery list page.
({List<NhentaiComicBrief> comics, int maxPage}) parseNhentaiListPage(
  String html,
) {
  final document = html_parser.parse(html);
  final comics = <NhentaiComicBrief>[];
  for (final el in document.querySelectorAll('div.gallery')) {
    final item = parseNhentaiGalleryCard(el);
    if (item != null) comics.add(item);
  }
  return (comics: comics, maxPage: _extractMaxPage(document));
}

/// Parses gallery detail HTML (`/g/{id}/`).
NhentaiComicDetail parseNhentaiDetailPage(String html, String fallbackId) {
  final document = html_parser.parse(html);
  final h3Id = normalizeNhentaiId(
    document.querySelector('h3#gallery_id')?.text ?? '',
  );
  final id = h3Id.isNotEmpty ? h3Id : normalizeNhentaiId(fallbackId);

  final cover = _resolveNhImgSrc(document.querySelector('div#cover img'));
  final titleEl = document.querySelector('h1.title');
  final title = (titleEl?.text ?? 'Gallery #$id').trim();
  final subEl = document.querySelector('h2.title');
  final rawSub = subEl?.text.trim() ?? '';
  final subTitle = rawSub.isEmpty ? null : rawSub;

  final tags = <String, List<String>>{};
  var pageCount = 0;
  for (final field in document.querySelectorAll('div.tag-container')) {
    final firstText = field.nodes.isNotEmpty
        ? (field.nodes.first.text ?? '').trim()
        : '';
    var fieldName = firstText.endsWith(':')
        ? firstText.substring(0, firstText.length - 1).trim()
        : firstText;
    if (fieldName.isEmpty) continue;

    if (fieldName == 'Uploaded') {
      final timeStr = document.querySelector('time')?.attributes['datetime'];
      if (timeStr != null && timeStr.isNotEmpty) {
        tags['时间'] = <String>[timeStr];
        continue;
      }
    }

    final names = <String>[
      for (final span in field.querySelectorAll('span.name'))
        if (span.text.trim().isNotEmpty) span.text.trim(),
    ];
    if (fieldName == 'Pages' && names.isNotEmpty) {
      pageCount = int.tryParse(names.first) ?? pageCount;
    }
    if (names.isNotEmpty) {
      tags[fieldName] = names;
    }
  }

  final favButtonText =
      document.querySelector('button#favorite span.text')?.text.trim() ?? '';
  final isFavorite =
      favButtonText.isNotEmpty && favButtonText != 'Favorite';

  final thumbnails = <String>[];
  for (final img in document.querySelectorAll('a.gallerythumb img')) {
    final src = _resolveNhImgSrc(img);
    if (src.isNotEmpty) thumbnails.add(src);
  }
  if (pageCount == 0 && thumbnails.isNotEmpty) {
    pageCount = thumbnails.length;
  }

  final recommendations = <NhentaiComicBrief>[];
  for (final el in document.querySelectorAll(
    'div#related-container div.gallery, div.gallery',
  )) {
    final item = parseNhentaiGalleryCard(el);
    if (item != null && item.id != id) {
      if (!recommendations.any((existing) => existing.id == item.id)) {
        recommendations.add(item);
      }
    }
  }

  var csrfToken = '';
  for (final script in document.querySelectorAll('script')) {
    final m = _nhCsrfReg.firstMatch(script.text);
    if (m != null) {
      csrfToken = m.group(1) ?? '';
      break;
    }
  }

  return NhentaiComicDetail(
    id: id,
    title: title,
    subTitle: subTitle,
    cover: cover,
    tags: tags,
    thumbnails: thumbnails,
    recommendations: recommendations,
    isFavorite: isFavorite,
    csrfToken: csrfToken,
    pageCount: pageCount,
  );
}

String _extensionFromShortCode(String? code) {
  switch (code) {
    case 'p':
      return 'png';
    case 'g':
      return 'gif';
    case 'w':
      return 'webp';
    case 'j':
    default:
      return 'jpg';
  }
}

/// Parses reader image URLs from `/g/{id}/1/`, supporting both modern JSON
/// script payloads (`pages[].path`) and classic `window._gallery` JSON.
List<String> parseNhentaiReaderImages(String html) {
  final document = html_parser.parse(html);
  final containerImg = _resolveNhImgSrc(
    document.querySelector('#image-container img'),
  );
  final imageHost = containerImg.contains('/galleries')
      ? containerImg.split('/galleries').first
      : 'https://i.nhentai.net';

  for (final script in document.querySelectorAll('script')) {
    final text = script.text.trim();
    if (text.isEmpty || !text.contains('media_id')) continue;

    // 1. Modern format: direct JSON or wrapped `{"body": "{\"media_id\": ...}"}`.
    if (text.startsWith('{')) {
      try {
        final outer = jsonDecode(text);
        if (outer is Map<String, dynamic>) {
          final dynamic inner = outer['body'] is String
              ? jsonDecode(outer['body'] as String)
              : outer;
          if (inner is Map<String, dynamic> && inner['pages'] is List) {
            final pages = inner['pages'] as List<dynamic>;
            final urls = <String>[];
            for (var i = 0; i < pages.length; i++) {
              final pageObj = pages[i];
              if (pageObj is Map<String, dynamic>) {
                final path = pageObj['path'] as String?;
                if (path != null && path.isNotEmpty) {
                  final normalizedPath = path.startsWith('/')
                      ? path.substring(1)
                      : path;
                  urls.add('$imageHost/$normalizedPath');
                }
              }
            }
            if (urls.isNotEmpty) return urls;
          }
        }
      } catch (_) {
        // Fall through to classic format parsing.
      }
    }

    // 2. Classic `window._gallery = JSON.parse("...")` format.
    final winMatch = _nhWindowGalleryReg.firstMatch(text);
    if (winMatch != null) {
      try {
        final escaped = winMatch.group(1)!;
        final unescaped = jsonDecode('"$escaped"') as String;
        final galleryMap = jsonDecode(unescaped) as Map<String, dynamic>;
        final mediaId = galleryMap['media_id']?.toString() ?? '';
        final imagesMap = galleryMap['images'] as Map<String, dynamic>?;
        final pages = imagesMap?['pages'] as List<dynamic>?;
        if (mediaId.isNotEmpty && pages != null && pages.isNotEmpty) {
          final urls = <String>[];
          for (var i = 0; i < pages.length; i++) {
            final pageObj = pages[i] as Map<String, dynamic>;
            final ext = _extensionFromShortCode(pageObj['t'] as String?);
            urls.add('$imageHost/galleries/$mediaId/${i + 1}.$ext');
          }
          if (urls.isNotEmpty) return urls;
        }
      } catch (_) {
        continue;
      }
    }
  }

  return const <String>[];
}

/// Parses comments from `/api/gallery/{id}/comments` (v1 array) or
/// `/api/v2/galleries/{id}/comments` (`{"result": [...]}`).
List<NhentaiComment> parseNhentaiCommentsJson(String jsonBody) {
  final decoded = jsonDecode(jsonBody);
  final List<dynamic>? rawList = decoded is List
      ? decoded
      : (decoded is Map && decoded['result'] is List
            ? decoded['result'] as List<dynamic>
            : null);
  if (rawList == null) return const <NhentaiComment>[];
  final comments = <NhentaiComment>[];
  for (final item in rawList) {
    if (item is! Map) continue;
    final poster = item['poster'] as Map?;
    final avatarPath = (poster?['avatar_url'] ?? '').toString().trim();
    final avatarUrl = avatarPath.isEmpty
        ? ''
        : (avatarPath.startsWith('http')
              ? avatarPath
              : 'https://i3.nhentai.net/${avatarPath.startsWith('/') ? avatarPath.substring(1) : avatarPath}');
    comments.add(
      NhentaiComment(
        id: (item['id'] ?? '').toString(),
        userName: (poster?['username'] ?? 'Anonymous').toString(),
        avatar: avatarUrl,
        content: (item['body'] ?? '').toString(),
        postDate: (item['post_date'] as num?)?.toInt() ?? 0,
      ),
    );
  }
  return comments;
}

String _joinNhentaiCdn(String baseUrl, String rawPath) {
  final trimmed = rawPath.trim();
  if (trimmed.isEmpty) return '';
  if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
    return trimmed;
  }
  if (trimmed.startsWith('//')) return 'https:$trimmed';
  final cleanBase = baseUrl.endsWith('/')
      ? baseUrl.substring(0, baseUrl.length - 1)
      : baseUrl;
  final cleanPath = trimmed.startsWith('/') ? trimmed.substring(1) : trimmed;
  return '$cleanBase/$cleanPath';
}

String _languageFromTagIds(List<dynamic>? rawIds) {
  if (rawIds == null) return '';
  final ids = rawIds.map((e) => e.toString()).toSet();
  if (ids.contains('29963')) return '中文';
  if (ids.contains('6346')) return '日本語';
  if (ids.contains('12227')) return 'English';
  return '';
}

NhentaiComicBrief? parseNhentaiV2Brief(
  Map<String, dynamic> item, {
  String thumbBaseUrl = 'https://t1.nhentai.net',
}) {
  final id = (item['id'] ?? '').toString().trim();
  if (id.isEmpty) return null;
  final eng = (item['english_title'] ?? '').toString().trim();
  final jpn = (item['japanese_title'] ?? '').toString().trim();
  final title = eng.isNotEmpty ? eng : (jpn.isNotEmpty ? jpn : 'Gallery #$id');
  final cover = _joinNhentaiCdn(
    thumbBaseUrl,
    (item['thumbnail'] ?? '').toString(),
  );
  final language = _languageFromTagIds(item['tag_ids'] as List<dynamic>?);
  return NhentaiComicBrief(
    id: id,
    title: title,
    cover: cover,
    tags: <String>[if (language.isNotEmpty) language],
    language: language,
  );
}

List<NhentaiComicBrief> parseNhentaiV2BriefList(
  List<dynamic> items, {
  String thumbBaseUrl = 'https://t1.nhentai.net',
}) {
  final results = <NhentaiComicBrief>[];
  for (final raw in items) {
    if (raw is! Map) continue;
    final brief = parseNhentaiV2Brief(
      Map<String, dynamic>.from(raw),
      thumbBaseUrl: thumbBaseUrl,
    );
    if (brief != null) results.add(brief);
  }
  return results;
}

({List<NhentaiComicBrief> comics, int maxPage}) parseNhentaiV2PaginatedList(
  Map<String, dynamic> payload, {
  String thumbBaseUrl = 'https://t1.nhentai.net',
}) {
  final rawList = payload['result'] as List<dynamic>? ?? const <dynamic>[];
  final comics = parseNhentaiV2BriefList(rawList, thumbBaseUrl: thumbBaseUrl);
  final numPages = (payload['num_pages'] as num?)?.toInt() ?? 1;
  return (comics: comics, maxPage: numPages < 1 ? 1 : numPages);
}

String _v2TagNamespace(String rawType) {
  switch (rawType.trim().toLowerCase()) {
    case 'artist':
      return 'Artists';
    case 'language':
      return 'Languages';
    case 'category':
      return 'Categories';
    case 'tag':
      return 'Tags';
    case 'parody':
      return 'Parodies';
    case 'character':
      return 'Characters';
    case 'group':
      return 'Groups';
    default:
      if (rawType.isEmpty) return 'Tags';
      return '${rawType[0].toUpperCase()}${rawType.substring(1)}s';
  }
}

/// Parses a gallery detail response from `/api/v2/galleries/{id}`.
({NhentaiComicDetail detail, List<String> pageUrls}) parseNhentaiV2Detail(
  Map<String, dynamic> payload, {
  required String fallbackId,
  List<NhentaiComicBrief> recommendations = const <NhentaiComicBrief>[],
  String thumbBaseUrl = 'https://t1.nhentai.net',
  String imageBaseUrl = 'https://i1.nhentai.net',
}) {
  final rawId = (payload['id'] ?? '').toString().trim();
  final id = rawId.isNotEmpty ? rawId : normalizeNhentaiId(fallbackId);

  final titleObj = payload['title'];
  var title = 'Gallery #$id';
  String? subTitle;
  if (titleObj is Map) {
    final eng = (titleObj['english'] ?? '').toString().trim();
    final pretty = (titleObj['pretty'] ?? '').toString().trim();
    final jpn = (titleObj['japanese'] ?? '').toString().trim();
    title = eng.isNotEmpty
        ? eng
        : (pretty.isNotEmpty ? pretty : (jpn.isNotEmpty ? jpn : title));
    if (jpn.isNotEmpty && jpn != title) {
      subTitle = jpn;
    }
  }

  final coverObj = payload['cover'];
  final coverPath = coverObj is Map ? (coverObj['path'] ?? '').toString() : '';
  final cover = _joinNhentaiCdn(thumbBaseUrl, coverPath);

  final tags = <String, List<String>>{};
  final rawTags = payload['tags'];
  if (rawTags is List) {
    for (final item in rawTags) {
      if (item is! Map) continue;
      final name = (item['name'] ?? '').toString().trim();
      final type = (item['type'] ?? '').toString().trim();
      if (name.isEmpty) continue;
      final ns = _v2TagNamespace(type);
      tags.putIfAbsent(ns, () => <String>[]).add(name);
    }
  }

  final uploadDate = (payload['upload_date'] as num?)?.toInt();
  if (uploadDate != null && uploadDate > 0) {
    final dt = DateTime.fromMillisecondsSinceEpoch(uploadDate * 1000).toLocal();
    final formatted =
        '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
    tags['时间'] = <String>[formatted];
  }

  final thumbnails = <String>[];
  final pageUrls = <String>[];
  final rawPages = payload['pages'];
  if (rawPages is List) {
    for (final p in rawPages) {
      if (p is! Map) continue;
      final fullPath = (p['path'] ?? '').toString();
      final thumbPath = (p['thumbnail'] ?? '').toString();
      final fullUrl = _joinNhentaiCdn(imageBaseUrl, fullPath);
      final thumbUrl = _joinNhentaiCdn(thumbBaseUrl, thumbPath);
      if (fullUrl.isNotEmpty) pageUrls.add(fullUrl);
      if (thumbUrl.isNotEmpty) thumbnails.add(thumbUrl);
    }
  }

  final numPages = (payload['num_pages'] as num?)?.toInt() ?? pageUrls.length;
  final pageCount = numPages > 0 ? numPages : pageUrls.length;
  if (pageCount > 0) {
    tags.putIfAbsent('Pages', () => <String>['$pageCount']);
  }

  final detail = NhentaiComicDetail(
    id: id,
    title: title,
    subTitle: subTitle,
    cover: cover,
    tags: tags,
    thumbnails: thumbnails,
    recommendations: recommendations,
    isFavorite: payload['is_favorited'] == true,
    pageCount: pageCount,
  );
  return (detail: detail, pageUrls: pageUrls);
}
