/// Generic dynamic endpoint discovery and shared per-source health registry.
///
/// Supports:
/// - Encrypted endpoint bootstrap feeds (AES-256-ECB + MD5 key, e.g. JM
///   `newsvr-2025.txt` and any custom rule source using the same format)
/// - Smart-DNS API resolution feeds (`data.lines[host].ips` / `pollutedIps`,
///   e.g. PicACG `/app/picacomic/dns/resolve`)
/// - Unified per-source health tracking across API & image hosts
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:pointycastle/api.dart';
import 'package:pointycastle/block/aes.dart';
import 'package:pointycastle/block/modes/ecb.dart';

import '../foundation/log.dart';
import '../network/doh_resolver.dart';
import '../network/domain_health.dart';

/// Discovered endpoints and optional DNS hints for a single source.
class DiscoveredSourceEndpoints {
  const DiscoveredSourceEndpoints({
    this.apiUrls = const <String>[],
    this.imageUrls = const <String>[],
    this.dnsLineCount = 0,
  });

  final List<String> apiUrls;
  final List<String> imageUrls;
  final int dnsLineCount;
}

typedef BootstrapRawFetcher = Future<String?> Function(String url);

/// Decrypts an AES-256-ECB bootstrap payload using `md5(secret)` hex bytes
/// (matching JM `newsvr-2025.txt` and any compatible encrypted route list).
String? decryptAes256EcbBootstrapPayload(
  String rawPayload,
  String keySecret,
) {
  final stripped = rawPayload.replaceAll('\ufeff', '').trim();
  if (stripped.isEmpty) return null;

  Uint8List? cipherBytes;
  try {
    cipherBytes = Uint8List.fromList(
      base64Decode(stripped.replaceAll(RegExp(r'\s+'), '')),
    );
  } catch (_) {
    // Allow Latin-1 binary payloads passed directly as bytes-in-string.
    final codeUnits = stripped.codeUnits;
    if (codeUnits.every((c) => c <= 0xff) && codeUnits.length % 16 == 0) {
      cipherBytes = Uint8List.fromList(codeUnits);
    }
  }
  if (cipherBytes == null || cipherBytes.isEmpty || cipherBytes.length % 16 != 0) {
    return null;
  }

  final keyHex = md5.convert(utf8.encode(keySecret)).toString();
  final keyBytes = utf8.encode(keyHex);
  final cipher = ECBBlockCipher(AESEngine())
    ..init(false, KeyParameter(Uint8List.fromList(keyBytes)));

  final out = Uint8List(cipherBytes.length);
  for (var offset = 0; offset < cipherBytes.length; offset += 16) {
    cipher.processBlock(cipherBytes, offset, out, offset);
  }

  // Remove valid PKCS#7 padding first; if padding bytes are absent/non-standard,
  // slice cleanly up to the closing JSON brace/bracket.
  var length = out.length;
  final last = out[length - 1];
  if (last >= 1 && last <= 16 && length >= last) {
    var validPkcs7 = true;
    for (var i = length - last; i < length; i++) {
      if (out[i] != last) {
        validPkcs7 = false;
        break;
      }
    }
    if (validPkcs7) {
      length -= last;
    }
  }

  final decoded = utf8.decode(out.sublist(0, length), allowMalformed: true).trim();
  final endIdx = _lastJsonEndIndex(decoded);
  if (endIdx < 0) return decoded;
  return decoded.substring(0, endIdx + 1);
}

int _lastJsonEndIndex(String text) {
  final obj = text.lastIndexOf('}');
  final arr = text.lastIndexOf(']');
  return obj > arr ? obj : arr;
}

/// Extracts candidate `https://...` URLs from flexible bootstrap JSON payloads:
/// supports `{ "Server": [...] }`, `{ "domains": [...] }`, `{ "urls": [...] }`,
/// flat lists of hosts/URLs, or objects containing `domain` / `url` / `host`.
List<String> parseDiscoveredEndpointUrls(Object? decoded) {
  final results = <String>[];
  void addUrl(String raw) {
    final clean = raw.trim();
    if (clean.isEmpty) return;
    final normalized = clean.contains('://') ? clean : 'https://$clean';
    final uri = Uri.tryParse(normalized);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return;
    final origin = uri.origin;
    if (!results.contains(origin)) results.add(origin);
  }

  void walk(Object? node) {
    if (node == null) return;
    if (node is String) {
      // Ignore plain metadata versions / timestamps unless it looks like a host/URL.
      if (node.contains('.') && !node.contains(' ') && !node.endsWith('.apk')) {
        addUrl(node);
      }
      return;
    }
    if (node is List) {
      for (final item in node) {
        walk(item);
      }
      return;
    }
    if (node is Map) {
      const preferredKeys = <String>[
        'Setting',
        'setting',
        'Server',
        'server',
        'servers',
        'jm3_Server',
        'domains',
        'domain',
        'urls',
        'url',
        'host',
        'hosts',
        'api',
        'lines',
      ];
      var matchedPreferred = false;
      for (final key in preferredKeys) {
        if (node.containsKey(key)) {
          matchedPreferred = true;
          walk(node[key]);
        }
      }
      if (!matchedPreferred) {
        for (final entry in node.entries) {
          walk(entry.value);
        }
      }
    }
  }

  walk(decoded);
  return results;
}

/// Generic encrypted remote bootstrap route discoverer (reusable for JM
/// `newsvr-2025.txt` and any custom encrypted endpoint feeds).
class EncryptedBootstrapDiscovery {
  EncryptedBootstrapDiscovery({
    BootstrapRawFetcher? fetcher,
    DateTime Function()? clock,
    this.cacheTtl = const Duration(minutes: 30),
  }) : _fetcher = fetcher ?? _defaultFetch,
       _clock = clock ?? DateTime.now;

