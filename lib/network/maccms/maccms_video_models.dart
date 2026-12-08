/// MacCMS v10 JSON response models and 3-level playback parser.
library;

import '../json_value.dart';
import '../video/video_source_models.dart';

String? normalizeMacCmsMediaUrl(String raw) {
  var cleaned = raw.trim();
  if (cleaned.isEmpty) return null;
  if (cleaned.startsWith('//')) {
    cleaned = 'https:$cleaned';
  }
  final uri = Uri.tryParse(cleaned);
  if (uri == null) return null;
  final scheme = uri.scheme.toLowerCase();
  if ((scheme != 'http' && scheme != 'https') || uri.host.trim().isEmpty) {
    return null;
  }
  return uri.toString();
}

List<VideoPlayEpisode> _parseMacCmsEpisodeSegment(String rawSegment) {
  final episodes = <VideoPlayEpisode>[];
  final trimmedSegment = rawSegment.trim();
  if (trimmedSegment.isEmpty) return episodes;

  for (final rawEntry in trimmedSegment.split('#')) {
    final entry = rawEntry.trim();
    if (entry.isEmpty) continue;

    final dollarIndex = entry.indexOf(r'$');
    if (dollarIndex >= 0) {
      final rawName = entry.substring(0, dollarIndex).trim();
      final rawUrl = entry.substring(dollarIndex + 1).trim();
      final url = normalizeMacCmsMediaUrl(rawUrl);
      if (url == null) continue;
      final index = episodes.length;
      final hasExplicit = rawName.isNotEmpty;
      final name = hasExplicit ? rawName : '第${index + 1}集';
      episodes.add(
        VideoPlayEpisode(
          name: name,
          url: url,
          index: index,
          hasExplicitName: hasExplicit,
        ),
      );
      continue;
    }

    if (entry.contains('.') &&
        (entry.toLowerCase().startsWith('http') || entry.startsWith('//'))) {
      final url = normalizeMacCmsMediaUrl(entry);
      if (url == null) continue;
      final index = episodes.length;
      episodes.add(
        VideoPlayEpisode(
          name: '第${index + 1}集',
          url: url,
          index: index,
          hasExplicitName: false,
        ),
      );
    }
  }
  return episodes;
}

/// 3-level parser matching the reversed PicACG MacCMS player contract:
/// 1) Split `playFrom` & `playUrl` by `$$$` and pair by index.
/// 2) Split each segment by `#`, then `$` for `(name, url)` with `//` -> `https:`.
/// 3) Fall back to `"默认线路"` when `playFrom` is empty but `playUrl` resolves.
List<VideoPlayLine> parseMacCmsPlayLines({
  required String playFrom,
  required String playUrl,
}) {
  final cleanUrl = playUrl.trim();
  if (cleanUrl.isEmpty) return const <VideoPlayLine>[];

  final fromParts = playFrom
      .split(r'$$$')
      .map((item) => item.trim())
      .toList(growable: false);
  final urlParts = cleanUrl.split(r'$$$');

  final lines = <VideoPlayLine>[];
  for (var i = 0; i < urlParts.length; i++) {
    final episodes = _parseMacCmsEpisodeSegment(urlParts[i]);
    if (episodes.isEmpty) continue;
    final rawLineName = i < fromParts.length ? fromParts[i] : '';
    final lineName = rawLineName.isNotEmpty
        ? rawLineName
        : (fromParts.isEmpty || (fromParts.length == 1 && fromParts.first.isEmpty)
            ? '默认线路'
            : '线路${lines.length + 1}');
    lines.add(VideoPlayLine(name: lineName, episodes: episodes));
  }

  if (lines.isEmpty) {
    final fallbackEpisodes = _parseMacCmsEpisodeSegment(cleanUrl);
    if (fallbackEpisodes.isNotEmpty) {
      final firstNonEmptyFrom = fromParts.firstWhere(
        (name) => name.isNotEmpty,
        orElse: () => '默认线路',
      );
      lines.add(
        VideoPlayLine(name: firstNonEmptyFrom, episodes: fallbackEpisodes),
      );
    }
  }
  return lines;
}

class MacCmsCategory extends VideoCategory {
  const MacCmsCategory({
    required super.id,
    required super.parentId,
    required super.name,
  });

  factory MacCmsCategory.fromJson(Map<String, dynamic> json) => MacCmsCategory(
    id: jsonString(json['type_id']).trim(),
    parentId: jsonString(json['type_id_1'], fallback: '0').trim(),
    name: jsonString(json['type_name']).trim(),
  );
}

List<String> _splitTags(String raw) => raw
    .split(RegExp(r'[,，/\s]+'))
    .map((item) => item.trim())
    .where((item) => item.isNotEmpty)
    .toList(growable: false);

UnifiedVideoItem macCmsVideoItemFromJson(Map<String, dynamic> json) {
  final id = jsonString(json['vod_id'] ?? json['id']).trim();
  final title = jsonString(json['vod_name'] ?? json['title']).trim();
  final cover = normalizeMacCmsMediaUrl(jsonString(json['vod_pic'])) ?? '';
  final remarks = jsonString(json['vod_remarks']).trim();
  final year = jsonString(json['vod_year']).trim();
  final area = jsonString(json['vod_area']).trim();
  final typeName = jsonString(json['type_name']).trim();
  final subtitleParts = <String>[
    if (typeName.isNotEmpty) typeName,
    if (year.isNotEmpty && year != '0') year,
    if (area.isNotEmpty) area,
  ];
  final tags = <String>{
    ..._splitTags(jsonString(json['vod_tag'])),
    ..._splitTags(jsonString(json['vod_class'])),
  }.toList(growable: false);

  return UnifiedVideoItem(
    source: VideoSourceType.picacg,
    id: id,
    title: title,
    coverUrl: cover,
    subtitle: subtitleParts.join(' · '),
    remarks: remarks,
    videoType: jsonString(json['type_id']).trim(),
    tags: tags,
  );
}

UnifiedVideoDetail macCmsVideoDetailFromJson(Map<String, dynamic> json) {
  final id = jsonString(json['vod_id'] ?? json['id']).trim();
  final title = jsonString(json['vod_name'] ?? json['title']).trim();
  final cover = normalizeMacCmsMediaUrl(jsonString(json['vod_pic'])) ?? '';
  final description = jsonString(
    json['vod_content'] ?? json['vod_blurb'],
  ).trim();
  final playFrom = jsonString(json['vod_play_from']);
  final playUrl = jsonString(json['vod_play_url']);
  final lines = parseMacCmsPlayLines(playFrom: playFrom, playUrl: playUrl);
  final tags = <String>{
    ..._splitTags(jsonString(json['vod_tag'])),
    ..._splitTags(jsonString(json['vod_class'])),
  }.toList(growable: false);

  return UnifiedVideoDetail(
    source: VideoSourceType.picacg,
    id: id,
    title: title,
    description: description,
    coverUrl: cover,
    lines: lines,
    remarks: jsonString(json['vod_remarks']).trim(),
    year: jsonString(json['vod_year']).trim(),
    area: jsonString(json['vod_area']).trim(),
    lang: jsonString(json['vod_lang']).trim(),
    actor: jsonString(json['vod_actor']).trim(),
    director: jsonString(json['vod_director']).trim(),
    duration: jsonString(json['vod_duration']).trim(),
    tags: tags,
  );
}
