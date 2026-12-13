/// WebDAV 同步服务。
///
/// 使用 `archive` 包将阅读记录 + 收藏 → zip 打包，
/// 上传到 WebDAV 服务器，或从服务器下载回本地恢复。
library;

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../database/favorites_helper.dart';
import '../database/image_favorites_helper.dart';
import '../database/joy_database.dart';
import '../database/read_record_helper.dart';
import '../foundation/log.dart';
import '../foundation/webdav_client.dart';

/// 同步状态回调。
typedef SyncProgressCallback = void Function(String message, double progress);

/// Exports the syncable core tables into an in-memory backup archive.
///
/// The selected fields deliberately mirror the current database schema so a
/// backup never depends on SQLite's physical column order.
Archive exportBackupArchive(Database database) {
  final archive = Archive();
  _addJsonFile(
    archive,
    'read_records.json',
    database
        .select('''
          SELECT source_key, comic_id, title, cover_url, author, chapter_id,
                 chapter_title, page_no, page_count, updated_at
          FROM read_records
        ''')
        .map(
          (row) => <String, Object?>{
            'source_key': row['source_key'],
            'comic_id': row['comic_id'],
            'title': row['title'],
            'cover_url': row['cover_url'],
            'author': row['author'],
            'chapter_id': row['chapter_id'],
            'chapter_title': row['chapter_title'],
            'page_no': row['page_no'],
            'page_count': row['page_count'],
            'updated_at': row['updated_at'],
          },
        )
        .toList(),
  );
  _addJsonFile(
    archive,
    'favorites.json',
    database
        .select('''
          SELECT source_key, comic_id, title, cover_url, author, favorited_at,
                 folder
          FROM favorites
        ''')
        .map(
          (row) => <String, Object?>{
            'source_key': row['source_key'],
            'comic_id': row['comic_id'],
            'title': row['title'],
            'cover_url': row['cover_url'],
            'author': row['author'],
            'favorited_at': row['favorited_at'],
            'folder': row['folder'],
          },
        )
        .toList(),
  );
  _addJsonFile(
    archive,
    'search_history.json',
    database
        .select('SELECT keyword, created_at FROM search_history')
        .map(
          (row) => <String, Object?>{
            'keyword': row['keyword'],
            'created_at': row['created_at'],
          },
        )
        .toList(),
  );
  _addJsonFile(
    archive,
    'favorite_folders.json',
    database
        .select('SELECT name, created_at FROM favorite_folders')
        .map(
          (row) => <String, Object?>{
            'name': row['name'],
            'created_at': row['created_at'],
          },
        )
        .toList(),
  );
  _addJsonFile(
    archive,
    'image_favorites.json',
    database
        .select('''
          SELECT source_key, comic_id, comic_title, ep_id, page_index, image_url, created_at
          FROM image_favorites
          ''')
        .map(
          (row) => <String, Object?>{
            'source_key': row['source_key'],
            'comic_id': row['comic_id'],
            'comic_title': row['comic_title'],
            'ep_id': row['ep_id'],
            'page_index': row['page_index'],
            'image_url': row['image_url'],
            'created_at': row['created_at'],
          },
        )
        .toList(),
  );
  _addJsonFile(
    archive,
    'video_history.json',
      database
          .select('''
            SELECT source_key, video_id, title, cover_url, line_index,
                   episode_index, episode_name, line_name, episode_url,
                   episode_name_explicit, position_ms, duration_ms, updated_at
            FROM video_history
            ''')
          .map(
            (row) => <String, Object?>{
              'source_key': row['source_key'],
              'video_id': row['video_id'],
              'title': row['title'],
              'cover_url': row['cover_url'],
              'line_index': row['line_index'],
              'episode_index': row['episode_index'],
              'episode_name': row['episode_name'],
              'line_name': row['line_name'],
              'episode_url': row['episode_url'],
              'episode_name_explicit': row['episode_name_explicit'],
              'position_ms': row['position_ms'],
              'duration_ms': row['duration_ms'],
              'updated_at': row['updated_at'],
            },
          )
          .toList(),
  );
  return archive;
}

/// Imports every supported file in [archive] atomically.
///
/// Missing fields are filled with the same defaults as the current schema so
/// archives created by older JoyComic versions remain restorable.
void importBackupArchive(Database database, Archive archive) {
  database.execute('BEGIN IMMEDIATE');
  try {
    for (final file in archive) {
      if (!file.isFile) continue;
      final content = utf8.decode(file.content);
      _importBackupFile(database, file.name, content);
    }
    database.execute('COMMIT');
  } catch (error, stackTrace) {
    try {
      database.execute('ROLLBACK');
    } catch (_) {
      // Preserve the archive import error.
    }
    Error.throwWithStackTrace(error, stackTrace);
  }
  final restored = archive.files
      .where((file) => file.isFile)
      .map((file) => file.name)
      .toSet();
  if (restored.contains('favorites.json') ||
      restored.contains('favorite_folders.json')) {
    FavoriteNotifier.instance.loadFromDb(database);
  }
  if (restored.contains('image_favorites.json')) {
    ImageFavoriteNotifier.instance.notifyChanged();
  }
  if (restored.contains('read_records.json')) {
    ReadRecordNotifier.instance.notifyChanged();
  }
}

