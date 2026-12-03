import 'package:flutter_test/flutter_test.dart';
import 'package:joycomic/comic_source/comic_source.dart';
import 'package:joycomic/database/favorites_helper.dart';
import 'package:joycomic/database/joy_database.dart';
import 'package:joycomic/database/read_record_helper.dart';
import 'package:joycomic/network/jm/jm_network.dart';
import 'package:joycomic/network/jm/jm_parsing.dart';
import 'package:joycomic/network/res.dart';
import 'package:joycomic/network/source_state.dart';
import 'package:joycomic/views/detail/detail_view_model.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  group('parseJmImageNames', () {
    test('parses String items, Map entries, and scalar single value', () {
      expect(
        parseJmImageNames(<Object?>[
          ' 00001.webp ',
          <String, dynamic>{'image': '00002.webp'},
          <String, dynamic>{'url': 'https://cdn.example/00003.webp'},
          <String, dynamic>{'src': '00004.webp'},
          '',
          null,
        ]),
        <String>[
          '00001.webp',
          '00002.webp',
          'https://cdn.example/00003.webp',
          '00004.webp',
        ],
      );

      expect(parseJmImageNames('single.webp'), <String>['single.webp']);
    });
  });

  group('JmNetwork chapter fallback', () {
    test('getChapter accepts Map-format image entries', () async {
      final network = JmNetwork(
        getRequest: (url) async {
          final uri = Uri.parse(url);
          if (uri.path.endsWith('/chapter')) {
            return const Res<dynamic>(<String, dynamic>{
              'images': <Object?>[
                <String, dynamic>{'image': '00001.webp'},
                <String, dynamic>{'url': 'https://cdn.example/00002.webp'},
              ],
            });
          }
          return const Res<dynamic>.error('unexpected GET');
        },
      );
      network.state = _TestJmState(imageBaseUrl: 'https://cdn.example');

      final res = await network.getChapter('2001');
      expect(res.error, isFalse);
      expect(res.data, <String>[
        'https://cdn.example/media/photos/2001/00001.webp',
        'https://cdn.example/00002.webp',
      ]);
    });

    test(
      'multi-chapter getComicPages falls back to /album images when /chapter is empty',
      () async {
        final network = JmNetwork(
          getRequest: (url) async {
            final uri = Uri.parse(url);
            if (uri.path.endsWith('/chapter')) {
              return const Res<dynamic>(<String, dynamic>{
                'images': <dynamic>[],
              });
            }
            if (uri.path.endsWith('/album')) {
              return const Res<dynamic>(<String, dynamic>{
                'name': 'Chapter 2 as album',
                'series_id': '1000',
                'series': <dynamic>[],
                'images': <Object?>[
                  '00001.webp',
                  <String, dynamic>{'image': '00002.webp'},
                ],
              });
            }
            return const Res<dynamic>.error('unexpected GET');
          },
        );
        network.state = _TestJmState(imageBaseUrl: 'https://cdn.example');

        final res = await network.getComicPages('1000', '2002');
        expect(res.error, isFalse);
        expect(res.data, <String>[
          'https://cdn.example/media/photos/2002/00001.webp',
          'https://cdn.example/media/photos/2002/00002.webp',
        ]);
      },
    );

    test(
      'multi-chapter getComicPages falls back to /album total_photos sequential CDN when /chapter fails',
      () async {
        final network = JmNetwork(
          getRequest: (url) async {
            final uri = Uri.parse(url);
            if (uri.path.endsWith('/chapter')) {
              return const Res<dynamic>.error('chapter endpoint unavailable');
            }
            if (uri.path.endsWith('/album')) {
              return const Res<dynamic>(<String, dynamic>{
                'name': 'Chapter 3 sequential',
                'series_id': '1000',
                'series': <dynamic>[],
                'images': <dynamic>[],
                'total_photos': 3,
              });
            }
            return const Res<dynamic>.error('unexpected GET');
          },
        );
        network.state = _TestJmState(imageBaseUrl: 'https://cdn.example');

        final res = await network.getComicPages('1000', '2003');
        expect(res.error, isFalse);
        expect(res.data, <String>[
          'https://cdn.example/media/photos/2003/00001.webp',
          'https://cdn.example/media/photos/2003/00002.webp',
          'https://cdn.example/media/photos/2003/00003.webp',
        ]);
      },
    );

    test(
      'multi-chapter album does NOT synthesize 1200 fake pages from series total_photos',
      () async {
        final network = JmNetwork(
          getRequest: (url) async {
            final uri = Uri.parse(url);
            if (uri.path.endsWith('/chapter')) {
              return const Res<dynamic>.error('chapter unavailable');
            }
            if (uri.path.endsWith('/album')) {
              return const Res<dynamic>(<String, dynamic>{
                'name': 'Long Multi-Chapter Series',
                'series_id': '5000',
                'total_photos': 1200,
                'images': <dynamic>[],
                'series': <Object?>[
                  <String, dynamic>{'id': '5000', 'sort': '1', 'name': '第1话'},
                  <String, dynamic>{'id': '5001', 'sort': '2', 'name': '第2话'},
                ],
              });
            }
            return const Res<dynamic>.error('unexpected GET');
          },
        );
        network.state = _TestJmState(imageBaseUrl: 'https://cdn.example');

        // Chapter 1 shares id with comicId: should NOT synthesize 1200 pages.
        final resFirst = await network.getComicPages('5000', '5000');
        expect(resFirst.error, isTrue);

        // Chapter 2 falling back to series /album: should NOT synthesize 1200 pages either.
        final resSecond = await network.getComicPages('5000', '5001');
        expect(resSecond.error, isTrue);
      },
    );
  });

  group('DetailViewModel chapter thumbnail cache eviction', () {
    test('evicts null result so a subsequent call retries and succeeds', () async {
      var attempt = 0;
      const chapter = ComicChapter(id: 'ep-1', title: '第一话', order: 1);
      final source = ComicSource.named(
        name: 'Retry Thumb',
        key: 'retry-thumb',
        filePath: 'test',
        loadComicInfo: (_) async => Res<ComicInfoData>(
          ComicInfoData.snapshot(
            title: 'Comic',
            subTitle: 'Author',
            cover: 'cover',
            description: 'desc',
            tags: const <String, List<String>>{},
            chapters: const <String, String>{'ep-1': '第一话'},
            thumbnails: null,
            sourceKey: 'retry-thumb',
            comicId: 'comic-1',
            chapterList: const <ComicChapter>[chapter],
          ),
        ),
        loadComicPages: (_, __) async {
          attempt++;
          if (attempt == 1) {
            return const Res<List<String>>(null, errorMessage: 'transient');
          }
          return const Res<List<String>>(<String>['https://img.example/1.jpg']);
        },
      );

      final database = sqlite3.openInMemory();
      addTearDown(database.dispose);
      JoyDatabase.migrateCore(database);
      FavoriteNotifier.instance.loadFromDb(database);
      ComicSource.sources.add(source);
      addTearDown(() => ComicSource.sources.remove(source));

      final vm = DetailViewModel(
        sourceKey: source.key,
        comicId: 'comic-1',
        favoritesHelper: FavoritesHelper(database),
        readRecordHelper: ReadRecordHelper(database),
      );
      addTearDown(vm.dispose);

      await vm.load();
      final first = await vm.loadChapterThumbnailDescriptor(chapter);
      expect(first, isNull);

      final second = await vm.loadChapterThumbnailDescriptor(chapter);
      expect(second, isNotNull);
      expect(second!.url, 'https://img.example/1.jpg');
      expect(attempt, 2);
    });
  });
}

class _TestJmState implements JmState {
  _TestJmState({required this.imageBaseUrl});

  @override
  String avs = '';
  @override
  String apiBaseUrl = 'https://api.example';
  @override
  String imageBaseUrl;
  @override
  String preferredDomain = '';
  @override
  List<JmShunt> shunts = const <JmShunt>[];
  @override
  int selectedShuntKey = 0;
  @override
  String? username;

  @override
  Future<void> clearAvs() async => avs = '';
  @override
  List<String>? getAccount() => null;
  @override
  Future<bool> reLogin() async => true;
  @override
  Future<void> setAvs(String value) async => avs = value;
  @override
  void setApiBaseUrl(String url) => apiBaseUrl = url;
  @override
  void setImageBaseUrl(String url) => imageBaseUrl = url;
  @override
  void setPreferredDomain(String domain) => preferredDomain = domain;
  @override
  void setSelectedShuntKey(int key) => selectedShuntKey = key;
  @override
  void setShunts(List<JmShunt> value) => shunts = value;
}
