// 收藏状态本地追踪 + 跨页面通知。
import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart';

import '../comic_source/comic_source.dart';
import '../foundation/log.dart';
import 'joy_database.dart';

typedef FavoriteRemoteToggle =
    Future<void> Function(String sourceKey, String comicId, bool favorite);

/// 完整的本地收藏记录。
class FavoriteRecord {
  final String source;
  final String comic;
  final String title;
  final String cover;
  final String author;
  final int favoritedAt;

  const FavoriteRecord({
    required this.source,
    required this.comic,
    required this.title,
    required this.cover,
    required this.author,
    required this.favoritedAt,
  });

  String get sourceKey => source;
  String get comicId => comic;
  String get coverUrl => cover;

  factory FavoriteRecord.fromRow(Row row) {
    return FavoriteRecord(
      source: (row['source_key'] as String?) ?? '',
      comic: (row['comic_id'] as String?) ?? '',
      title: (row['title'] as String?) ?? '',
      cover: (row['cover_url'] as String?) ?? '',
      author: (row['author'] as String?) ?? '',
      favoritedAt: (row['favorited_at'] as int?) ?? 0,
    );
  }
}

/// 收藏状态通知器（全局单例，跨页面共享）。
class FavoriteNotifier extends ChangeNotifier {
  FavoriteNotifier._();
  static final FavoriteNotifier instance = FavoriteNotifier._();

  final Set<(String, String)> _favoritedIds = <(String, String)>{};
  int _revision = 0;

  /// 单调递增的变更版本；每个监听方独立记录自己已观察的版本。
  int get revision => _revision;

  void _broadcastChange() {
    _revision++;
    notifyListeners();
  }

  void loadFromDb([Database? database]) {
    _favoritedIds.clear();
    final rows = (database ?? JoyDatabase.instance.core).select(
      'SELECT source_key, comic_id FROM favorites',
    );
    for (final row in rows) {
      _favoritedIds.add((
        row['source_key'] as String,
        row['comic_id'] as String,
      ));
    }
  }

  bool isFavorited(String sourceKey, String comicId) {
    return _favoritedIds.contains((sourceKey, comicId));
  }

  void addLocal(
    String sourceKey,
    String comicId,
    String title,
    String coverUrl, [
    String author = '',
  ]) {
    _favoritedIds.add((sourceKey, comicId));
    _broadcastChange();
  }

  void removeLocal(String sourceKey, String comicId) {
    _favoritedIds.remove((sourceKey, comicId));
    _broadcastChange();
  }

  void _favoritesCleared(String? sourceKey) {
    if (sourceKey == null) {
      _favoritedIds.clear();
    } else {
      _favoritedIds.removeWhere((id) => id.$1 == sourceKey);
    }
    _broadcastChange();
  }
}

/// 收藏助手：管理本地记录，并协调远端收藏 API。
class FavoritesHelper {
  FavoritesHelper([Database? database, FavoriteRemoteToggle? remoteToggle])
    : _database = database,
      _remoteToggle = remoteToggle;

  final Database? _database;
  final FavoriteRemoteToggle? _remoteToggle;
  final Map<(String, String), Future<bool>> _inFlight =
      <(String, String), Future<bool>>{};
  Database get _db => _database ?? JoyDatabase.instance.core;

  /// 插入收藏；同一来源、同一漫画已存在时完整更新元数据。
  void upsert(FavoriteRecord record) {
    _db.execute(
      '''
      INSERT INTO favorites
        (source_key, comic_id, title, cover_url, author, favorited_at)
      VALUES (?, ?, ?, ?, ?, ?)
      ON CONFLICT(source_key, comic_id) DO UPDATE SET
        title = excluded.title,
        cover_url = excluded.cover_url,
        author = excluded.author,
        favorited_at = excluded.favorited_at
    ''',
      <Object?>[
        record.source,
        record.comic,
        record.title,
        record.cover,
        record.author,
        record.favoritedAt,
      ],
    );
  }

  /// 按收藏时间倒序列出记录。
  List<FavoriteRecord> list() {
    return _db
        .select(
          'SELECT * FROM favorites '
          'ORDER BY favorited_at DESC, source_key ASC, comic_id ASC',
        )
        .map(FavoriteRecord.fromRow)
        .toList();
  }