void _addJsonFile(Archive archive, String name, Object value) {
  final bytes = utf8.encode(jsonEncode(value));
  archive.addFile(ArchiveFile(name, bytes.length, bytes));
}

void _importBackupFile(Database database, String name, String content) {
  if (name == 'read_records.json') {
    for (final item in _decodeBackupRows(name, content)) {
      database.execute(
        '''
        INSERT OR REPLACE INTO read_records
          (source_key, comic_id, title, cover_url, author, chapter_id,
           chapter_title, page_no, page_count, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ''',
        <Object?>[
          _stringValue(item, 'source_key'),
          _stringValue(item, 'comic_id'),
          _stringValue(item, 'title'),
          _stringValue(item, 'cover_url'),
          _stringValue(item, 'author'),
          _stringValue(item, 'chapter_id'),
          _stringValue(item, 'chapter_title'),
          _intValue(item, 'page_no'),
          _intValue(item, 'page_count'),
          _intValue(item, 'updated_at'),
        ],
      );
    }
    return;
  }
  if (name == 'favorites.json') {
    for (final item in _decodeBackupRows(name, content)) {
      final rawFolder = _stringValue(item, 'folder').trim();
      final folder = rawFolder.isEmpty ? '默认收藏' : rawFolder;
      database.execute(
        '''
        INSERT OR IGNORE INTO favorite_folders (name, created_at)
        VALUES (?, ?)
        ''',
        <Object?>[folder, 0],
      );
      database.execute(
        '''
        INSERT OR REPLACE INTO favorites
          (source_key, comic_id, title, cover_url, author, favorited_at, folder)
        VALUES (?, ?, ?, ?, ?, ?, ?)
        ''',
        <Object?>[
          _stringValue(item, 'source_key'),
          _stringValue(item, 'comic_id'),
          _stringValue(item, 'title'),
          _stringValue(item, 'cover_url'),
          _stringValue(item, 'author'),
          _intValue(item, 'favorited_at'),
          folder,
        ],
      );
    }
    return;
  }
  if (name == 'search_history.json') {
    for (final item in _decodeBackupRows(name, content)) {
      database.execute(
        '''
        INSERT OR REPLACE INTO search_history (keyword, created_at)
        VALUES (?, ?)
        ''',
        <Object?>[_stringValue(item, 'keyword'), _intValue(item, 'created_at')],
      );
    }
    return;
  }
  if (name == 'favorite_folders.json') {
    for (final item in _decodeBackupRows(name, content)) {
      final folderName = _stringValue(item, 'name').trim();
      if (folderName.isEmpty) continue;
      database.execute(
        '''
        INSERT OR REPLACE INTO favorite_folders (name, created_at)
        VALUES (?, ?)
        ''',
        <Object?>[folderName, _intValue(item, 'created_at')],
      );
    }
    return;
  }
  if (name == 'image_favorites.json') {
    for (final item in _decodeBackupRows(name, content)) {
      database.execute(
        '''
        INSERT OR REPLACE INTO image_favorites
          (source_key, comic_id, comic_title, ep_id, page_index, image_url, created_at)
        VALUES (?, ?, ?, ?, ?, ?, ?)
        ''',
        <Object?>[
          _stringValue(item, 'source_key'),
          _stringValue(item, 'comic_id'),
          _stringValue(item, 'comic_title'),
          _stringValue(item, 'ep_id'),
          _intValue(item, 'page_index'),
          _stringValue(item, 'image_url'),
          _intValue(item, 'created_at'),
        ],
      );
    }
    return;
  }
  if (name == 'video_history.json') {
    for (final item in _decodeBackupRows(name, content)) {
      database.execute(
        '''
        INSERT OR REPLACE INTO video_history
          (source_key, video_id, title, cover_url, line_index, episode_index,
           episode_name, line_name, episode_url, episode_name_explicit,
           position_ms, duration_ms, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ''',
        <Object?>[
          _stringValue(item, 'source_key'),
          _stringValue(item, 'video_id'),
          _stringValue(item, 'title'),
          _stringValue(item, 'cover_url'),
          _intValue(item, 'line_index'),
          _intValue(item, 'episode_index'),
          _stringValue(item, 'episode_name'),
          _stringValue(item, 'line_name'),
          _stringValue(item, 'episode_url'),
          _nullableBoolIntValue(item, 'episode_name_explicit'),
          _intValue(item, 'position_ms'),
          _intValue(item, 'duration_ms'),
          _intValue(item, 'updated_at'),
        ],
      );
    }
  }
}

List<Map<String, Object?>> _decodeBackupRows(String name, String content) {
  final decoded = jsonDecode(content);
  if (decoded is! List) {
    throw FormatException('$name must contain a JSON array');
  }
  return <Map<String, Object?>>[
    for (final row in decoded)
      if (row is Map)
        <String, Object?>{
          for (final entry in row.entries)
            if (entry.key is String) entry.key as String: entry.value,
        }
      else
        throw FormatException('$name contains a non-object row'),
  ];
}

