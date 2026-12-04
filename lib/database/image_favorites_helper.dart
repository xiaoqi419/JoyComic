/// SQLite helper & notifier for single-page image favorites ("单图收藏").
library;

import 'package:flutter/foundation.dart';
import 'package:sqlite3/sqlite3.dart';

import 'joy_database.dart';

class ImageFavoriteRecord {
  const ImageFavoriteRecord({
    this.id = 0,
    required this.sourceKey,
    required this.comicId,
    required this.comicTitle,
    required this.epId,
    required this.pageIndex,
    required this.imageUrl,
    required this.createdAt,
  });

  final int id;
  final String sourceKey;
  final String comicId;
  final String comicTitle;
  final String epId;
  final int pageIndex;
  final String imageUrl;
  final int createdAt;

  factory ImageFavoriteRecord.fromRow(Row row) {
    return ImageFavoriteRecord(
      id: (row['id'] as int?) ?? 0,
      sourceKey: (row['source_key'] as String?) ?? '',
      comicId: (row['comic_id'] as String?) ?? '',
      comicTitle: (row['comic_title'] as String?) ?? '',
      epId: (row['ep_id'] as String?) ?? '1',
      pageIndex: (row['page_index'] as int?) ?? 0,
      imageUrl: (row['image_url'] as String?) ?? '',
      createdAt: (row['created_at'] as int?) ?? 0,
    );
  }
}

class ImageFavoriteNotifier extends ChangeNotifier {
  ImageFavoriteNotifier._();
  static final ImageFavoriteNotifier instance = ImageFavoriteNotifier._();

  int _revision = 0;
  int get revision => _revision;

  void notifyChanged() {
    _revision++;
    notifyListeners();
  }
}

class ImageFavoritesHelper {
  ImageFavoritesHelper([Database? database]) : _database = database;

  final Database? _database;

  Database get _db => _database ?? JoyDatabase.instance.core;

  void add({
    required String sourceKey,
    required String comicId,
    required String comicTitle,
    required String epId,
    required int pageIndex,
    required String imageUrl,
  }) {
    _db.execute(
      '''
      INSERT INTO image_favorites
        (source_key, comic_id, comic_title, ep_id, page_index, image_url, created_at)
      VALUES (?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(source_key, comic_id, ep_id, page_index) DO UPDATE SET
        comic_title = excluded.comic_title,
        image_url = excluded.image_url,
        created_at = excluded.created_at
      ''',
      <Object?>[
        sourceKey,
        comicId,
        comicTitle,
        epId,
        pageIndex,
        imageUrl,
        DateTime.now().millisecondsSinceEpoch,
      ],
    );
    ImageFavoriteNotifier.instance.notifyChanged();
  }

  int remove({
    required String sourceKey,
    required String comicId,
    required String epId,
    required int pageIndex,
  }) {
    _db.execute(
      '''
      DELETE FROM image_favorites
      WHERE source_key = ? AND comic_id = ? AND ep_id = ? AND page_index = ?
      ''',
      <Object?>[sourceKey, comicId, epId, pageIndex],
    );
    final changed = _db.select('SELECT changes() AS c').single['c'] as int;
    if (changed > 0) {
      ImageFavoriteNotifier.instance.notifyChanged();
    }
    return changed;
  }

  int removeById(int id) {
    _db.execute('DELETE FROM image_favorites WHERE id = ?', <Object?>[id]);
    final changed = _db.select('SELECT changes() AS c').single['c'] as int;
    if (changed > 0) {
      ImageFavoriteNotifier.instance.notifyChanged();
    }
    return changed;
  }

  bool isFavorited({
    required String sourceKey,
    required String comicId,
    required String epId,
    required int pageIndex,
  }) {
    final rows = _db.select(
      '''
      SELECT 1 FROM image_favorites
      WHERE source_key = ? AND comic_id = ? AND ep_id = ? AND page_index = ?
      LIMIT 1
      ''',
      <Object?>[sourceKey, comicId, epId, pageIndex],
    );
    return rows.isNotEmpty;
  }

  List<ImageFavoriteRecord> getAll() {
    return _db
        .select(
          'SELECT * FROM image_favorites ORDER BY created_at DESC, id DESC',
        )
        .map(ImageFavoriteRecord.fromRow)
        .toList(growable: false);
  }

  int count() {
    return _db
        .select('SELECT COUNT(*) AS count FROM image_favorites')
        .single['count'] as int;
  }
}
