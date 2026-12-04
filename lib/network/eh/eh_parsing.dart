/// Pure HTML/DOM parsers for E-Hentai / ExHentai.
library;

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import 'eh_models.dart';

final RegExp _ehGidTokenReg = RegExp(
  r'(?:https?://e[x-]?hentai\.org/g/)?(\d+)/([0-9a-fA-F]+)',
);
final RegExp _ehNumsReg = RegExp(r'\d+');
final RegExp _ehUrlInStyleReg = RegExp(
  r'''url\(\s*['"]?([^'")\s]+)['"]?\s*\)''',
  caseSensitive: false,
);

/// Extracts `{gid, token}` from a gallery URL or a compact `gid/token` id.
({String gid, String token})? extractEhGidToken(String linkOrId) {
  final match = _ehGidTokenReg.firstMatch(linkOrId.trim());
  if (match == null) return null;
  final gid = match.group(1);
  final token = match.group(2);
  if (gid == null || token == null || gid.isEmpty || token.isEmpty) {
    return null;
  }
  return (gid: gid, token: token);
}

int _extractInt(String? text, {int fallback = 0}) {
  if (text == null || text.isEmpty) return fallback;
  final match = _ehNumsReg.firstMatch(text.replaceAll(',', ''));
  if (match == null) return fallback;
  return int.tryParse(match.group(0) ?? '') ?? fallback;
}

/// Maps E-Hentai `.ir` CSS `background-position` values to a 0.5-5.0 score.
double parseEhStars(String? style) {
  if (style == null || style.isEmpty) return 0.5;
  final normalized = style.replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
  if (normalized.contains('0px -1px')) return 5.0;
  if (normalized.contains('0px -21px')) return 4.5;
  if (normalized.contains('-16px -1px')) return 4.0;
  if (normalized.contains('-16px -21px')) return 3.5;
  if (normalized.contains('-32px -1px')) return 3.0;
  if (normalized.contains('-32px -21px')) return 2.5;
  if (normalized.contains('-48px -1px')) return 2.0;
  if (normalized.contains('-48px -21px')) return 1.5;
  if (normalized.contains('-64px -1px')) return 1.0;
  if (normalized.contains('-64px -21px')) return 0.5;
  return 0.5;
}

String _resolveImgSrc(dom.Element? img) {
  if (img == null) return '';
  final src = (img.attributes['src'] ?? '').trim();
  final dataSrc = (img.attributes['data-src'] ?? '').trim();
  if (src.isEmpty || src.startsWith('data:')) {
    return dataSrc.isNotEmpty ? dataSrc : src;
  }
  return src;
}

String? _extractDateString(Iterable<dom.Element> candidates) {
  for (final element in candidates) {
    final text = element.text.trim();
    if (text.isEmpty) continue;
    if (RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(text) ||
        DateTime.tryParse(text) != null) {
      return text;
    }
  }
  return null;
}

