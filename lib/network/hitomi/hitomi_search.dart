/// Hitomi.la galleriesindex B-tree & .nozomi tag search helper.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

typedef HitomiPlainFetcher = Future<String?> Function(String url);
typedef HitomiBytesRangeFetcher =
    Future<Uint8List?> Function(String url, int start, int end);

class _HitomiBTreeNode {
  const _HitomiBTreeNode({
    required this.keys,
    required this.datas,
    required this.subnodeAddresses,
  });

  final List<Uint8List> keys;
  final List<({int offset, int length})> datas;
  final List<int> subnodeAddresses;

  bool get isLeaf => subnodeAddresses.every((addr) => addr == 0);
}

/// Pure-Dart Hitomi search engine supporting both `galleriesindex` B-tree
/// lookups (titles, artists, general words) and namespaced `.nozomi` filters.
class HitomiSearchEngine {
  HitomiSearchEngine({
    required HitomiPlainFetcher fetchPlain,
    required HitomiBytesRangeFetcher fetchRange,
    required Future<List<int>?> Function(String path) fetchNozomi,
  }) : _fetchPlain = fetchPlain,
       _fetchRange = fetchRange,
       _fetchNozomi = fetchNozomi;

  final HitomiPlainFetcher _fetchPlain;
  final HitomiBytesRangeFetcher _fetchRange;
  final Future<List<int>?> Function(String path) _fetchNozomi;

  String? _cachedVersion;
  DateTime? _versionFetchedAt;
  final Map<String, Uint8List> _nodeCache = <String, Uint8List>{};
  final Map<String, List<int>> _queryIdsCache = <String, List<int>>{};

  static const Set<String> _knownNamespaces = <String>{
    'female',
    'male',
    'tag',
    'artist',
    'group',
    'series',
    'parody',
    'character',
    'type',
    'language',
  };

  static List<String> _tokenizeQuery(String input) {
    final trimmed = input.trim().toLowerCase();
    if (trimmed.isEmpty) return const <String>[];
    if (!trimmed.contains('"') && !trimmed.contains(' -')) {
      final singleNs = RegExp(r'^([a-z]+):([^:]+)$').firstMatch(trimmed);
      if (singleNs != null && _knownNamespaces.contains(singleNs.group(1))) {
        final val = singleNs.group(2)!.replaceAll('_', ' ').trim();
        if (val.isNotEmpty) {
          return <String>['${singleNs.group(1)}:$val'];
        }
      }
    }
    final tokens = <String>[];
    final pattern = RegExp(r'(?:-?[a-z]+:"[^"]*"|-"[^"]*"|"[^"]+"|\S+)');
    for (final m in pattern.allMatches(trimmed)) {
      var token = m.group(0)!;
      if (token.startsWith('"') && token.endsWith('"') && token.length >= 2) {
        token = token.substring(1, token.length - 1);
      } else {
        token = token.replaceAll('"', '');
      }
      if (token.isNotEmpty) {
        tokens.add(token);
      }
    }
    return tokens;
  }

  Future<List<int>> searchIds(String keyword, {required String baseDomain}) async {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) {
      return (await _fetchNozomi('index-chinese.nozomi')) ?? const <int>[];
    }

    final version = await _getIndexVersion(baseDomain);
    final cacheKey = '$baseDomain|${version ?? 'nozomi'}|${trimmed.toLowerCase()}';
    final cached = _queryIdsCache[cacheKey];
    if (cached != null) return cached;

    final rawTerms = _tokenizeQuery(trimmed);
    final negativeTerms = <String>[];
    final positiveTerms = <String>[];
    final languageTerms = <String>[];

    for (var term in rawTerms) {
      if (term.isEmpty) continue;
      term = term.replaceAll('_', ' ');
      if (term.startsWith('-') && term.length > 1) {
        negativeTerms.add(term.substring(1));
      } else if (term.startsWith('language:')) {
        languageTerms.add(term);
      } else {
        positiveTerms.add(term);
      }
    }

    positiveTerms.addAll(languageTerms);

    List<int> results;
    if (positiveTerms.isEmpty) {
      results = (await _fetchNozomi('index-all.nozomi')) ?? const <int>[];
    } else if (positiveTerms.length == 1 && negativeTerms.isEmpty) {
      results = await _lookupTermIds(
        positiveTerms.first,
        baseDomain: baseDomain,
        version: version,
        maxDataBytes: 8192,
      );
    } else {
      final termLists = await Future.wait([
        for (final term in positiveTerms)
          _lookupTermIds(term, baseDomain: baseDomain, version: version),
      ]);
      results = termLists.first;
      for (final nextIds in termLists.skip(1)) {
        if (results.isEmpty) break;
        results = _intersectDescending(results, nextIds);
      }
      // Fallback: if splitting multi-word plain terms found nothing, try joined phrase hash.
      if (results.isEmpty &&
          positiveTerms.length > 1 &&
          positiveTerms.every((t) => !t.contains(':'))) {
        final joined = positiveTerms.join(' ');
        results = await _lookupTermIds(
          joined,
          baseDomain: baseDomain,
          version: version,
          maxDataBytes: 8192,
        );
      }
    }

