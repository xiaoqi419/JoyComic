/// Lightweight persistent snapshot cache for home sections and category covers.
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../network/base_comic.dart';
import '../network/res.dart';
import '../views/common/source_content_models.dart';
import 'app_data.dart';

class SimpleCachedComic extends BaseComic {
  const SimpleCachedComic({
    required this.id,
    required this.title,
    required this.subTitle,
    required this.cover,
    required this.tags,
    required this.description,
  });

  @override
  final String id;

  @override
  final String title;

  @override
  final String subTitle;

  @override
  final String cover;

  @override
  final List<String> tags;

  @override
  final String description;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'title': title,
    'subTitle': subTitle,
    'cover': cover,
    'tags': tags,
    'description': description,
  };

  factory SimpleCachedComic.fromJson(Map<String, dynamic> map) {
    return SimpleCachedComic(
      id: (map['id'] ?? '').toString(),
      title: (map['title'] ?? '').toString(),
      subTitle: (map['subTitle'] ?? '').toString(),
      cover: (map['cover'] ?? '').toString(),
      tags: (map['tags'] is List)
          ? (map['tags'] as List).map((e) => e.toString()).toList(growable: false)
          : const <String>[],
      description: (map['description'] ?? '').toString(),
    );
  }
}

class PageSnapshotCache {
  PageSnapshotCache._();

  static final PageSnapshotCache instance = PageSnapshotCache._();

  static const String _categoryCoversKey = 'category_covers_v2';
  static const String _homeSnapshotPrefix = 'home_snapshot_v1_';

  SharedPreferences? _overridePrefs;

  void injectPrefsForTesting(SharedPreferences? prefs) {
    _overridePrefs = prefs;
  }

  Future<SharedPreferences?> _prefs() async {
    return _overridePrefs ?? AppData.instance.prefsOrNull;
  }

  Future<Map<String, String>> getAllCategoryCovers(String sourceKey) async {
    final prefs = await _prefs();
    if (prefs == null) return const <String, String>{};
    final raw = prefs.getString(_categoryCoversKey);
    if (raw == null || raw.isEmpty) return const <String, String>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const <String, String>{};
      final sourceMap = decoded[sourceKey];
      if (sourceMap is! Map) return const <String, String>{};
      final result = <String, String>{};
      for (final entry in sourceMap.entries) {
        final k = entry.key.toString();
        final v = entry.value.toString().trim();
        if (k.isNotEmpty && v.isNotEmpty) {
          result[k] = v;
        }
      }
      return result;
    } catch (_) {
      return const <String, String>{};
    }
  }

  Future<void> saveCategoryCover(
    String sourceKey,
    String categoryKey,
    String coverUrl,
  ) async {
    final cleanUrl = coverUrl.trim();
    if (sourceKey.isEmpty || categoryKey.isEmpty || cleanUrl.isEmpty) return;
    final prefs = await _prefs();
    if (prefs == null) return;
    try {
      Map<String, dynamic> root = <String, dynamic>{};
      final raw = prefs.getString(_categoryCoversKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          root = Map<String, dynamic>.from(decoded);
        }
      }
      final sourceMap = root[sourceKey] is Map
          ? Map<String, dynamic>.from(root[sourceKey] as Map)
          : <String, dynamic>{};
      sourceMap[categoryKey] = cleanUrl;
      root[sourceKey] = sourceMap;
      await prefs.setString(_categoryCoversKey, jsonEncode(root));
    } catch (_) {}
  }

  Future<void> saveHomeSections(
    String sourceKey,
    List<SourceContentSection> sections,
  ) async {
    if (sourceKey.isEmpty || sections.isEmpty) return;
    final prefs = await _prefs();
    if (prefs == null) return;
    try {
      final payload = <String, dynamic>{
        'savedAt': DateTime.now().millisecondsSinceEpoch,
        'sections': <Map<String, dynamic>>[
          for (final section in sections)
            <String, dynamic>{
              'key': section.key,
              'title': section.title,
              if (section.moreQuery != null)
                'moreQuery': <String, dynamic>{
                  'categoryKey': section.moreQuery!.categoryKey,
                  if (section.moreQuery!.param != null)
                    'param': section.moreQuery!.param,
                  if (section.moreQuery!.sort != null)
                    'sort': section.moreQuery!.sort,
                },
              'comics': <Map<String, dynamic>>[
                for (final comic in section.comics.take(24))
                  SimpleCachedComic(
                    id: comic.id,
                    title: comic.title,
                    subTitle: comic.subTitle,
                    cover: comic.cover,
                    tags: comic.tags,
                    description: comic.description,
                  ).toJson(),
              ],
            },
        ],
      };
      await prefs.setString(
        '$_homeSnapshotPrefix$sourceKey',
        jsonEncode(payload),
      );
    } catch (_) {}
  }

  Future<({List<SourceContentSection> sections, DateTime savedAt})?>
  loadHomeSections(String sourceKey) async {
    if (sourceKey.isEmpty) return null;
    final prefs = await _prefs();
    if (prefs == null) return null;
    final raw = prefs.getString('$_homeSnapshotPrefix$sourceKey');
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final rawSections = decoded['sections'];
      if (rawSections is! List || rawSections.isEmpty) return null;
      final savedMs = (decoded['savedAt'] as num?)?.toInt() ?? 0;

      final sections = <SourceContentSection>[];
      for (final item in rawSections) {
        if (item is! Map) continue;
        final rawMore = item['moreQuery'];
        SourceContentQuery? moreQuery;
        if (rawMore is Map) {
          moreQuery = SourceContentQuery(
            categoryKey: (rawMore['categoryKey'] ?? '').toString(),
            param: rawMore['param']?.toString(),
            sort: rawMore['sort']?.toString(),
          );
        }
        final comics = <BaseComic>[];
        if (item['comics'] is List) {
          for (final c in item['comics'] as List) {
            if (c is Map) {
              comics.add(
                SimpleCachedComic.fromJson(Map<String, dynamic>.from(c)),
              );
            }
          }
        }
        sections.add(
          SourceContentSection(
            key: (item['key'] ?? '').toString(),
            title: (item['title'] ?? '').toString(),
            comics: comics,
            moreQuery: moreQuery,
          ),
        );
      }
      if (sections.isEmpty) return null;
      return (
        sections: sections,
        savedAt: DateTime.fromMillisecondsSinceEpoch(savedMs),
      );
    } catch (_) {
      return null;
    }
  }
}

/// Wraps [PageSnapshotCache.loadHomeSections] results into [Res].
Res<List<SourceContentSection>> resFromCachedSections(
  List<SourceContentSection> sections,
) => Res<List<SourceContentSection>>(sections);
