/// Unified video source models shared by JM and PicACG MacCMS providers.
library;

enum VideoSourceType {
  jm('jm', '禁漫'),
  picacg('picacg', '哔咔动漫');

  const VideoSourceType(this.key, this.label);

  final String key;
  final String label;

  static VideoSourceType fromKey(String? raw) {
    final normalized = raw?.trim().toLowerCase() ?? '';
    for (final value in VideoSourceType.values) {
      if (value.key == normalized) return value;
    }
    return VideoSourceType.jm;
  }
}

class VideoCategory {
  const VideoCategory({
    required this.id,
    required this.parentId,
    required this.name,
  });

  final String id;
  final String parentId;
  final String name;

  bool get isTopLevel => parentId.isEmpty || parentId == '0';
}

class VideoPlayEpisode {
  const VideoPlayEpisode({
    required this.name,
    required this.url,
    required this.index,
    this.hasExplicitName = true,
  });

  final String name;
  final String url;
  final int index;
  final bool hasExplicitName;
}

class VideoPlayLine {
  VideoPlayLine({
    required this.name,
    required List<VideoPlayEpisode> episodes,
  }) : episodes = List<VideoPlayEpisode>.unmodifiable(episodes);

  final String name;
  final List<VideoPlayEpisode> episodes;
}

class UnifiedVideoItem {
  UnifiedVideoItem({
    required this.source,
    required this.id,
    required this.title,
    required this.coverUrl,
    this.subtitle = '',
    this.remarks = '',
    this.videoType = '',
    this.backlink = '',
    List<String> tags = const <String>[],
  }) : tags = List<String>.unmodifiable(tags);

  final VideoSourceType source;
  final String id;
  final String title;
  final String coverUrl;
  final String subtitle;
  final String remarks;
  final String videoType;
  final String backlink;
  final List<String> tags;
}

class UnifiedVideoDetail {
  UnifiedVideoDetail({
    required this.source,
    required this.id,
    required this.title,
    required this.description,
    required this.coverUrl,
    required List<VideoPlayLine> lines,
    this.remarks = '',
    this.year = '',
    this.area = '',
    this.lang = '',
    this.actor = '',
    this.director = '',
    this.duration = '',
    this.fullUrl = '',
    this.backlink = '',
    List<String> tags = const <String>[],
    List<UnifiedVideoItem> relatedVideos = const <UnifiedVideoItem>[],
  }) : lines = List<VideoPlayLine>.unmodifiable(lines),
       tags = List<String>.unmodifiable(tags),
       relatedVideos = List<UnifiedVideoItem>.unmodifiable(relatedVideos);

  final VideoSourceType source;
  final String id;
  final String title;
  final String description;
  final String coverUrl;
  final List<VideoPlayLine> lines;
  final String remarks;
  final String year;
  final String area;
  final String lang;
  final String actor;
  final String director;
  final String duration;
  final String fullUrl;
  final String backlink;
  final List<String> tags;
  final List<UnifiedVideoItem> relatedVideos;

  bool get hasPlayableSource =>
      lines.any((line) => line.episodes.isNotEmpty);

