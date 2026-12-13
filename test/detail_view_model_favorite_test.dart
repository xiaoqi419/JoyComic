import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:joycomic/comic_source/comic_source.dart';
import 'package:joycomic/database/favorites_helper.dart';
import 'package:joycomic/database/joy_database.dart';
import 'package:joycomic/network/res.dart';
import 'package:joycomic/theme/app_theme.dart';
import 'package:joycomic/views/detail/detail_view_model.dart';
import 'package:joycomic/views/detail/widgets/detail_actions.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  test(
    'detail favorite toggle notifies FavoriteNotifier exactly once',
    () async {
      final database = sqlite3.openInMemory();
      addTearDown(database.dispose);
      JoyDatabase.migrateCore(database);

      final notifier = FavoriteNotifier.instance;
      notifier.loadFromDb(database);
      final revision = notifier.revision;

      final helper = FavoritesHelper(database, (_, _, _) async {});
      final source = ComicSource.named(
        name: 'Test source',
        key: 'test-source',
        filePath: 'test',
        loadComicInfo: (_) async => const Res(
          ComicInfoData(
            title: 'Comic',
            subTitle: null,
            cover: '',
            description: null,
            tags: <String, List<String>>{},
            chapters: null,
            thumbnails: null,
            sourceKey: 'test-source',
            comicId: 'comic-1',
            authors: <String>['Typed author'],
          ),
        ),
      );
      ComicSource.sources.add(source);
      addTearDown(() => ComicSource.sources.remove(source));
      final viewModel = DetailViewModel(
        sourceKey: 'test-source',
        comicId: 'comic-1',
        favoritesHelper: helper,
      );
      addTearDown(viewModel.dispose);
      await viewModel.load();

      var notifications = 0;
      void listener() => notifications++;
      notifier.addListener(listener);
      addTearDown(() => notifier.removeListener(listener));

      await viewModel.toggleFavorite();

      expect(viewModel.isFavorite, isTrue);
      expect(notifications, 1);
      expect(notifier.revision, revision + 1);
    },
  );

  test(
    'toggleFavorite(localOnly: true) saves locally without calling remote and tracks favoriteLoading',
    () async {
      final database = sqlite3.openInMemory();
      addTearDown(database.dispose);
      JoyDatabase.migrateCore(database);
      FavoriteNotifier.instance.loadFromDb(database);

      var remoteCalls = 0;
      final helper = FavoritesHelper(database, (_, _, _) async {
        remoteCalls++;
      });
      final source = ComicSource.named(
        name: 'Local fav source',
        key: 'local-fav-source',
        filePath: 'test',
        loadComicInfo: (id) async => Res(
          ComicInfoData(
            title: 'Local Comic',
            subTitle: null,
            cover: 'https://img.example/cover.jpg',
            description: null,
            tags: const <String, List<String>>{},
            chapters: null,
            thumbnails: null,
            sourceKey: 'local-fav-source',
            comicId: id,
            authors: const <String>['Author'],
          ),
        ),
      );
      ComicSource.sources.add(source);
      addTearDown(() => ComicSource.sources.remove(source));

      final viewModel = DetailViewModel(
        sourceKey: 'local-fav-source',
        comicId: 'comic-local',
        favoritesHelper: helper,
      );
      addTearDown(viewModel.dispose);
      await viewModel.load();

      final observedLoading = <bool>[];
      viewModel.addListener(() => observedLoading.add(viewModel.favoriteLoading));

      await viewModel.toggleFavorite(localOnly: true);

      expect(remoteCalls, 0);
      expect(viewModel.isFavorite, isTrue);
      expect(viewModel.favoriteLoading, isFalse);
      expect(observedLoading, <bool>[true, false]);
      expect(helper.get('local-fav-source', 'comic-local'), isNotNull);

      // Remote path exposes favoriteLoading == true while in-flight.
      final gate = Completer<void>();
      final remoteHelper = FavoritesHelper(database, (_, _, _) => gate.future);
      final remoteVm = DetailViewModel(
        sourceKey: 'local-fav-source',
        comicId: 'comic-remote',
        favoritesHelper: remoteHelper,
      );
      addTearDown(remoteVm.dispose);
      await remoteVm.load();

      final pending = remoteVm.toggleFavorite();
      expect(remoteVm.favoriteLoading, isTrue);
      gate.complete();
      await pending;
      expect(remoteVm.favoriteLoading, isFalse);
      expect(remoteVm.isFavorite, isTrue);
    },
  );

  testWidgets(
    'DetailActions shows spinner and disables tap while favoriteLoading is true',
    (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: DetailActions(
              isFavorite: false,
              favoriteLoading: true,
              canRead: true,
              readLabel: '开始阅读',
              onFavorite: () => taps++,
              onRead: () {},
            ),
          ),
        ),
      );

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byTooltip('收藏中…'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('detail-favorite-button')));
      await tester.pump();
      expect(taps, 0);
    },
  );
}