/// Parses any E-Hentai gallery listing (compact, thumbnail, extended, minimal).
EhGalleriesPage parseEhGalleryList(String html, {bool leaderboard = false}) {
  final document = html_parser.parse(html);
  final galleries = <EhGalleryBrief>[];
  final offset = leaderboard ? 1 : 0;

  // Compact mode (`table.itg.gltc > tbody > tr` or direct rows).
  for (final row in document.querySelectorAll('table.itg.gltc tr')) {
    if (row.querySelector('th') != null) continue;
    try {
      final linkEl =
          row.querySelector('td.gl3c a[href]') ??
          (row.children.length > 2 + offset
              ? row.children[2 + offset].querySelector('a[href]')
              : row.querySelector('a[href*="/g/"]'));
      final link = (linkEl?.attributes['href'] ?? '').trim();
      final parsedId = extractEhGidToken(link);
      if (parsedId == null) continue;

      final title =
          (row.querySelector('div.glink')?.text ?? linkEl?.text ?? '').trim();
      if (title.isEmpty) continue;

      final type =
          (row.querySelector('div.cn')?.text ??
                  (row.children.length > offset
                      ? row.children[offset].text
                      : ''))
              .trim();
      final time =
          _extractDateString(row.querySelectorAll('[id^="posted_"], td.gl2c div')) ??
          '';
      final cover = _resolveImgSrc(row.querySelector('div.glthumb img') ?? row.querySelector('img'));
      final stars = parseEhStars(row.querySelector('div.ir')?.attributes['style']);
      final uploader =
          (row.querySelector('td.gl4c a')?.text ?? '').trim();

      int? pages;
      for (final div in row.querySelectorAll('td.gl4c div, td.gl2c div')) {
        if (div.text.contains('page')) {
          final parsed = _extractInt(div.text, fallback: -1);
          if (parsed > 0) {
            pages = parsed;
            break;
          }
        }
      }
      if (pages == null && row.children.length > 3 + offset) {
        final maybePages = _extractInt(
          row.children[3 + offset].text,
          fallback: -1,
        );
        if (maybePages > 0) pages = maybePages;
      }

      final tags = <String>[
        for (final node in row.querySelectorAll('div.gt, div.gtl'))
          if ((node.attributes['title'] ?? node.text).trim().isNotEmpty)
            (node.attributes['title'] ?? node.text).trim(),
      ];

      galleries.add(
        EhGalleryBrief(
          gid: parsedId.gid,
          token: parsedId.token,
          galleryUrl: link,
          title: title,
          type: type.isEmpty ? 'Misc' : type,
          time: time,
          uploader: uploader,
          cover: cover,
          stars: stars,
          tags: tags,
          pages: pages,
        ),
      );
    } catch (_) {
      continue;
    }
  }

  // Thumbnail mode (`div.gl1t`).
  for (final item in document.querySelectorAll('div.gl1t')) {
    try {
      final linkEl = item.querySelector('a[href*="/g/"]') ?? item.querySelector('a[href]');
      final link = (linkEl?.attributes['href'] ?? '').trim();
      final parsedId = extractEhGidToken(link);
      if (parsedId == null) continue;

      final title =
          (item.querySelector('div.glink')?.text ?? linkEl?.text ?? 'Unknown')
              .trim();
      final type =
          (item.querySelector('div.gl5t div.cs, div.cs')?.text ?? 'Misc').trim();
      final time =
          _extractDateString(item.querySelectorAll('div.gl5t div, div.gl5t > div > div')) ??
          '';
      final cover = _resolveImgSrc(item.querySelector('img'));
      final stars = parseEhStars(item.querySelector('div.ir')?.attributes['style']);
      int? pages;
      for (final div in item.querySelectorAll('div.gl5t div')) {
        if (div.text.contains('page')) {
          final parsed = _extractInt(div.text, fallback: -1);
          if (parsed > 0) {
            pages = parsed;
            break;
          }
        }
      }
      galleries.add(
        EhGalleryBrief(
          gid: parsedId.gid,
          token: parsedId.token,
          galleryUrl: link,
          title: title,
          type: type,
          time: time,
          uploader: '',
          cover: cover,
          stars: stars,
          tags: const <String>[],
          pages: pages,
        ),
      );
    } catch (_) {
      continue;
    }
  }

  // Extended mode (`table.itg.glte tr`).
  for (final row in document.querySelectorAll('table.itg.glte tr')) {
    if (row.querySelector('th') != null) continue;
    try {
      final linkEl =
          row.querySelector('td.gl1e a[href]') ?? row.querySelector('a[href*="/g/"]');
      final link = (linkEl?.attributes['href'] ?? '').trim();
      final parsedId = extractEhGidToken(link);
      if (parsedId == null) continue;

      final title = (row.querySelector('div.glink')?.text ?? 'Unknown').trim();
      final type = (row.querySelector('div.cn')?.text ?? 'Misc').trim();
      final time = _extractDateString(row.querySelectorAll('div.gl3e div')) ?? '';
      final uploader = (row.querySelector('div.gl3e a')?.text ?? '').trim();
      final cover = _resolveImgSrc(row.querySelector('td.gl1e img'));
      final stars = parseEhStars(row.querySelector('div.ir')?.attributes['style']);
      final tags = <String>[
        for (final node in row.querySelectorAll('div.gt, div.gtl'))
          if ((node.attributes['title'] ?? node.text).trim().isNotEmpty)
            (node.attributes['title'] ?? node.text).trim(),
      ];
      int? pages;
      for (final div in row.querySelectorAll('div.gl3e div')) {
        if (div.text.contains('page')) {
          final parsed = _extractInt(div.text, fallback: -1);
          if (parsed > 0) {
            pages = parsed;
            break;
          }
        }
      }
      galleries.add(
        EhGalleryBrief(
          gid: parsedId.gid,
          token: parsedId.token,
          galleryUrl: link,
          title: title,
          type: type,
          time: time,
          uploader: uploader,
          cover: cover,
          stars: stars,
          tags: tags,
          pages: pages,
        ),
      );
    } catch (_) {
      continue;
    }
  }

  // Minimal mode (`table.itg.gltm tr`).
  for (final row in document.querySelectorAll('table.itg.gltm tr')) {
    if (row.querySelector('th') != null) continue;
    try {
      final linkEl =
          row.querySelector('td.gl3m a[href]') ?? row.querySelector('a[href*="/g/"]');
      final link = (linkEl?.attributes['href'] ?? '').trim();
      final parsedId = extractEhGidToken(link);
      if (parsedId == null) continue;

      final title = (row.querySelector('div.glink')?.text ?? 'Unknown').trim();
      final type = (row.querySelector('td.gl1m div.cs')?.text ?? 'Misc').trim();
      final time = _extractDateString(row.querySelectorAll('td.gl2m div')) ?? '';
      final uploader = (row.querySelector('td.gl5m a')?.text ?? '').trim();
      final cover = _resolveImgSrc(row.querySelector('td.gl2m img'));
      final stars = parseEhStars(row.querySelector('td.gl4m div.ir')?.attributes['style']);

      galleries.add(
        EhGalleryBrief(
          gid: parsedId.gid,
          token: parsedId.token,
          galleryUrl: link,
          title: title,
          type: type,
          time: time,
          uploader: uploader,
          cover: cover,
          stars: stars,
          tags: const <String>[],
        ),
      );
    } catch (_) {
      continue;
    }
  }

  final nextUrl =
      document.getElementById('dnext')?.attributes['href']?.trim() ??
      document.getElementById('unext')?.attributes['href']?.trim();
  return EhGalleriesPage(
    galleries: galleries,
    nextUrl: (nextUrl == null || nextUrl.isEmpty) ? null : nextUrl,
  );
}