String _stringValue(Map<String, Object?> row, String key) {
  final value = row[key];
  return value == null ? '' : value.toString();
}

int _intValue(Map<String, Object?> row, String key) {
  final value = row[key];
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

int? _nullableBoolIntValue(Map<String, Object?> row, String key) {
  final value = row[key];
  if (value == null) return null;
  if (value is bool) return value ? 1 : 0;
  if (value is int) return value != 0 ? 1 : 0;
  if (value is num) return value != 0 ? 1 : 0;
  final parsed = int.tryParse(value.toString());
  if (parsed != null) return parsed != 0 ? 1 : 0;
  final normalized = value.toString().trim().toLowerCase();
  if (normalized == 'true') return 1;
  if (normalized == 'false') return 0;
  return null;
}

// 目录返回顺序由服务器决定。只比较本应用生成的有效日期。
String? _latestBackup(Iterable<String> hrefs) {
  final pattern = RegExp(r'^backup_(\d{4}-\d{2}-\d{2})\.zip$');
  String? latest;
  DateTime? latestDate;
  for (final href in hrefs) {
    final uri = Uri.tryParse(href);
    if (uri == null || uri.pathSegments.isEmpty) continue;
    final stamp = pattern.firstMatch(uri.pathSegments.last)?.group(1);
    if (stamp == null) continue;
    final date = DateTime.tryParse('${stamp}T00:00:00Z');
    if (date == null || !date.toIso8601String().startsWith(stamp)) continue;
    if (latestDate == null || date.isAfter(latestDate)) {
      latestDate = date;
      latest = uri.path == uri.pathSegments.last
          ? 'joycomic_backups/$href'
          : href;
    }
  }
  return latest;
}

/// WebDAV 同步服务。
class WebDavSync {
  WebDavSync(this.client);
  final WebDavClient client;

  /// 备份数据到 WebDAV。
  ///
  /// 打包内容：阅读记录 + 收藏数据 → joycomic_backup_日期.zip
  Future<String?> backup({SyncProgressCallback? onProgress}) async {
    try {
      onProgress?.call('正在打包数据...', 0.1);

      // 1. 从 DB 导出数据并创建归档。
      final archive = exportBackupArchive(JoyDatabase.instance.core);
      final encoded = ZipEncoder().encode(archive);

      // 3. 写临时文件
      final tmpDir = Directory.systemTemp;
      final date = DateTime.now().toIso8601String().split('T').first;
      final zipPath = p.join(tmpDir.path, 'joycomic_backup_$date.zip');
      await File(zipPath).writeAsBytes(encoded);

      onProgress?.call('正在上传到 WebDAV...', 0.5);

      // 4. 确保远程目录存在
      await client.createDirectory('joycomic_backups');

      // 5. 上传
      final remotePath = 'joycomic_backups/backup_$date.zip';
      final result = await client.uploadFile(
        localPath: zipPath,
        remotePath: remotePath,
        onProgress: (sent, total) {
          onProgress?.call('上传中...', 0.5 + (sent / total * 0.4));
        },
      );

      // 6. 清理临时文件
      await File(zipPath).delete();

      if (!result.isSuccess) return result.error;
      onProgress?.call('备份完成', 1.0);
      Log.i('WebDAV backup done', remotePath);
      return null; // 成功
    } catch (e) {
      Log.e('WebDAV backup failed', error: e);
      return e.toString();
    }
  }

  /// 从 WebDAV 恢复数据。
  Future<String?> restore({SyncProgressCallback? onProgress}) async {
    try {
      onProgress?.call('正在列出远程备份...', 0.0);

      // 1. 列出远程备份目录
      final listResult = await client.listDirectory('joycomic_backups');
      if (!listResult.isSuccess) return listResult.error;

      final latest = _latestBackup(listResult.data ?? const []);
      if (latest == null) return '没有找到备份文件';

      onProgress?.call('正在下载备份...', 0.2);

      // 2. 下载 zip
      final tmpDir = Directory.systemTemp;
      final zipPath = p.join(tmpDir.path, 'joycomic_restore.zip');
      final dlResult = await client.downloadFile(
        remotePath: latest,
        localPath: zipPath,
        onProgress: (received, total) {
          onProgress?.call('下载中...', 0.2 + (received / total * 0.3));
        },
      );
      if (!dlResult.isSuccess) return dlResult.error;

      onProgress?.call('正在解压恢复...', 0.6);

      // 3. 解压
      final bytes = await File(zipPath).readAsBytes();
      final archive = ZipDecoder().decodeBytes(bytes);

      // 4. 在单一事务内恢复整个归档。
      importBackupArchive(JoyDatabase.instance.core, archive);

      // 5. 清理
      await File(zipPath).delete();

      onProgress?.call('恢复完成', 1.0);
      Log.i('WebDAV restore done', '${archive.files.length} files');
      return null;
    } catch (e) {
      Log.e('WebDAV restore failed', error: e);
      return e.toString();
    }
  }
}
