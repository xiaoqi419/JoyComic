/// Pure binary, HTML, and gg.js parsers for Hitomi.la.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:html/parser.dart' as html_parser;

import 'hitomi_models.dart';

String extractHitomiId(String target) {
  final trimmed = target.trim();
  if (RegExp(r'^\d+$').hasMatch(trimmed)) return trimmed;
  final htmlMatch = RegExp(r'(\d+)(?=\.html)').firstMatch(trimmed);
  if (htmlMatch != null) return htmlMatch.group(1)!;
  final anyDigits = RegExp(r'\d+').firstMatch(trimmed);
  return anyDigits?.group(0) ?? trimmed;
}

List<int> parseNozomiIds(Uint8List bytes) {
  final count = bytes.length ~/ 4;
  final data = ByteData.sublistView(bytes);
  return <int>[
    for (var i = 0; i < count; i++) data.getInt32(i * 4, Endian.big),
  ];
}

int? parseContentRangeTotal(String? header) {
  if (header == null || header.isEmpty) return null;
  final slashIdx = header.lastIndexOf('/');
  if (slashIdx < 0 || slashIdx + 1 >= header.length) return null;
  return int.tryParse(header.substring(slashIdx + 1).trim());
}

String _normalizeThumbnailUrl(String raw, String baseDomain) {
  final firstToken = raw.trim().split(RegExp(r'\s+')).firstWhere(
    (part) => part.isNotEmpty,
    orElse: () => '',
  );
  if (firstToken.isEmpty) return '';
  var normalized = firstToken.startsWith('//')
      ? 'https:$firstToken'
      : firstToken.startsWith('http')
      ? firstToken
      : 'https://$firstToken';
  final uri = Uri.tryParse(normalized);
  if (uri != null) {
    normalized = 'https://atn.$baseDomain${uri.path}';
  }
  return normalized
      .replaceFirst('avifbigtn', 'webpbigtn')
      .replaceFirst('.avif', '.webp');
}

HitomiComicBrief parseHitomiGalleryBlock(
  String html,
  String id,
  String baseDomain,
) {
  final doc = html_parser.parse(html);
  final titleAnchor = doc.querySelector('h1.lillie > a');
  final title = titleAnchor?.text.trim() ?? 'Gallery #$id';
  final rawLink = titleAnchor?.attributes['href'] ?? '/galleries/$id.html';
  final link = rawLink.startsWith('http')
      ? rawLink
      : 'https://hitomi.la$rawLink';

  final artists = <String>[
    for (final el in doc.querySelectorAll('div.artist-list a'))
      if (el.text.trim().isNotEmpty && el.text.trim() != 'N/A')
        el.text.trim(),
  ];
  final artist = artists.isEmpty ? 'N/A' : artists.join(', ');

  final rawSrcset =
      doc.querySelector('div.dj-img1 > picture > source')?.attributes['data-srcset'] ??
      doc.querySelector('div.dj-img1 > picture > source')?.attributes['srcset'] ??
      doc.querySelector('div.cg-img1 > picture > source')?.attributes['data-srcset'] ??
      doc.querySelector('div.cg-img1 > picture > source')?.attributes['srcset'] ??
      doc.querySelector('img')?.attributes['src'] ??
      '';
  final cover = _normalizeThumbnailUrl(rawSrcset, baseDomain);

  var type = '';
  var lang = '';
  final tags = <String>[];
  for (final tr in doc.querySelectorAll('div.dj-content > table.dj-desc tr')) {
    final cells = tr.children;
    if (cells.length < 2) continue;
    final key = cells[0].text.trim();
    if (key == 'Type') {
      type = cells[1].text.trim();
    } else if (key == 'Language') {
      lang = cells[1].text.trim();
    } else if (key == 'Series' || key == 'Tags') {
      for (final a in cells[1].querySelectorAll('a')) {
        final t = a.text.trim();
        if (t.isNotEmpty && t != 'N/A') tags.add(t);
      }
    }
  }

  final time = doc.querySelector('div.dj-content > p')?.text.trim() ?? '';
  return HitomiComicBrief(
    id: id,
    title: title,
    artist: artist,
    coverUrl: cover,
    type: type,
    lang: lang,
    tags: tags,
    link: link,
    time: time,
  );
}

