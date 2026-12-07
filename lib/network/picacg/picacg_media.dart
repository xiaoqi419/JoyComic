/// PicACG media CDN normalization, multi-route host rewriting, and headers.
library;

import '../domain_health.dart';

/// Browser User-Agent for Picacg **media CDN** requests.
///
/// Media downloads inject a desktop Chrome UA before Dio. API requests still
/// use `okhttp/3.8.1` via [buildHeaders]; media must not reuse API signature
/// headers. No `Connection` hop-by-hop header (HttpClient manages that).
const picacgMediaUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/138.0.0.0 Safari/537.36';

/// All known PicACG route families (1 official + 6 proxy shunts).
const Map<String, String> picacgRouteFamilies = <String, String>{
  'go2778': 'go2778.com',
  'picacomic': 'picacomic.com',
  'part26_art': 'part26.art',
  'part26_click': 'part26.click',
  'part26_help': 'part26.help',
  'part26_sbs': 'part26.sbs',
  'part26_top': 'part26.top',
};

/// Minimal safe headers for chapter/cover media GETs.
Map<String, String> picacgImageHeaders() => <String, String>{
  'User-Agent': picacgMediaUserAgent,
};

/// Preferred PicACG media host family key (default `'go2778'`).
String picacgPreferredMediaDomain = 'go2778';

/// Whether [url] points to a known PicACG media host (`picacomic`, `go2778`,
/// or `part26.*`).
bool isPicacgMediaUrl(String url) {
  final value = url.trim().toLowerCase();
  if (value.isEmpty) return false;
  final host = Uri.tryParse(value)?.host ?? value;
  for (final domain in picacgRouteFamilies.values) {
    if (host == domain || host.endsWith('.$domain')) return true;
  }
  return false;
}

/// Host-agnostic cache key so all 7 PicACG mirror hosts share one cache entry.
String picacgCoverCacheKey(String url) {
  final trimmed = url.trim();
  final parsed = Uri.tryParse(trimmed);
  final path = (parsed != null && parsed.path.isNotEmpty)
      ? parsed.path
      : trimmed.replaceAll(RegExp(r'\?.*$'), '');
  return 'picacg_cover|$path';
}

/// Resolves any PicACG route key, API host, or media URL to its family key.
String resolvePicacgRouteKey(String value, {String fallback = 'go2778'}) {
  final lower = value.trim().toLowerCase();
  if (lower.isEmpty) return fallback;
  if (picacgRouteFamilies.containsKey(lower)) return lower;
  for (final entry in picacgRouteFamilies.entries) {
    if (lower.contains(entry.value)) return entry.key;
  }
  return fallback;
}

String _rewriteMediaHostDomain(String url, String targetBaseDomain) {
  final value = url.trim();
  if (value.isEmpty) return value;
  final uri = Uri.tryParse(value);
  if (uri == null || uri.host.isEmpty) {
    for (final base in picacgRouteFamilies.values) {
      if (value.contains(base)) {
        return value.replaceFirst(base, targetBaseDomain);
      }
    }
    return value;
  }
  final host = uri.host;
  for (final base in picacgRouteFamilies.values) {
    if (host == base || host.endsWith('.$base')) {
      final replaced = host.replaceFirst(base, targetBaseDomain);
      return replaced == host ? value : uri.replace(host: replaced).toString();
    }
  }
  return value;
}

/// Normalizes Pica media hosts to the active reachable media host family.
///
/// Only rewrites the domain suffix inside the host (e.g.
/// `storage1.picacomic.com` -> `storage1.go2778.com` or `storage1.part26.art`).
/// Path segments are left untouched.
String normalizePicacgMediaUrl(String url) {
  final key = resolvePicacgRouteKey(picacgPreferredMediaDomain);
  final target = picacgRouteFamilies[key] ?? 'go2778.com';
  return _rewriteMediaHostDomain(url, target);
}

/// Restores the official `picacomic.com` media host from any mirror URL.
String picacgOriginalMediaUrl(String url) =>
    _rewriteMediaHostDomain(url, 'picacomic.com');

/// Returns ordered fallback mirror URLs across all 7 PicACG route families,
/// excluding [primaryUrl] (if provided) and optionally ordered by [health].
List<String> picacgMediaFallbackUrls(
  String url, {
  String? excludeUrl,
  HostHealthTracker? health,
}) {
  final normalizedPrimary = excludeUrl ?? normalizePicacgMediaUrl(url);
  final candidates = <String>[];
  for (final domain in picacgRouteFamilies.values) {
    final rewritten = _rewriteMediaHostDomain(url, domain);
    if (rewritten.isEmpty || rewritten == normalizedPrimary) continue;
    if (!candidates.contains(rewritten)) {
      candidates.add(rewritten);
    }
  }
  if (health == null) return candidates;
  return health.orderUrls(candidates);
}
