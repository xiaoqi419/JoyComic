import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:joycomic/database/favorites_helper.dart';
import 'package:joycomic/database/image_favorites_helper.dart';
import 'package:joycomic/database/joy_database.dart';
import 'package:joycomic/foundation/cache_manager.dart';
import 'package:joycomic/foundation/comic_link_resolver.dart';
import 'package:joycomic/foundation/tag_translator.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

void main() {
  test('TagTranslator translates namespaces, tags, and suggests bilingual matches', () {
    final translator = TagTranslator.forTesting(<String, Map<String, String>>{
      'rows': <String, String>{'female': '女性', 'artist': '艺术家'},
      'female': <String, String>{
        'kimono': '和服',
        'schoolgirl uniform': '水手服',
      },
      'language': <String, String>{'chinese': '中文'},
    });

    expect(translator.isLoaded, isTrue);
    expect(translator.translateNamespace('female'), '女性');
    expect(translator.translateTag('female:kimono'), '和服');
    expect(translator.translateTag('schoolgirl_uniform'), '水手服');
    expect(translator.translateTag('chinese'), '中文');
    expect(translator.translateTag('unknown_tag'), 'unknown_tag');

    final enSuggestions = translator.suggestTags('kim');
    expect(enSuggestions.single.tag, 'kimono');
    expect(enSuggestions.single.translated, '和服');

    final zhSuggestions = translator.suggestTags('和服');
    expect(zhSuggestions.single.tag, 'kimono');
  });

  testWidgets('TagTranslator loads bundled assets/tags.json cleanly', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await TagTranslator.instance.ensureLoaded();
    });
    expect(TagTranslator.instance.isLoaded, isTrue);
    expect(TagTranslator.instance.translateNamespace('female'), '女性');
  });

  test('resolveComicLinkOrId resolves URLs, source prefixes, and numeric IDs', () {
    expect(
      resolveComicLinkOrId('JM1494761')?.sourceKey,
      'jm',
    );
    expect(
      resolveComicLinkOrId('https://18comic.vip/album/1494761/'),
      isA<ResolvedComicLink>()
          .having((r) => r.sourceKey, 'sourceKey', 'jm')
          .having((r) => r.comicId, 'comicId', '1494761'),
    );
    expect(
      resolveComicLinkOrId('https://e-hentai.org/g/301122/abcdef1234/'),
      isA<ResolvedComicLink>()
          .having((r) => r.sourceKey, 'sourceKey', 'eh')
          .having((r) => r.comicId, 'comicId', '301122/abcdef1234'),
    );
    expect(
      resolveComicLinkOrId('nh512345'),
      isA<ResolvedComicLink>()
          .having((r) => r.sourceKey, 'sourceKey', 'nhentai')
          .having((r) => r.comicId, 'comicId', '512345'),
    );
    expect(
      resolveComicLinkOrId('https://hitomi.la/doujinshi/sample-4378108.html'),
      isA<ResolvedComicLink>()
          .having((r) => r.sourceKey, 'sourceKey', 'hitomi')
          .having((r) => r.comicId, 'comicId', '4378108'),
    );
    expect(
      resolveComicLinkOrId('https://www.wnacg.com/photos-index-aid-409496.html'),
      isA<ResolvedComicLink>()
          .having((r) => r.sourceKey, 'sourceKey', 'htmanga')
          .having((r) => r.comicId, 'comicId', '409496'),
    );
    expect(
      resolveComicLinkOrId('409496', preferredSourceKey: 'htmanga')?.sourceKey,
      'htmanga',
    );
    expect(
      resolveComicLinkOrId('409496', preferredSourceKey: 'all')?.sourceKey,
      'jm',
    );
  });

  test('JoyDatabase v2 migrates legacy favorites & supports multi-folder and image favorites', () {
    final db = sqlite3.openInMemory();
    addTearDown(db.dispose);

    // Simulate an older v1 favorites table without `folder`.
    db.execute('''
      CREATE TABLE favorites (
        source_key TEXT NOT NULL,
        comic_id TEXT NOT NULL,
        title TEXT NOT NULL DEFAULT '',
        cover_url TEXT NOT NULL DEFAULT '',
        author TEXT NOT NULL DEFAULT '',
        favorited_at INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (source_key, comic_id)
      )
    ''');
    db.execute(
      "INSERT INTO favorites VALUES ('jm', '100', 'Old Comic', 'c', 'a', 1)",
    );

    JoyDatabase.migrateCore(db);
    expect(JoyDatabase.coreSchemaVersion, greaterThanOrEqualTo(2));

    final favHelper = FavoritesHelper(db);
    expect(favHelper.list().single.folder, defaultFavoriteFolder);
    expect(favHelper.listFolders(), contains(defaultFavoriteFolder));

    favHelper.createFolder('精选');
    favHelper.moveToFolder('jm', '100', '精选');
    expect(favHelper.getByFolder('精选').single.comicId, '100');

    favHelper.deleteFolder('精选');
    expect(favHelper.get('jm', '100')?.folder, defaultFavoriteFolder);

    final imgHelper = ImageFavoritesHelper(db);
    imgHelper.add(
      sourceKey: 'eh',
      comicId: '301122/abcdef1234',
      comicTitle: 'Sketchbook',
      epId: '1',
      pageIndex: 4,
      imageUrl: 'https://example.com/p5.jpg',
    );
    expect(imgHelper.count(), 1);
    expect(
      imgHelper.isFavorited(
        sourceKey: 'eh',
        comicId: '301122/abcdef1234',
        epId: '1',
        pageIndex: 4,
      ),
      isTrue,
    );
    imgHelper.remove(
      sourceKey: 'eh',
      comicId: '301122/abcdef1234',
      epId: '1',
      pageIndex: 4,
    );
    expect(imgHelper.count(), 0);
  });

  test('CacheManager.enforceCacheLimit deletes oldest files when budget exceeded', () async {
    final root = await Directory.systemTemp.createTemp('joycomic_cache_limit_');
    addTearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });

    final cacheDir = Directory(p.join(root.path, 'cache'))..createSync();
    final tempDir = Directory(p.join(root.path, 'temp'))..createSync();
    final logDir = Directory(p.join(root.path, 'logs'))..createSync();
    final dlTempDir = Directory(p.join(root.path, 'dl_temp'))..createSync();

    final oldFile = File(p.join(cacheDir.path, 'old.bin'))
      ..writeAsBytesSync(List<int>.filled(600, 1));
    oldFile.setLastModifiedSync(DateTime(2025, 1, 1));

    final newFile = File(p.join(cacheDir.path, 'new.bin'))
      ..writeAsBytesSync(List<int>.filled(600, 2));
    newFile.setLastModifiedSync(DateTime(2026, 12, 1));

    final manager = CacheManager(
      rootDirectory: root,
      cacheDirectory: cacheDir,
      temporaryDirectory: tempDir,
      logDirectory: logDir,
      downloadTemporaryDirectory: dlTempDir,
    );

    final freed = await manager.enforceCacheLimit(maxBytes: 900);
    expect(freed, 600);
    expect(await oldFile.exists(), isFalse);
    expect(await newFile.exists(), isTrue);
  });
}
