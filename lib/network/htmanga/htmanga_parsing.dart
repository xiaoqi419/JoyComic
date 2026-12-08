/// Pure HTML/DOM parsers for 绅士漫画 (Htmanga).
library;

import 'dart:math' as math;

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;

import 'htmanga_models.dart';

String normalizeHtUrl(String raw, String baseUrl) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  final cleanBase = baseUrl.endsWith('/')
      ? baseUrl.substring(0, baseUrl.length - 1)
      : baseUrl;
  if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
    return trimmed.replaceFirst(RegExp(r'^(https?):/{2,}'), r'$1://');
  }
  if (trimmed.startsWith('//')) {
    final stripped = trimmed.replaceFirst(RegExp(r'^/+'), '');
    return 'https://$stripped';
  }
  if (trimmed.startsWith('/')) {
    return '$cleanBase$trimmed';
  }
  return '$cleanBase/$trimmed';
}

String _collapseWhitespace(String value) =>
    value.replaceAll(RegExp(r'\s+'), ' ').trim();

int _extractFirstInt(String raw) {
  final match = RegExp(r'\d+').firstMatch(raw.replaceAll(',', ''));
  return match == null ? 0 : (int.tryParse(match.group(0)!) ?? 0);
}

HtComicBrief? _parseBriefItem(Element comic, String baseUrl) {
  final linkEl = comic.querySelector('div.pic_box > a');
  final href = linkEl?.attributes['href'] ?? '';
  final idMatch = RegExp(r'(?<=-aid-)\d+').firstMatch(href);
  if (idMatch == null) return null;
  final id = idMatch.group(0)!;

  final imgEl = comic.querySelector('div.pic_box > a > img');
  final rawImg = imgEl?.attributes['src'] ?? imgEl?.attributes['data-original'] ?? '';
  final cover = normalizeHtUrl(rawImg, baseUrl);

  final titleEl = comic.querySelector('div.info > div.title > a');
  final rawTitle = titleEl?.attributes['title'] ?? titleEl?.text ?? '';
  final title = _collapseWhitespace(
    rawTitle.replaceAll('<em>', '').replaceAll('</em>', ''),
  );
  if (title.isEmpty) return null;

  final infoCol = comic.querySelector('div.info > div.info_col')?.text ?? '';
  var time = '';
  var pages = 0;
  if (infoCol.contains('，')) {
    final parts = infoCol.split('，');
    pages = _extractFirstInt(parts[0]);
    if (parts.length > 1) time = _collapseWhitespace(parts[1]);
  } else if (infoCol.contains(',')) {
    final parts = infoCol.split(',');
    time = _collapseWhitespace(parts[0]);
    if (parts.length > 1) pages = _extractFirstInt(parts[1]);
  } else {
    pages = _extractFirstInt(infoCol);
  }

  return HtComicBrief(
    id: id,
    title: title,
    time: time,
    coverUrl: cover,
    pages: pages,
  );
}

HtHomePageData parseHtHomePage(String html, String baseUrl) {
  final document = html_parser.parse(html);
  final titles = document.querySelectorAll('div.title_sort');
  final blocks = document.querySelectorAll('div.bodywrap');
  final count = math.min(titles.length, blocks.length);
  final sections = <HtHomeSection>[];

  for (var i = 0; i < count; i++) {
    final titleText = _collapseWhitespace(
      titles[i].querySelector('div.title_h2')?.text ?? '',
    );
    final moreHref = titles[i].querySelector('div.r > a')?.attributes['href'] ?? '';
    final listEls = blocks[i].querySelectorAll('div.gallary_wrap > ul.cc > li');
    final comics = <HtComicBrief>[
      for (final li in listEls)
        if (_parseBriefItem(li, baseUrl) case final item?) item,
    ];
    if (comics.isNotEmpty) {
      sections.add(
        HtHomeSection(
          title: titleText.isEmpty ? '推荐漫画' : titleText,
          morePath: moreHref,
          comics: comics,
        ),
      );
    }
  }
  return HtHomePageData(sections: sections);
}

({List<HtComicBrief> comics, int maxPage}) parseHtComicList(
  String html, {
  String baseUrl = 'https://www.wnacg.com',
  bool searchPage = false,
}) {
  final document = html_parser.parse(html);
  var itemEls = document.querySelectorAll('div.grid div.gallary_wrap > ul.cc > li');
  if (itemEls.isEmpty) {
    itemEls = document.querySelectorAll('div.gallary_wrap > ul.cc > li');
  }
  final comics = <HtComicBrief>[
    for (final el in itemEls)
      if (_parseBriefItem(el, baseUrl) case final item?) item,
  ];

  var paginatorMaxPage = 1;
  final pageLinks = document.querySelectorAll('div.paginator > a, div.f_left.paginator > a');
  for (final link in pageLinks) {
    final parsed = int.tryParse(link.text.trim());
    if (parsed != null && parsed > paginatorMaxPage) {
      paginatorMaxPage = parsed;
    }
  }

  var maxPage = paginatorMaxPage;
  if (searchPage) {
    var totalCount = 0;
    for (final totalEl in document.querySelectorAll('p.result > b')) {
      final candidate = _extractFirstInt(totalEl.text);
      if (candidate > 0) {
        totalCount = candidate;
        break;
      }
    }
    final countMaxPage = (totalCount > 0 && comics.isNotEmpty)
        ? (totalCount / math.max(comics.length, 24)).ceil()
        : 0;
    maxPage = math.max(1, math.max(countMaxPage, paginatorMaxPage));
  } else {
    maxPage = math.max(1, paginatorMaxPage);
  }

  return (comics: comics, maxPage: maxPage < 1 ? 1 : maxPage);
}