  FavoriteRecord? get(String source, String comic) {
    final rows = _db.select(
      'SELECT * FROM favorites WHERE source_key = ? AND comic_id = ?',
      <Object?>[source, comic],
    );
    return rows.isEmpty ? null : FavoriteRecord.fromRow(rows.first);
  }

  int delete(String source, String comic) {
    _db.execute(
      'DELETE FROM favorites WHERE source_key = ? AND comic_id = ?',
      <Object?>[source, comic],
    );
    return _changes();
  }

  /// 清空本地收藏。传入 [sourceKey] 时仅清理该来源。
  int clear({String? sourceKey}) {
    if (sourceKey == null) {
      _db.execute('DELETE FROM favorites');
    } else {
      _db.execute('DELETE FROM favorites WHERE source_key = ?', <Object?>[
        sourceKey,
      ]);
    }
    final deleted = _changes();
    if (deleted > 0) {
      FavoriteNotifier.instance._favoritesCleared(sourceKey);
    }
    return deleted;
  }

  int count() {
    return _db.select('SELECT COUNT(*) AS count FROM favorites').single['count']
        as int;
  }

  int _changes() {
    return _db.select('SELECT changes() AS count').single['count'] as int;
  }

  /// 切换收藏状态（API + 本地同步）。同一收藏的并发调用共享一个操作。
  /// [localOnly] 为 true 时跳过远端源接口，仅写入/移除本地 SQLite 收藏。
  Future<bool> toggleFavorite({
    required String sourceKey,
    required String comicId,
    required String title,
    required String coverUrl,
    String author = '',
    bool localOnly = false,
  }) {
    final key = (sourceKey, comicId);
    final pending = _inFlight[key];
    if (pending != null) return pending;

    final operation = _toggleFavoriteOnce(
      key: key,
      sourceKey: sourceKey,
      comicId: comicId,
      title: title,
      coverUrl: coverUrl,
      author: author,
      localOnly: localOnly,
    );
    _inFlight[key] = operation;
    return operation;
  }

  Future<bool> _toggleFavoriteOnce({
    required (String, String) key,
    required String sourceKey,
    required String comicId,
    required String title,
    required String coverUrl,
    required String author,
    required bool localOnly,
  }) async {
    try {
      final wasFavorited = FavoriteNotifier.instance.isFavorited(
        sourceKey,
        comicId,
      );

      if (wasFavorited) {
        if (!localOnly) {
          await _removeFromSource(sourceKey, comicId);
        }
        delete(sourceKey, comicId);
        FavoriteNotifier.instance.removeLocal(sourceKey, comicId);
        Log.i('Favorite removed', '$sourceKey/$comicId');
        return false;
      }

      if (!localOnly) {
        await _addToSource(sourceKey, comicId);
      }
      upsert(
        FavoriteRecord(
          source: sourceKey,
          comic: comicId,
          title: title,
          cover: coverUrl,
          author: author,
          favoritedAt: DateTime.now().millisecondsSinceEpoch,
        ),
      );
      FavoriteNotifier.instance.addLocal(
        sourceKey,
        comicId,
        title,
        coverUrl,
        author,
      );
      Log.i('Favorite added', '$sourceKey/$comicId');
      return true;
    } finally {
      _inFlight.remove(key);
    }
  }

  Future<void> _addToSource(String sourceKey, String comicId) async {
    if (_remoteToggle != null) {
      await _remoteToggle(sourceKey, comicId, true);
      return;
    }
    final source = ComicSource.find(sourceKey);
    if (source?.favoriteData?.addOrDelFavorite == null) return;
    final result = await source!.favoriteData!.addOrDelFavorite!(
      comicId,
      '',
      true,
    );
    if (result.error) {
      throw StateError(result.errorMessageWithoutNull);
    }
  }

  Future<void> _removeFromSource(String sourceKey, String comicId) async {
    if (_remoteToggle != null) {
      await _remoteToggle(sourceKey, comicId, false);
      return;
    }
    final source = ComicSource.find(sourceKey);
    if (source?.favoriteData?.addOrDelFavorite == null) return;
    final result = await source!.favoriteData!.addOrDelFavorite!(
      comicId,
      '',
      false,
    );
    if (result.error) {
      throw StateError(result.errorMessageWithoutNull);
    }
  }
}