  static final EncryptedBootstrapDiscovery instance = EncryptedBootstrapDiscovery();

  final BootstrapRawFetcher _fetcher;
  final DateTime Function() _clock;
  final Duration cacheTtl;
  final Map<String, ({List<String> urls, DateTime expiresAt})> _cache =
      <String, ({List<String> urls, DateTime expiresAt})>{};
  final Map<String, Future<List<String>>> _inflight =
      <String, Future<List<String>>>{};

  static final Dio _dio = () {
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 5),
        receiveTimeout: const Duration(seconds: 5),
        sendTimeout: const Duration(seconds: 5),
        responseType: ResponseType.plain,
      ),
    );
    attachResilientDns(dio);
    return dio;
  }();

  static Future<String?> _defaultFetch(String url) async {
    final response = await _dio.get<String>(url);
    return response.data;
  }

  /// Fetches, decrypts, parses, and caches discovered origin URLs from [urls].
  Future<List<String>> discover({
    required String sourceKey,
    required List<String> urls,
    required String keySecret,
    bool forceRefresh = false,
  }) {
    final now = _clock();
    final cached = _cache[sourceKey];
    if (!forceRefresh && cached != null && cached.expiresAt.isAfter(now)) {
      return Future<List<String>>.value(cached.urls);
    }
    final active = _inflight[sourceKey];
    if (!forceRefresh && active != null) return active;

    final future = () async {
      try {
        for (final url in urls) {
          try {
            final raw = await _fetcher(url);
            if (raw == null || raw.trim().isEmpty) continue;
            final plaintext = decryptAes256EcbBootstrapPayload(raw, keySecret);
            if (plaintext == null || plaintext.isEmpty) continue;
            final decoded = jsonDecode(plaintext);
            final parsed = parseDiscoveredEndpointUrls(decoded);
            if (parsed.isNotEmpty) {
              _cache[sourceKey] = (urls: parsed, expiresAt: now.add(cacheTtl));
              SourceDomainRegistry.instance.registerDiscoveredApiUrls(
                sourceKey,
                parsed,
              );
              Log.i(
                'Bootstrap discovered routes',
                '$sourceKey -> ${parsed.length} urls from ${Uri.tryParse(url)?.host ?? url}',
              );
              return parsed;
            }
          } catch (e) {
            Log.w('Bootstrap fetch error', error: '$sourceKey $url -> $e');
          }
        }
        return _cache[sourceKey]?.urls ?? const <String>[];
      } finally {
        _inflight.remove(sourceKey);
      }
    }();
    _inflight[sourceKey] = future;
    return future;
  }
}

/// Process-local registry uniting endpoint health and dynamic discoveries across
/// every source in the app (PicACG, JM, Htmanga, EH, nHentai, Hitomi, rules).
class SourceDomainRegistry {
  SourceDomainRegistry._();

  static final SourceDomainRegistry instance = SourceDomainRegistry._();

  final Map<String, HostHealthTracker> _apiHealth =
      <String, HostHealthTracker>{};
  final Map<String, HostHealthTracker> _imageHealth =
      <String, HostHealthTracker>{};
  final Map<String, List<String>> _discoveredApiUrls =
      <String, List<String>>{};
  final Map<String, List<String>> _discoveredImageUrls =
      <String, List<String>>{};

  HostHealthTracker apiHealth(String sourceKey) => _apiHealth.putIfAbsent(
    sourceKey,
    () => HostHealthTracker(
      baseCooldown: const Duration(seconds: 10),
      maxCooldown: const Duration(seconds: 60),
    ),
  );

  HostHealthTracker imageHealth(String sourceKey) => _imageHealth.putIfAbsent(
    sourceKey,
    () => HostHealthTracker(
      baseCooldown: const Duration(minutes: 2),
      maxCooldown: const Duration(minutes: 10),
    ),
  );

  void registerDiscoveredApiUrls(String sourceKey, Iterable<String> urls) {
    final bucket = _discoveredApiUrls.putIfAbsent(sourceKey, () => <String>[]);
    for (final raw in urls) {
      final clean = raw.trim();
      if (clean.isNotEmpty && !bucket.contains(clean)) {
        bucket.add(clean);
      }
    }
  }

  void registerDiscoveredImageUrls(String sourceKey, Iterable<String> urls) {
    final bucket = _discoveredImageUrls.putIfAbsent(
      sourceKey,
      () => <String>[],
    );
    for (final raw in urls) {
      final clean = raw.trim();
      if (clean.isNotEmpty && !bucket.contains(clean)) {
        bucket.add(clean);
      }
    }
  }

  List<String> mergeApiCandidates(
    String sourceKey,
    Iterable<String> builtInUrls, {
    bool orderByHealth = true,
  }) {
    final merged = <String>[];
    for (final url in _discoveredApiUrls[sourceKey] ?? const <String>[]) {
      if (!merged.contains(url)) merged.add(url);
    }
    for (final url in builtInUrls) {
      if (!merged.contains(url)) merged.add(url);
    }
    if (!orderByHealth) return merged;
    return apiHealth(sourceKey).orderUrls(merged);
  }

  List<String> mergeImageCandidates(
    String sourceKey,
    Iterable<String> builtInUrls, {
    bool orderByHealth = true,
  }) {
    final merged = <String>[];
    for (final url in _discoveredImageUrls[sourceKey] ?? const <String>[]) {
      if (!merged.contains(url)) merged.add(url);
    }
    for (final url in builtInUrls) {
      if (!merged.contains(url)) merged.add(url);
    }
    if (!orderByHealth) return merged;
    return imageHealth(sourceKey).orderUrls(merged);
  }
}