EhComment _parseEhCommentElement(dom.Element element) {
  final author =
      (element.querySelector('.c3 a')?.text ??
              element.querySelector('.c3')?.text ??
              '匿名用户')
          .trim();
  final c3Text = element.querySelector('.c3')?.text ?? '';
  var time = '';
  if (c3Text.contains('Posted on')) {
    time = c3Text.split('Posted on').last.split('by').first.trim();
  }
  final content = (element.querySelector('.c6')?.text ?? '').trim();
  final scoreText = element.querySelector('div.c5 > span')?.text ?? '0';
  final score = int.tryParse(scoreText.replaceAll('+', '').trim()) ?? 0;
  final anchorName = element.previousElementSibling?.attributes['name'];
  final commentId = _extractInt(anchorName, fallback: 0).toString();
  return EhComment(
    id: commentId,
    author: author.isEmpty ? '匿名用户' : author,
    content: content,
    time: time,
    score: score,
  );
}

/// Parses all comment blocks present on a gallery HTML page.
List<EhComment> parseEhComments(String html) {
  final document = html_parser.parse(html);
  return <EhComment>[
    for (final node in document.getElementsByClassName('c1'))
      _parseEhCommentElement(node),
  ];
}

/// Parses all per-page reader links (`https://e-hentai.org/s/...`) from a gallery page.
List<String> parseEhReaderLinks(String html) {
  final document = html_parser.parse(html);
  final links = <String>[];
  for (final anchor in document.querySelectorAll('div#gdt a[href]')) {
    final href = (anchor.attributes['href'] ?? '').trim();
    if (href.contains('/s/')) {
      links.add(href);
    }
  }
  return links;
}

