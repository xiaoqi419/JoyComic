/// Chinese tag translation & search autocomplete backed by PicaComic's `assets/tags.json`.
library;

import 'dart:convert';

import 'package:flutter/services.dart';

class TagSuggestion {
  const TagSuggestion({
    required this.namespace,
    required this.tag,
    required this.translated,
  });

  final String namespace;
  final String tag;
  final String translated;
}

class TagTranslator {
  TagTranslator._();

  TagTranslator.forTesting(Map<String, Map<String, String>> tables) {
    _loadFromDecodedMap(tables);
  }

  static final TagTranslator instance = TagTranslator._();

  static const String assetPath = 'assets/tags.json';

  static const List<String> _lookupOrder = <String>[
    'female',
    'male',
    'mixed',
    'language',
    'reclass',
    'parody',
    'character',
    'artist',
    'group',
    'cosplayer',
    'other',
  ];

  bool _loaded = false;
  Future<void>? _loadingFuture;

  final Map<String, Map<String, String>> _tables =
      <String, Map<String, String>>{};
  final Map<String, String> _flatLookup = <String, String>{};

  bool get isLoaded => _loaded;

  Future<void> ensureLoaded({AssetBundle? bundle}) {
    if (_loaded) return Future<void>.value();
    return _loadingFuture ??= _loadOnce(bundle ?? rootBundle);
  }

  Future<void> _loadOnce(AssetBundle bundle) async {
    try {
      final raw = await bundle.loadString(assetPath);
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        _loadFromDecodedMap(decoded);
      }
    } catch (_) {
      // Missing asset in headless unit tests is non-fatal; translations fall back to raw tags.
    } finally {
      _loadingFuture = null;
    }
  }

  void _loadFromDecodedMap(Map<dynamic, dynamic> decoded) {
    _tables.clear();
    _flatLookup.clear();

    for (final entry in decoded.entries) {
      final ns = entry.key.toString().trim().toLowerCase();
      final value = entry.value;
      if (ns.isEmpty || value is! Map) continue;
      final nsMap = <String, String>{};
      for (final tagEntry in value.entries) {
        final key = _normalizeKey(tagEntry.key.toString());
        final zh = tagEntry.value.toString().trim();
        if (key.isEmpty || zh.isEmpty) continue;
        nsMap[key] = zh;
      }
      _tables[ns] = nsMap;
    }

    // Build deterministic fallback table excluding `rows` (namespace labels).
    for (final ns in _lookupOrder) {
      final table = _tables[ns];
      if (table == null) continue;
      for (final entry in table.entries) {
        _flatLookup.putIfAbsent(entry.key, () => entry.value);
      }
    }
    for (final entry in _tables.entries) {
      if (entry.key == 'rows') continue;
      for (final tagEntry in entry.value.entries) {
        _flatLookup.putIfAbsent(tagEntry.key, () => tagEntry.value);
      }
    }

    _loaded = true;
  }

  static String _normalizeKey(String raw) {
    return raw.trim().toLowerCase().replaceAll('_', ' ');
  }

  /// Translates a tag namespace (e.g. `female` -> `女性`).
  String translateNamespace(String namespace) {
    final normalized = _normalizeKey(namespace);
    if (normalized.isEmpty) return namespace;
    return _tables['rows']?[normalized] ?? namespace;
  }

  /// Translates a raw tag (optionally `namespace:value`) into Chinese if known,
  /// returning the original string when no translation exists.
  String translateTag(String rawTag, {String? namespace}) {
    final trimmed = rawTag.trim();
    if (trimmed.isEmpty || _tables.isEmpty) return rawTag;

    String? effectiveNs = namespace != null ? _normalizeKey(namespace) : null;
    var lookupValue = trimmed;

    final colonIdx = trimmed.indexOf(':');
    if (colonIdx > 0) {
      effectiveNs ??= _normalizeKey(trimmed.substring(0, colonIdx));
      lookupValue = trimmed.substring(colonIdx + 1).trim();
    }

    final normalizedKey = _normalizeKey(lookupValue);
    if (normalizedKey.isEmpty) return rawTag;

    if (effectiveNs != null && effectiveNs.isNotEmpty) {
      final exact = _tables[effectiveNs]?[normalizedKey];
      if (exact != null && exact.isNotEmpty) {
        return exact;
      }
    }

    return _flatLookup[normalizedKey] ?? rawTag;
  }

  /// Suggests matching tags across English keys and Chinese translations.
  List<TagSuggestion> suggestTags(String query, {int limit = 10}) {
    final needle = _normalizeKey(query);
    if (needle.isEmpty || _tables.isEmpty || limit <= 0) {
      return const <TagSuggestion>[];
    }

    final prefixMatches = <TagSuggestion>[];
    final substringMatches = <TagSuggestion>[];
    final seen = <String>{};

    void scanTable(String ns, Map<String, String> entries) {
      for (final entry in entries.entries) {
        final key = entry.key;
        final zh = entry.value;
        final zhLower = zh.toLowerCase();
        final isPrefix = key.startsWith(needle) || zhLower.startsWith(needle);
        final isContains =
            isPrefix || key.contains(needle) || zhLower.contains(needle);
        if (!isContains) continue;
        if (!seen.add(key)) continue;

        final suggestion = TagSuggestion(
          namespace: ns,
          tag: key,
          translated: zh,
        );
        if (isPrefix) {
          prefixMatches.add(suggestion);
        } else {
          substringMatches.add(suggestion);
        }
        if (prefixMatches.length >= limit) return;
      }
    }

    for (final ns in _lookupOrder) {
      final table = _tables[ns];
      if (table == null) continue;
      scanTable(ns, table);
      if (prefixMatches.length >= limit) break;
    }

    if (prefixMatches.length >= limit) {
      return prefixMatches.take(limit).toList(growable: false);
    }
    return <TagSuggestion>[
      ...prefixMatches,
      ...substringMatches,
    ].take(limit).toList(growable: false);
  }
}
