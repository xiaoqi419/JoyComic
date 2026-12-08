/// Adapters mapping existing JM video models into unified video models.
library;

import '../video/video_source_models.dart';
import 'jm_video_models.dart';

UnifiedVideoItem jmVideoItemToUnified(JmVideoItem item) {
  final subtitleParts = <String>[
    if (item.works.isNotEmpty) item.works.first,
    if (item.characters.isNotEmpty) item.characters.first,
  ];
  return UnifiedVideoItem(
    source: VideoSourceType.jm,
    id: item.id,
    title: item.title,
    coverUrl: item.photo,
    subtitle: subtitleParts.join(' · '),
    videoType: item.videoType,
    backlink: item.backlink,
    tags: item.tags,
  );
}

UnifiedVideoDetail jmVideoDetailToUnified(JmVideoDetail detail) {
  final episodes = <VideoPlayEpisode>[
    if (detail.videoSrc.trim().isNotEmpty)
      VideoPlayEpisode(
        name: '正片',
        url: detail.videoSrc.trim(),
        index: 0,
      ),
  ];
  final lines = episodes.isEmpty
      ? const <VideoPlayLine>[]
      : <VideoPlayLine>[
          VideoPlayLine(name: '禁漫线路', episodes: episodes),
        ];

  return UnifiedVideoDetail(
    source: VideoSourceType.jm,
    id: detail.id,
    title: detail.title,
    description: detail.description,
    coverUrl: detail.photo,
    lines: lines,
    duration: detail.duration,
    fullUrl: detail.fullUrl,
    backlink: detail.backlink,
    tags: detail.tags,
    relatedVideos: detail.relatedVideos
        .map(jmVideoItemToUnified)
        .toList(growable: false),
  );
}
