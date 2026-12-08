/// SQLite persistence for video playback history and resume positions.
library;

import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart';

import 'joy_database.dart';

class VideoHistoryRecord {
  const VideoHistoryRecord({
    required this.sourceKey,
    required this.videoId,
    this.title = '',
    this.coverUrl = '',
    this.lineIndex = 0,
    this.episodeIndex = 0,
    this.episodeName = '',
    this.lineName = '',
    this.episodeUrl = '',
    this.episodeNameExplicit,
    this.positionMs = 0,
    this.durationMs = 0,
    required this.updatedAt,
  });

  final String sourceKey;
  final String videoId;
  final String title;
  final String coverUrl;
  final int lineIndex;
  final int episodeIndex;
  final String episodeName;
  final String lineName;
  final String episodeUrl;
  final bool? episodeNameExplicit;
  final int positionMs;
  final int durationMs;
  final int updatedAt;

  factory VideoHistoryRecord.fromRow(Row row) {
    final explicitRaw = row['episode_name_explicit'];
    return VideoHistoryRecord(
      sourceKey: (row['source_key'] as String?) ?? '',
      videoId: (row['video_id'] as String?) ?? '',
      title: (row['title'] as String?) ?? '',
      coverUrl: (row['cover_url'] as String?) ?? '',
      lineIndex: (row['line_index'] as int?) ?? 0,
      episodeIndex: (row['episode_index'] as int?) ?? 0,
      episodeName: (row['episode_name'] as String?) ?? '',
      lineName: (row['line_name'] as String?) ?? '',
      episodeUrl: (row['episode_url'] as String?) ?? '',
      episodeNameExplicit: explicitRaw is int ? explicitRaw != 0 : null,
      positionMs: (row['position_ms'] as int?) ?? 0,
      durationMs: (row['duration_ms'] as int?) ?? 0,
      updatedAt: (row['updated_at'] as int?) ?? 0,
    );
  }
}

class VideoHistoryNotifier extends ChangeNotifier {
  VideoHistoryNotifier._();

  static final VideoHistoryNotifier instance = VideoHistoryNotifier._();

  int _revision = 0;
  int get revision => _revision;

  void _broadcastChange() {
    _revision++;
    notifyListeners();
  }
}

class VideoHistoryHelper {
  VideoHistoryHelper([Database? database]) : _database = database;

  final Database? _database;
  Database get _db => _database ?? JoyDatabase.instance.core;

  void upsert(VideoHistoryRecord record) {
    if (record.sourceKey.trim().isEmpty || record.videoId.trim().isEmpty) {
      return;
    }
    _db.execute(
      '''
      INSERT INTO video_history
        (source_key, video_id, title, cover_url, line_index, episode_index,
         episode_name, line_name, episode_url, episode_name_explicit,
         position_ms, duration_ms, updated_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(source_key, video_id) DO UPDATE SET
        title = excluded.title,
        cover_url = excluded.cover_url,
        line_index = excluded.line_index,
        episode_index = excluded.episode_index,
        episode_name = excluded.episode_name,
        line_name = excluded.line_name,
        episode_url = excluded.episode_url,
        episode_name_explicit = excluded.episode_name_explicit,
        position_ms = excluded.position_ms,
        duration_ms = excluded.duration_ms,
        updated_at = excluded.updated_at
      ''',
      <Object?>[
        record.sourceKey.trim(),
        record.videoId.trim(),
        record.title,
        record.coverUrl,
        record.lineIndex < 0 ? 0 : record.lineIndex,
        record.episodeIndex < 0 ? 0 : record.episodeIndex,
        record.episodeName,
        record.lineName,
        record.episodeUrl,
        record.episodeNameExplicit == null
            ? null
            : (record.episodeNameExplicit! ? 1 : 0),
        record.positionMs < 0 ? 0 : record.positionMs,
        record.durationMs < 0 ? 0 : record.durationMs,
        record.updatedAt,
      ],
    );
    VideoHistoryNotifier.instance._broadcastChange();
  }

  VideoHistoryRecord? find(String sourceKey, String videoId) {
    final rows = _db.select(
      '''
      SELECT * FROM video_history
      WHERE source_key = ? AND video_id = ?
      LIMIT 1
      ''',
      <Object?>[sourceKey.trim(), videoId.trim()],
    );
    if (rows.isEmpty) return null;
    return VideoHistoryRecord.fromRow(rows.first);
  }

  List<VideoHistoryRecord> listRecent({int limit = 50}) {
    final safeLimit = limit <= 0 ? 50 : limit;
    return _db
        .select(
          '''
          SELECT * FROM video_history
          ORDER BY updated_at DESC
          LIMIT ?
          ''',
          <Object?>[safeLimit],
        )
        .map(VideoHistoryRecord.fromRow)
        .toList(growable: false);
  }

  void delete(String sourceKey, String videoId) {
    _db.execute(
      'DELETE FROM video_history WHERE source_key = ? AND video_id = ?',
      <Object?>[sourceKey.trim(), videoId.trim()],
    );
    VideoHistoryNotifier.instance._broadcastChange();
  }

  void clear() {
    _db.execute('DELETE FROM video_history');
    VideoHistoryNotifier.instance._broadcastChange();
  }
}
