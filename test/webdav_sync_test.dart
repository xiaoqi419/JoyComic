import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:joycomic/database/favorites_helper.dart';
import 'package:joycomic/database/image_favorites_helper.dart';
import 'package:joycomic/database/joy_database.dart';
import 'package:joycomic/database/read_record_helper.dart';
import 'package:joycomic/foundation/webdav_client.dart';
import 'package:joycomic/foundation/webdav_sync.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test(
    'restore selects the newest valid backup regardless of listing order',
    () async {
      final client = _ListingClient();
      await WebDavSync(client).restore();
      expect(client.requested, 'joycomic_backups/backup_2026-12-13.zip');
    },
  );

  test(
    'downloads resolve DAV hrefs against the configured subdirectory once',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final origin = 'http://127.0.0.1:${server.port}';
      const path = '/dav/user/joycomic_backups/backup_2026-12-13.zip';
      final paths = <String>[];
      server.listen((request) {
        paths.add(request.uri.path);
        request.response.write('data');
        request.response.close();
      });
      final client = WebDavClient(
        WebDavConfig(url: '$origin/dav/user/', username: '', password: ''),
      );
      final dir = await Directory.systemTemp.createTemp('joy-dav-');
      addTearDown(() => dir.delete(recursive: true));
      for (final href in [
        path,
        '$origin$path',
        'joycomic_backups/backup_2026-12-13.zip',
      ]) {
        final result = await client.downloadFile(
          remotePath: href,
          localPath: '${dir.path}/test.zip',
        );
        expect(result.error, isNull);
      }
      expect(paths, [path, path, path]);
    },
  );

  group('WebDAV database archive', () {
    test('round-trips every field in the current core schema', () {
      final source = sqlite3.openInMemory();
      final target = sqlite3.openInMemory();
      addTearDown(source.dispose);
      addTearDown(target.dispose);
      JoyDatabase.migrateCore(source);
      JoyDatabase.migrateCore(target);

      source.execute(
        '''
        INSERT INTO read_records
          (source_key, comic_id, title, cover_url, author, chapter_id,
           chapter_title, page_no, page_count, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ''',
        <Object?>[
          'jm',
          'comic-1',
          '完整标题',
          'https://img.test/read.jpg',
          '阅读作者',
          'chapter-7',
          '第七话',
          6,
          18,
          123456789,
        ],
      );
      source.execute(
        '''
        INSERT INTO favorites
          (source_key, comic_id, title, cover_url, author, favorited_at, folder)
        VALUES (?, ?, ?, ?, ?, ?, ?)
        ''',
        <Object?>[
          'picacg',
          'favorite-2',
          '收藏标题',
          'https://img.test/favorite.jpg',
          '收藏作者',
          987654321,
          '我的精选',
        ],
      );
      source.execute(
        'INSERT INTO search_history (keyword, created_at) VALUES (?, ?)',
        <Object?>['完整搜索', 24680],
      );
      source.execute(
        'INSERT OR REPLACE INTO favorite_folders (name, created_at) VALUES (?, ?)',
        <Object?>['空分类夹', 13579],
      );
      source.execute(
        '''
        INSERT INTO image_favorites
          (source_key, comic_id, comic_title, ep_id, page_index, image_url, created_at)
        VALUES (?, ?, ?, ?, ?, ?, ?)
        ''',
        <Object?>[
          'jm',
          'comic-1',
          '完整标题',
          'ep-9',
          4,
          'https://img.test/page4.jpg',
          556677,
        ],
      );
      source.execute(
        '''
        INSERT INTO video_history
          (source_key, video_id, title, cover_url, line_index, episode_index,
           episode_name, line_name, episode_url, episode_name_explicit,
           position_ms, duration_ms, updated_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ''',
        <Object?>[
          'picacg',
          '170864',
          '镀金时代 第四季',
          'https://img.test/vod.webp',
          1,
          3,
          '第4集',
          'LineB_Explicit',
          'https://cdn.example/ep4.m3u8',
          1,
          95000,
          2400000,
          778899,
        ],
      );

      final archive = exportBackupArchive(source);
      FavoriteNotifier.instance.loadFromDb(target);
      final revision = FavoriteNotifier.instance.revision;
      final images = ImageFavoriteNotifier.instance.revision;
      final history = ReadRecordNotifier.instance.revision;
      importBackupArchive(target, archive);
      expect(
        FavoriteNotifier.instance.isFavorited('picacg', 'favorite-2'),
        isTrue,
      );
      expect(FavoriteNotifier.instance.revision, revision + 1);
      expect(ImageFavoriteNotifier.instance.revision, images + 1);
      expect(ReadRecordNotifier.instance.revision, history + 1);

      expect(_row(target, 'read_records'), <String, Object?>{
        'source_key': 'jm',
        'comic_id': 'comic-1',
        'title': '完整标题',
        'cover_url': 'https://img.test/read.jpg',
        'author': '阅读作者',
        'chapter_id': 'chapter-7',
        'chapter_title': '第七话',
        'page_no': 6,
        'page_count': 18,
        'updated_at': 123456789,
      });
      expect(_row(target, 'favorites'), <String, Object?>{
        'source_key': 'picacg',
        'comic_id': 'favorite-2',
        'title': '收藏标题',
        'cover_url': 'https://img.test/favorite.jpg',
        'author': '收藏作者',
        'favorited_at': 987654321,
        'folder': '我的精选',
      });
      expect(_row(target, 'search_history'), containsPair('keyword', '完整搜索'));
      expect(_row(target, 'search_history'), containsPair('created_at', 24680));
      expect(
        target
            .select(
              'SELECT name, created_at FROM favorite_folders WHERE name = ?',
              <Object?>['空分类夹'],
            )
            .single,
        <String, Object?>{'name': '空分类夹', 'created_at': 13579},
      );
      expect(_row(target, 'image_favorites'), <String, Object?>{
        'id': 1,
        'source_key': 'jm',
        'comic_id': 'comic-1',
        'comic_title': '完整标题',
        'ep_id': 'ep-9',
        'page_index': 4,
        'image_url': 'https://img.test/page4.jpg',
        'created_at': 556677,
      });
      expect(_row(target, 'video_history'), <String, Object?>{
        'source_key': 'picacg',
        'video_id': '170864',
        'title': '镀金时代 第四季',
        'cover_url': 'https://img.test/vod.webp',
        'line_index': 1,
        'episode_index': 3,
        'episode_name': '第4集',
        'line_name': 'LineB_Explicit',
        'episode_url': 'https://cdn.example/ep4.m3u8',
        'episode_name_explicit': 1,
        'position_ms': 95000,
        'duration_ms': 2400000,
        'updated_at': 778899,
      });
    });

    test('imports legacy backups with current-schema defaults', () {
      final database = sqlite3.openInMemory();
      addTearDown(database.dispose);
      JoyDatabase.migrateCore(database);

      final archive = Archive()
        ..addFile(
          _jsonFile('read_records.json', <Map<String, Object?>>[
            <String, Object?>{
              'source_key': 'jm',
              'comic_id': 'legacy-read',
              'chapter_id': 'legacy-chapter',
              'page_no': 4,
              'updated_at': 55,
            },
          ]),
        )
        ..addFile(
          _jsonFile('favorites.json', <Map<String, Object?>>[
            <String, Object?>{
              'source_key': 'picacg',
              'comic_id': 'legacy-favorite',
              'title': '旧收藏',
              'cover_url': 'legacy-cover',
              'favorited_at': 66,
            },
          ]),
        )
        ..addFile(
          _jsonFile('video_history.json', <Map<String, Object?>>[
            <String, Object?>{
              'source_key': 'picacg',
              'video_id': 'legacy-vod',
              'title': '旧视频',
              'line_index': 0,
              'episode_index': 1,
              'episode_name': '第2集',
              'position_ms': 42000,
              'updated_at': 88,
            },
          ]),
        );

      importBackupArchive(database, archive);

      expect(_row(database, 'read_records'), <String, Object?>{
        'source_key': 'jm',
        'comic_id': 'legacy-read',
        'title': '',
        'cover_url': '',
        'author': '',
        'chapter_id': 'legacy-chapter',
        'chapter_title': '',
        'page_no': 4,
        'page_count': 0,
        'updated_at': 55,
      });
      expect(_row(database, 'favorites'), <String, Object?>{
        'source_key': 'picacg',
        'comic_id': 'legacy-favorite',
        'title': '旧收藏',
        'cover_url': 'legacy-cover',
        'author': '',
        'favorited_at': 66,
        'folder': '默认收藏',
      });
      expect(_row(database, 'video_history'), <String, Object?>{
        'source_key': 'picacg',
        'video_id': 'legacy-vod',
        'title': '旧视频',
        'cover_url': '',
        'line_index': 0,
        'episode_index': 1,
        'episode_name': '第2集',
        'line_name': '',
        'episode_url': '',
        'episode_name_explicit': null,
        'position_ms': 42000,
        'duration_ms': 0,
        'updated_at': 88,
      });
    });

    test('rolls back every restored file when one archive entry fails', () {
      final database = sqlite3.openInMemory();
      addTearDown(database.dispose);
      JoyDatabase.migrateCore(database);

      final archive = Archive()
        ..addFile(
          _jsonFile('read_records.json', <Map<String, Object?>>[
            <String, Object?>{'source_key': 'jm', 'comic_id': 'must-rollback'},
          ]),
        )
        ..addFile(
          ArchiveFile(
            'favorites.json',
            utf8.encode('{invalid json').length,
            utf8.encode('{invalid json'),
          ),
        );

      final revision = FavoriteNotifier.instance.revision;
      expect(
        () => importBackupArchive(database, archive),
        throwsA(isA<FormatException>()),
      );
      expect(FavoriteNotifier.instance.revision, revision);
      expect(
        database
            .select('SELECT COUNT(*) AS count FROM read_records')
            .single['count'],
        0,
      );
      expect(
        database
            .select('SELECT COUNT(*) AS count FROM favorites')
            .single['count'],
        0,
      );
    });
  });
}

class _ListingClient extends WebDavClient {
  _ListingClient()
    : super(
        const WebDavConfig(
          url: 'https://dav.test/',
          username: '',
          password: '',
        ),
      );

  String? requested;

  @override
  Future<WebDavResult<List<String>>> listDirectory(String path) async =>
      WebDavResult(
        data: [
          '$path/backup_2026-12-13.zip',
          '$path/backup_2026-12-01.zip',
          '$path/backup_2026-12-32.zip',
          '$path/unrelated.zip',
        ],
      );

  @override
  Future<WebDavResult<File>> downloadFile({
    required String remotePath,
    required String localPath,
    void Function(int, int)? onProgress,
  }) async {
    requested = remotePath;
    return const WebDavResult(error: 'Stopped before writing to disk');
  }
}

ArchiveFile _jsonFile(String name, Object value) {
  final bytes = utf8.encode(jsonEncode(value));
  return ArchiveFile(name, bytes.length, bytes);
}

Map<String, Object?> _row(Database database, String table) {
  final row = database.select('SELECT * FROM $table').single;
  return <String, Object?>{for (final key in row.keys) key: row[key]};
}