    if (results.isNotEmpty && negativeTerms.isNotEmpty) {
      final excludedLists = await Future.wait([
        for (final neg in negativeTerms)
          _lookupTermIds(neg, baseDomain: baseDomain, version: version),
      ]);
      for (final excluded in excludedLists) {
        if (results.isEmpty) break;
        results = _subtractDescending(results, excluded);
      }
    }

    if (results.isNotEmpty) {
      if (_queryIdsCache.length >= 32) {
        _queryIdsCache.remove(_queryIdsCache.keys.first);
      }
      _queryIdsCache[cacheKey] = List<int>.unmodifiable(results);
    }
    return results;
  }

  Future<String?> _getIndexVersion(String baseDomain) async {
    final now = DateTime.now();
    if (_cachedVersion != null &&
        _versionFetchedAt != null &&
        now.difference(_versionFetchedAt!).inMinutes < 5) {
      return _cachedVersion;
    }
    final ts = now.millisecondsSinceEpoch ~/ 1000;
    final raw = await _fetchPlain(
      'https://ltn.$baseDomain/galleriesindex/version?_=$ts',
    );
    final clean = raw?.trim() ?? '';
    if (clean.isEmpty) return _cachedVersion;
    _cachedVersion = clean;
    _versionFetchedAt = now;
    if (_nodeCache.length > 512) {
      _nodeCache.clear();
    }
    return clean;
  }

  Future<List<int>> _lookupTermIds(
    String term, {
    required String baseDomain,
    required String? version,
    int? maxDataBytes,
  }) async {
    final normalized = term.replaceAll('_', ' ').trim();
    if (normalized.isEmpty) return const <int>[];

    if (normalized.contains(':')) {
      final idx = normalized.indexOf(':');
      final ns = normalized.substring(0, idx).trim();
      final val = normalized.substring(idx + 1).trim();
      if (val.isEmpty) return const <int>[];
      final encodedVal = Uri.encodeComponent(val);
      if (ns == 'language') {
        return (await _fetchNozomi('index-$encodedVal.nozomi')) ?? const <int>[];
      }
      if (ns == 'female' || ns == 'male') {
        final full = Uri.encodeComponent('$ns:$val');
        return (await _fetchNozomi('tag/$full-all.nozomi')) ?? const <int>[];
      }
      final pathNs = ns == 'parody' ? 'series' : ns;
      return (await _fetchNozomi('$pathNs/$encodedVal-all.nozomi')) ??
          const <int>[];
    }

    if (version != null && version.isNotEmpty) {
      final hashKey = _hashTerm(normalized);
      final root = await _getNodeAtAddress(baseDomain, version, 0);
      final entry = await _bSearch(baseDomain, version, hashKey, root);
      if (entry == null) return const <int>[];
      return _fetchGalleryIdsFromData(
        baseDomain,
        version,
        entry,
        maxDataBytes: maxDataBytes,
      );
    }

    // Legacy fallback if galleriesindex wasn't available (e.g. unit-test mocks).
    final slug = normalized.replaceAll(' ', '_');
    return (await _fetchNozomi('tag/${Uri.encodeComponent(slug)}-all.nozomi')) ??
        const <int>[];
  }

  static Uint8List _hashTerm(String term) {
    final bytes = sha256.convert(utf8.encode(term)).bytes;
    return Uint8List.fromList(bytes.sublist(0, 4));
  }

  Future<_HitomiBTreeNode?> _getNodeAtAddress(
    String baseDomain,
    String version,
    int address,
  ) async {
    const maxNodeSize = 464;
    final url =
        'https://ltn.$baseDomain/galleriesindex/galleries.$version.index';
    final cacheKey = '$url@$address';
    var bytes = _nodeCache[cacheKey];
    if (bytes == null) {
      bytes = await _fetchRange(url, address, address + maxNodeSize - 1);
      if (bytes == null || bytes.isEmpty) return null;
      if (_nodeCache.length >= 256) {
        _nodeCache.remove(_nodeCache.keys.first);
      }
      _nodeCache[cacheKey] = bytes;
    }
    return _decodeNode(bytes);
  }

  static _HitomiBTreeNode? _decodeNode(Uint8List data) {
    if (data.length < 8) return null;
    final view = ByteData.sublistView(data);
    var pos = 0;

    final numberOfKeys = view.getInt32(pos, Endian.big);
    pos += 4;
    if (numberOfKeys <= 0 || numberOfKeys > 64) return null;

    final keys = <Uint8List>[];
    for (var i = 0; i < numberOfKeys; i++) {
      if (pos + 4 > data.length) return null;
      final keySize = view.getInt32(pos, Endian.big);
      pos += 4;
      if (keySize <= 0 || keySize > 32 || pos + keySize > data.length) {
        return null;
      }
      keys.add(Uint8List.sublistView(data, pos, pos + keySize));
      pos += keySize;
    }

    if (pos + 4 > data.length) return null;
    final numberOfDatas = view.getInt32(pos, Endian.big);
    pos += 4;
    final datas = <({int offset, int length})>[];
    for (var i = 0; i < numberOfDatas; i++) {
      if (pos + 12 > data.length) return null;
      final offset = view.getUint64(pos, Endian.big);
      pos += 8;
      final length = view.getInt32(pos, Endian.big);
      pos += 4;
      datas.add((offset: offset, length: length));
    }

    const bOrder = 16;
    const subnodeCount = bOrder + 1;
    final subnodes = <int>[];
    for (var i = 0; i < subnodeCount && pos + 8 <= data.length; i++) {
      final addr = view.getUint64(pos, Endian.big);
      pos += 8;
      subnodes.add(addr);
    }

    return _HitomiBTreeNode(
      keys: keys,
      datas: datas,
      subnodeAddresses: subnodes,
    );
  }

  Future<({int offset, int length})?> _bSearch(
    String baseDomain,
    String version,
    Uint8List key,
    _HitomiBTreeNode? node,
  ) async {
    if (node == null || node.keys.isEmpty) return null;

    var cmp = -1;
    var index = 0;
    for (; index < node.keys.length; index++) {
      cmp = _compareBytes(key, node.keys[index]);
      if (cmp <= 0) break;
    }
    if (cmp == 0 && index < node.datas.length) {
      return node.datas[index];
    }
    if (node.isLeaf || index >= node.subnodeAddresses.length) {
      return null;
    }
    final nextAddr = node.subnodeAddresses[index];
    if (nextAddr == 0) return null;
    final nextNode = await _getNodeAtAddress(baseDomain, version, nextAddr);
    return _bSearch(baseDomain, version, key, nextNode);
  }

  static int _compareBytes(Uint8List a, Uint8List b) {
    final len = math.min(a.length, b.length);
    for (var i = 0; i < len; i++) {
      if (a[i] < b[i]) return -1;
      if (a[i] > b[i]) return 1;
    }
    return 0;
  }

  Future<List<int>> _fetchGalleryIdsFromData(
    String baseDomain,
    String version,
    ({int offset, int length}) entry, {
    int? maxDataBytes,
  }) async {
    if (entry.length <= 0 || entry.length > 64 * 1024 * 1024) {
      return const <int>[];
    }
    final clampedLen = maxDataBytes != null && entry.length > maxDataBytes
        ? maxDataBytes
        : entry.length;
    final url =
        'https://ltn.$baseDomain/galleriesindex/galleries.$version.data';
    final buf = await _fetchRange(
      url,
      entry.offset,
      entry.offset + clampedLen - 1,
    );
    if (buf == null || buf.length < 4) return const <int>[];
    final view = ByteData.sublistView(buf);
    final totalCount = view.getInt32(0, Endian.big);
    if (totalCount <= 0 || totalCount > 10000000) {
      return const <int>[];
    }
    final availableCount = math.min(totalCount, (buf.length - 4) ~/ 4);
    if (availableCount <= 0) return const <int>[];
    return <int>[
      for (var i = 0; i < availableCount; i++)
        view.getInt32(4 + i * 4, Endian.big),
    ];
  }

  static List<int> _intersectDescending(List<int> a, List<int> b) {
    // Hitomi index lists are sorted descending (newest gallery ID first),
    // but guard by converting the second list into a HashSet to remain exact
    // regardless of order.
    final bSet = b.toSet();
    return <int>[
      for (final id in a)
        if (bSet.contains(id)) id,
    ];
  }

  static List<int> _subtractDescending(List<int> a, List<int> excluded) {
    if (excluded.isEmpty) return a;
    final ex = excluded.toSet();
    return <int>[
      for (final id in a)
        if (!ex.contains(id)) id,
    ];
  }
}