  /// Resolves a `(lineIndex, episodeIndex, episode)` tuple using stable episode
  /// URL / line name / explicit-name identity before falling back to indexes.
  ({int lineIndex, int episodeIndex, VideoPlayEpisode? episode}) resolveEpisode({
    int lineIndex = 0,
    int episodeIndex = 0,
    String? episodeName,
    String? lineName,
    String? episodeUrl,
    bool? episodeNameExplicit,
  }) {
    if (lines.isEmpty) {
      return (lineIndex: 0, episodeIndex: 0, episode: null);
    }
    final safeLine = lineIndex.clamp(0, lines.length - 1);
    final cleanUrl = episodeUrl?.trim() ?? '';
    if (cleanUrl.isNotEmpty) {
      for (final candidateLine in <int>[
        safeLine,
        for (var li = 0; li < lines.length; li++)
          if (li != safeLine) li,
      ]) {
        final eps = lines[candidateLine].episodes;
        for (var ei = 0; ei < eps.length; ei++) {
          if (eps[ei].url.trim() == cleanUrl) {
            return (
              lineIndex: candidateLine,
              episodeIndex: ei,
              episode: eps[ei],
            );
          }
        }
      }
    }

    var preferredLine = safeLine;
    final cleanLineName = lineName?.trim().toLowerCase() ?? '';
    if (cleanLineName.isNotEmpty) {
      for (var li = 0; li < lines.length; li++) {
        if (lines[li].name.trim().toLowerCase() == cleanLineName) {
          preferredLine = li;
          break;
        }
      }
    }

    final cleanName = episodeName?.trim().toLowerCase() ?? '';
    if (cleanName.isNotEmpty && episodeNameExplicit != false) {
      final preferredEpisodes = lines[preferredLine].episodes;
      for (var i = 0; i < preferredEpisodes.length; i++) {
        final ep = preferredEpisodes[i];
        if (ep.hasExplicitName && ep.name.trim().toLowerCase() == cleanName) {
          return (
            lineIndex: preferredLine,
            episodeIndex: i,
            episode: ep,
          );
        }
      }

      if (episodeNameExplicit == null) {
        final atPreferredIndex =
            (episodeIndex >= 0 && episodeIndex < preferredEpisodes.length)
            ? preferredEpisodes[episodeIndex]
            : null;
        final hasLocalAnonMatch =
            atPreferredIndex != null &&
            !atPreferredIndex.hasExplicitName &&
            atPreferredIndex.name.trim().toLowerCase() == cleanName;

        ({int lineIndex, int episodeIndex, VideoPlayEpisode episode})?
        crossExplicitMatch;
        for (var li = 0; li < lines.length; li++) {
          if (li == preferredLine) continue;
          final eps = lines[li].episodes;
          for (var ei = 0; ei < eps.length; ei++) {
            final ep = eps[ei];
            if (ep.hasExplicitName &&
                ep.name.trim().toLowerCase() == cleanName) {
              crossExplicitMatch = (
                lineIndex: li,
                episodeIndex: ei,
                episode: ep,
              );
              break;
            }
          }
          if (crossExplicitMatch != null) break;
        }

        if (hasLocalAnonMatch && crossExplicitMatch != null) {
          // Ambiguous legacy history row (anonymous display name collides with
          // another line's explicit name): stay at preferredLine/episodeIndex.
          return (
            lineIndex: preferredLine,
            episodeIndex: episodeIndex,
            episode: atPreferredIndex,
          );
        }
        if (crossExplicitMatch != null) {
          return crossExplicitMatch;
        }
        if (hasLocalAnonMatch) {
          return (
            lineIndex: preferredLine,
            episodeIndex: episodeIndex,
            episode: atPreferredIndex,
          );
        }
      } else {
        for (var li = 0; li < lines.length; li++) {
          if (li == preferredLine) continue;
          final eps = lines[li].episodes;
          for (var ei = 0; ei < eps.length; ei++) {
            final ep = eps[ei];
            if (ep.hasExplicitName &&
                ep.name.trim().toLowerCase() == cleanName) {
              return (
                lineIndex: li,
                episodeIndex: ei,
                episode: ep,
              );
            }
          }
        }
      }
    }

    final episodes = lines[preferredLine].episodes;
    if (episodes.isEmpty) {
      for (var i = 0; i < lines.length; i++) {
        if (lines[i].episodes.isNotEmpty) {
          final safeEp = episodeIndex.clamp(0, lines[i].episodes.length - 1);
          return (
            lineIndex: i,
            episodeIndex: safeEp,
            episode: lines[i].episodes[safeEp],
          );
        }
      }
      return (lineIndex: preferredLine, episodeIndex: 0, episode: null);
    }
    final safeEp = episodeIndex.clamp(0, episodes.length - 1);
    return (
      lineIndex: preferredLine,
      episodeIndex: safeEp,
      episode: episodes[safeEp],
    );
  }
}