HtComicInfo parseHtComicInfo(String html, String id, String baseUrl) {
  final document = html_parser.parse(html);
  final title = _collapseWhitespace(
    document.querySelector('div.userwrap > h2')?.text ?? '未命名漫画 #$id',
  );
  final thumbImg =
      document.querySelector('div.userwrap > div.asTB > div.asTBcell.uwthumb > img') ??
      document.querySelector('div.uwthumb img');
  final rawCover =
      thumbImg?.attributes['src'] ?? thumbImg?.attributes['data-original'] ?? '';
  final cover = normalizeHtUrl(rawCover, baseUrl);

  final labels = document.querySelectorAll('div.asTBcell.uwconn > label');
  var category = '';
  var pages = 0;
  if (labels.isNotEmpty) {
    final rawCategory = labels[0].text;
    final colonIdx = rawCategory.contains('：')
        ? rawCategory.indexOf('：')
        : rawCategory.indexOf(':');
    category = _collapseWhitespace(
      colonIdx >= 0 ? rawCategory.substring(colonIdx + 1) : rawCategory,
    );
  }
  if (labels.length > 1) {
    pages = _extractFirstInt(labels[1].text);
  }

  final tags = <String>[
    for (final el in document.querySelectorAll('a.tagshow'))
      if (_collapseWhitespace(el.text).isNotEmpty) _collapseWhitespace(el.text),
  ];

  final rawDesc = document.querySelector('div.asTBcell.uwconn > p')?.text ?? '';
  final description = _collapseWhitespace(
    rawDesc.replaceFirst(RegExp(r'^簡介[：:]?\s*'), ''),
  );

  final uploader = _collapseWhitespace(
    document.querySelector('div.asTBcell.uwuinfo > a > p')?.text ?? '',
  );

  final photos = <String>[
    for (final img in document.querySelectorAll('div.pic_box.tb > a > img'))
      normalizeHtUrl(
        img.attributes['src'] ?? img.attributes['data-original'] ?? '',
        baseUrl,
      ),
  ]..removeWhere((e) => e.isEmpty);

  return HtComicInfo(
    id: id,
    cover: cover,
    title: title,
    category: category,
    pages: pages,
    tags: tags,
    description: description,
    uploader: uploader,
    photos: photos,
  );
}

List<String> parseHtGalleryImages(String html) {
  final result = <String>[];
  final seen = <String>{};

  final fastHostMatch = RegExp(
    r'''fast_img_host\s*=\s*\\?["']([^"'\\]*)\\?["']''',
  ).firstMatch(html);
  final fastHost = (fastHostMatch?.group(1) ?? '').trim();

  String normalizeGalleryUrl(String raw) {
    final value = raw.trim();
    if (value.isEmpty) return '';
    if (value.startsWith('http://') || value.startsWith('https://')) {
      return value;
    }
    if (value.startsWith('//')) {
      return 'https:$value';
    }
    if (fastHost.isNotEmpty) {
      final cleanHost = fastHost.endsWith('/')
          ? fastHost.substring(0, fastHost.length - 1)
          : fastHost;
      final joined = value.startsWith('/')
          ? '$cleanHost$value'
          : '$cleanHost/$value';
      return joined.startsWith('//') ? 'https:$joined' : joined;
    }
    return '';
  }

  bool isNonImageAsset(String url) {
    final pathOnly = url.split('?').first.toLowerCase();
    return pathOnly.endsWith('.js') ||
        pathOnly.endsWith('.css') ||
        pathOnly.endsWith('.html') ||
        pathOnly.endsWith('.ico');
  }

  final imgListMatches = RegExp(
    r'''fast_img_host\s*\+\s*\\?["']([^"'\\]+)\\?["']''',
  ).allMatches(html);
  for (final match in imgListMatches) {
    final normalized = normalizeGalleryUrl(match.group(1) ?? '');
    if (normalized.isEmpty || isNonImageAsset(normalized)) continue;
    if (seen.add(normalized)) {
      result.add(normalized);
    }
  }
  if (result.isNotEmpty) {
    return result;
  }

  final matches = RegExp(
    r'(?<=//)[\w./\[\]()-]+(?:\?[\w=&.%~+-]+)?',
  ).allMatches(html);
  for (final match in matches) {
    final path = match.group(0);
    if (path == null || path.isEmpty) continue;
    final url = 'https://$path';
    if (isNonImageAsset(url)) continue;
    if (seen.add(url)) {
      result.add(url);
    }
  }
  return result;
}
