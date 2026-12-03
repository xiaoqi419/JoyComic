/// Immutable JM video API models.
library;

import '../json_value.dart';

/// Supported subcategories for JM `video_type=dirt` pool.
const List<({String key, String label})> jmDirtSubCategories =
    <({String key, String label})>[
      (key: 'incx', label: '海角乱伦'),
      (key: 'yiji', label: '一姬推荐'),
      (key: 'cuckold', label: '绿帽淫妻'),
      (key: 'pick', label: '网红爆卦'),
      (key: 'doa', label: '户外露出'),
      (key: 'legs', label: '美脚丝袜'),
      (key: 'das215', label: '按摩探花'),
      (key: 'china', label: '国产精选'),
      (key: 'nrec', label: '裸聊录屏'),
      (key: 'kstr', label: '韩国主播'),
      (key: 'self', label: '日本放映'),
      (key: 'model', label: '美模街拍'),
      (key: 'dytw', label: '抖音推特'),
      (key: 'glam', label: '美女写真'),
    ];

List<String> _stringOrList(Object? value) {
  if (value is String) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? const <String>[] : <String>[trimmed];
  }
  return jsonStringList(value);
}

class JmVideoItem {
  JmVideoItem({
    required this.id,
    required this.title,
    required this.photo,
    required List<String> tags,
    required this.backlink,
    this.videoType = '',
    List<String> works = const <String>[],
    List<String> characters = const <String>[],
  }) : tags = List<String>.unmodifiable(tags),
       works = List<String>.unmodifiable(works),
       characters = List<String>.unmodifiable(characters);

  final String id;
  final String title;
  final String photo;
  final List<String> tags;
  final String backlink;
  final String videoType;
  final List<String> works;
  final List<String> characters;

  factory JmVideoItem.fromJson(
    Map<String, dynamic> json, {
    required String imageBaseUrl,
    String videoType = '',
  }) => JmVideoItem(
    id: jsonString(json['id'] ?? json['vid'] ?? json['_id']),
    title: jsonString(json['title']),
    photo: normalizeJmVideoUrl(jsonString(json['photo']), imageBaseUrl),
    tags: jsonStringList(json['tags']),
    backlink: jsonString(json['backlink'] ?? json['full_url']),
    videoType: jsonString(json['video_type'], fallback: videoType),
    works: _stringOrList(json['works']),
    characters: _stringOrList(json['characters']),
  );
}

class JmVideoDetail {
  JmVideoDetail({
    required this.id,
    required this.title,
    required this.description,
    required this.photo,
    required this.videoSrc,
    required this.fullUrl,
    required List<String> tags,
    required this.backlink,
    required List<JmVideoItem> relatedVideos,
    List<String> girls = const <String>[],
    List<String> works = const <String>[],
    List<String> characters = const <String>[],
    this.factory = '',
    this.duration = '',
  }) : tags = List<String>.unmodifiable(tags),
       relatedVideos = List<JmVideoItem>.unmodifiable(relatedVideos),
       girls = List<String>.unmodifiable(girls),
       works = List<String>.unmodifiable(works),
       characters = List<String>.unmodifiable(characters);

  final String id;
  final String title;
  final String description;
  final String photo;
  final String videoSrc;
  final String fullUrl;
  final List<String> tags;
  final String backlink;
  final List<JmVideoItem> relatedVideos;
  final List<String> girls;
  final List<String> works;
  final List<String> characters;
  final String factory;
  final String duration;

  factory JmVideoDetail.fromJson(
    Map<String, dynamic> json, {
    required String imageBaseUrl,
  }) {
    final video = jsonMap(json['video']).isNotEmpty
        ? jsonMap(json['video'])
        : json;
    final relatedRaw = json['related_videos'];
    if (relatedRaw != null && relatedRaw is! List) {
      throw const FormatException('related_videos must be a list');
    }
    final relatedVideos = <JmVideoItem>[];
    for (final raw in jsonList(relatedRaw)) {
      if (raw is! Map) {
        throw const FormatException('related_videos item must be an object');
      }
      final item = JmVideoItem.fromJson(
        jsonMap(raw),
        imageBaseUrl: imageBaseUrl,
      );
      if (item.id.isEmpty && item.title.isEmpty) {
        throw const FormatException('related_videos item is empty');
      }
      relatedVideos.add(item);
    }
    return JmVideoDetail(
      id: jsonString(video['vid'] ?? video['id'] ?? video['_id']),
      title: jsonString(video['title']),
      description: jsonString(video['description']),
      photo: normalizeJmVideoUrl(jsonString(video['photo']), imageBaseUrl),
      videoSrc: jsonString(video['video_src']),
      fullUrl: jsonString(video['full_url'] ?? video['backlink']),
      tags: jsonStringList(video['tags']),
      backlink: jsonString(video['backlink']),
      relatedVideos: relatedVideos,
      girls: _stringOrList(video['girls']),
      works: _stringOrList(video['works']),
      characters: _stringOrList(video['characters']),
      factory: jsonString(video['factory']),
      duration: jsonString(video['duration']),
    );
  }
}

String normalizeJmVideoUrl(String value, String imageBaseUrl) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return '';
  if (trimmed.startsWith('//')) return 'https:$trimmed';
  final uri = Uri.tryParse(trimmed);
  if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
    return trimmed;
  }
  if (uri != null && uri.hasScheme) return '';
  final base = Uri.tryParse(imageBaseUrl.trim());
  if (base == null || !base.hasScheme) return trimmed;
  return base.resolve(trimmed).toString();
}