HitomiComic parseHitomiGalleryJs(
  String jsText,
  HitomiComicBrief brief,
  String baseDomain,
) {
  final jsonStart = jsText.indexOf('{');
  if (jsonStart < 0) {
    throw const FormatException('Invalid Hitomi galleryinfo payload');
  }
  final raw = jsonDecode(jsText.substring(jsonStart));
  if (raw is! Map<String, dynamic>) {
    throw const FormatException('Expected JSON object in galleryinfo');
  }

  final parodies = <String>[
    for (final item in (raw['parodys'] as List?) ?? const [])
      if (item is Map && item['parody'] is String)
        (item['parody'] as String).trim(),
  ];

  final characters = <String>[
    for (final item in (raw['characters'] as List?) ?? const [])
      if (item is Map && item['character'] is String)
        (item['character'] as String).trim(),
  ];

  final tags = <String>[];
  for (final item in (raw['tags'] as List?) ?? const []) {
    if (item is! Map || item['tag'] is! String) continue;
    var text = (item['tag'] as String).trim();
    if (item['female'] == '1' || item['female'] == 1) text += ' ♀';
    if (item['male'] == '1' || item['male'] == 1) text += ' ♂';
    tags.add(text);
  }

  final artists = <String>[
    for (final item in (raw['artists'] as List?) ?? const [])
      if (item is Map && item['artist'] is String)
        (item['artist'] as String).trim(),
  ];
  if (artists.isEmpty && brief.artist != 'N/A' && brief.artist.isNotEmpty) {
    artists.add(brief.artist);
  }

  final files = <HitomiFile>[
    for (final item in (raw['files'] as List?) ?? const [])
      if (item is Map && item['hash'] is String)
        HitomiFile(
          name: (item['name'] ?? '').toString(),
          hash: item['hash'] as String,
          hasWebp: item['haswebp'] == 1 || item['haswebp'] == true,
          hasAvif: item['hasavif'] == 1 || item['hasavif'] == true,
          width: (item['width'] as num?)?.toInt() ?? 0,
          height: (item['height'] as num?)?.toInt() ?? 0,
        ),
  ];

  final type = (raw['type'] ?? brief.type).toString().trim();
  final lang = (raw['language'] ?? brief.lang).toString().trim();
  final title = (raw['title'] ?? brief.title).toString().trim();

  return HitomiComic(
    id: brief.id,
    title: title,
    artists: artists,
    type: type,
    lang: lang,
    tags: tags.isEmpty ? brief.tags : tags,
    parodies: parodies,
    characters: characters,
    cover: brief.coverUrl,
    files: files,
    time: brief.time,
  );
}

class HitomiGgResolver {
  HitomiGgResolver({
    required this.b,
    required this.initialG,
    required this.numbers,
  });

  factory HitomiGgResolver.parse(String ggJs) {
    final numbers = <String>{
      for (final match in RegExp(r'(?<=case )\d+').allMatches(ggJs))
        match.group(0)!,
    };
    final bMatch = RegExp(r"b:\s*'(\d+)/?'").firstMatch(ggJs);
    final b = bMatch?.group(1) ?? '';
    final oMatch = RegExp(r'var o\s*=\s*(\d+)').firstMatch(ggJs);
    final initialG = int.tryParse(oMatch?.group(1) ?? '1') ?? 1;
    return HitomiGgResolver(b: b, initialG: initialG, numbers: numbers);
  }

  final String b;
  final int initialG;
  final Set<String> numbers;

  int _mm(int g) => numbers.contains(g.toString()) ? (~initialG & 1) : initialG;

  static String s(String hash) {
    final match = RegExp(r'(..)(.)$').firstMatch(hash);
    if (match == null) return '';
    return int.parse('${match.group(2)}${match.group(1)}', radix: 16).toString();
  }

  String subdomainFromUrl(String url, {String base = 'w'}) {
    final m = RegExp(r'/[0-9a-f]{61}([0-9a-f]{2})([0-9a-f])').firstMatch(url);
    if (m == null) {
      if (base == 'w') return 'w1';
      if (base == 'a') return 'a1';
      return 'a';
    }
    final g = int.parse('${m.group(2)}${m.group(1)}', radix: 16);
    final idx = _mm(g);
    final ch = String.fromCharCode(97 + idx);
    if (base == 'tn') return '${ch}tn';
    if (base == 'w') return idx == 0 ? 'w1' : 'w2';
    if (base == 'a') return idx == 0 ? 'a1' : 'a2';
    return base;
  }

  String urlFromHash(HitomiFile file, String baseDomain) {
    final useWebp = file.hasWebp;
    final useAvif = !useWebp && file.hasAvif;
    final prefix = b.isEmpty ? s(file.hash) : '$b/${s(file.hash)}';
    if (useWebp || useAvif) {
      final ext = useWebp ? 'webp' : 'avif';
      final base = useWebp ? 'w' : 'a';
      // Modern Hitomi serves webp/avif directly under /<b/s(hash)/hash>.<ext>
      // (no /webp/ or /avif/ subdirectory).
      final rawUrl = 'https://$baseDomain/$prefix/${file.hash}.$ext';
      final subdomain = subdomainFromUrl(rawUrl, base: base);
      return rawUrl.replaceFirst('https://', 'https://$subdomain.');
    }
    final ext = file.name.contains('.') ? file.name.split('.').last : 'webp';
    final rawUrl = 'https://$baseDomain/images/$prefix/${file.hash}.$ext';
    final subdomain = subdomainFromUrl(rawUrl, base: 'w');
    return rawUrl.replaceFirst('https://', 'https://$subdomain.');
  }
}