/// Parses detailed metadata, grouped tags, thumbnails, and comments from a gallery page.
EhGalleryDetail parseEhGalleryDetail(
  String html, {
  required String galleryUrl,
}) {
  final document = html_parser.parse(html);
  final parsedId = extractEhGidToken(galleryUrl) ?? (gid: '0', token: '0');

  final title = (document.querySelector('h1#gn')?.text ?? 'Untitled').trim();
  final rawSub = document.querySelector('h1#gj')?.text.trim() ?? '';
  final subTitle = rawSub.isEmpty ? null : rawSub;

  var cover = '';
  final gd1Style =
      document.querySelector('div#gleft > div#gd1 > div')?.attributes['style'] ??
      '';
  final styleMatch = _ehUrlInStyleReg.firstMatch(gd1Style);
  if (styleMatch != null) {
    cover = styleMatch.group(1) ?? '';
  }
  if (cover.isEmpty) {
    cover = _resolveImgSrc(document.querySelector('div#gd1 img'));
  }

  final tags = <String, List<String>>{};
  for (final tr in document.querySelectorAll('div#taglist table tr')) {
    if (tr.children.length < 2) continue;
    var namespace = tr.children[0].text.trim();
    if (namespace.endsWith(':')) {
      namespace = namespace.substring(0, namespace.length - 1).trim();
    }
    if (namespace.isEmpty) continue;
    final values = <String>[];
    for (final div in tr.children[1].children) {
      final a = div.querySelector('a') ?? div;
      final onclick = a.attributes['onclick'] ?? '';
      var value = a.text.trim();
      if (onclick.contains(':') && onclick.contains("'")) {
        final candidate = onclick.split(':').last.split("'").first.trim();
        if (candidate.isNotEmpty) {
          value = candidate;
        }
      }
      if (value.isNotEmpty) {
        values.add(value);
      }
    }
    if (values.isNotEmpty) {
      tags[namespace] = values;
    }
  }

  var totalPages = 0;
  var postedTime = '';
  for (final td in document.querySelectorAll('div#gdd td.gdt2, td.gdt2')) {
    final text = td.text.trim();
    if (postedTime.isEmpty && RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(text)) {
      postedTime = text;
    }
    if (text.contains('page')) {
      totalPages = _extractInt(text, fallback: totalPages);
    }
  }

  final favText = document.getElementById('favoritelink')?.text.trim() ?? '';
  final isFavorite = favText.isNotEmpty && !favText.contains('Add to Favorites');

  final uploader =
      (document.querySelector('div#gdn a')?.text ??
              document.getElementById('gdn')?.text ??
              '')
          .trim();
  final stars = parseEhStars(
    document.getElementById('rating_image')?.attributes['style'],
  );
  final ratingLabel = document.getElementById('rating_label')?.text.trim();
  final type = (document.querySelector('.cs')?.text ?? 'Doujinshi').trim();

  final comments = parseEhComments(html);
  final readerLinks = parseEhReaderLinks(html);

  var paginationPages = 1;
  for (final a in document.querySelectorAll('table.ptt a')) {
    final value = int.tryParse(a.text.trim());
    if (value != null && value > paginationPages) {
      paginationPages = value;
    }
  }

  final thumbnails = <String>[];
  for (final a in document.querySelectorAll('div#gdt a')) {
    final img = a.querySelector('img');
    if (img != null) {
      final src = _resolveImgSrc(img);
      if (src.isNotEmpty) {
        thumbnails.add(src);
      }
      continue;
    }
    final styled = a.querySelector('div[style]');
    final style = styled?.attributes['style'] ?? '';
    // Standalone (non-sprite) thumbnail divs omit pixel offsets after `url(...)`.
    final urlMatch = _ehUrlInStyleReg.firstMatch(style);
    if (urlMatch != null && !style.contains('px 0 no-repeat')) {
      final thumbUrl = urlMatch.group(1) ?? '';
      if (thumbUrl.isNotEmpty && !thumbnails.contains(thumbUrl)) {
        thumbnails.add(thumbUrl);
      }
    }
  }
  if (thumbnails.isEmpty) {
    for (final div in document.querySelectorAll('div#gdt a div[style]')) {
      final style = div.attributes['style'] ?? '';
      final urlMatch = _ehUrlInStyleReg.firstMatch(style);
      final thumbUrl = urlMatch?.group(1) ?? '';
      if (thumbUrl.isNotEmpty && !thumbnails.contains(thumbUrl)) {
        thumbnails.add(thumbUrl);
      }
    }
  }

  return EhGalleryDetail(
    gid: parsedId.gid,
    token: parsedId.token,
    galleryUrl: galleryUrl,
    title: title,
    subTitle: subTitle,
    type: type,
    time: postedTime,
    uploader: uploader,
    cover: cover,
    stars: stars,
    ratingLabel: ratingLabel,
    totalPages: totalPages > 0 ? totalPages : readerLinks.length,
    paginationPages: paginationPages,
    tags: tags,
    comments: comments,
    readerLinks: readerLinks,
    thumbnails: thumbnails,
    isFavorite: isFavorite,
  );
}

/// Extracts the direct full-resolution image URL from an E-Hentai `/s/...` page.
String? parseEhImageUrl(String html) {
  final document = html_parser.parse(html);
  final img =
      document.querySelector('div#i3 a img') ??
      document.querySelector('img#img');
  final src = (img?.attributes['src'] ?? '').trim();
  return src.isEmpty ? null : src;
}
