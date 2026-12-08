import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:joycomic/database/image_favorites_helper.dart';
import 'package:joycomic/database/joy_database.dart';
import 'package:joycomic/database/read_record_helper.dart';
import 'package:joycomic/network/res.dart';
import 'package:joycomic/views/reader/providers/reader_provider.dart';
import 'package:joycomic/views/reader/state/comic_state.dart';
import 'package:joycomic/views/reader/state/read_mode.dart';
import 'package:joycomic/views/reader/widgets/app_bar.dart';
import 'package:provider/provider.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  for (final mode in <ReadMode>[
    ReadMode.doubleLeftToRight,
    ReadMode.doubleRightToLeft,
  ]) {
    testWidgets(
      'ReaderAppBar bookmark uses original singlePageNo in ${mode.name} (R-01)',
      (tester) async {
        final db = sqlite3.openInMemory();
        addTearDown(db.dispose);
        JoyDatabase.migrateCore(db);
        final imageFavs = ImageFavoritesHelper(db);
        final readRecords = ReadRecordHelper(db);

        const chapter = ReaderChapter(id: 'ep-1', order: 1, name: '第1话');
        final provider = ReaderProvider(
          state: const ComicState(
            id: 'comic-r01',
            title: 'Double Page Test',
            chapters: <ReaderChapter>[chapter],
            chapter: chapter,
            pageNo: 0,
            sourceKey: 'jm',
          ),
          imageLoader: (_, __) async =>
              const Res(<String>['url-0', 'url-1', 'url-2', 'url-3']),
          readRecordHelper: readRecords,
          readRecordDebounce: const Duration(milliseconds: 10),
        );

        await tester.pumpWidget(
          ChangeNotifierProvider<ReaderProvider>(
            create: (_) => provider,
            child: MaterialApp(
              home: Scaffold(
                body: Stack(
                  children: <Widget>[
                    ReaderAppBar(imageFavoritesHelper: imageFavs),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 20));
        provider.readMode = mode;
        // Flip to second double-page screen (original 0-based page 2 = 3rd image).
        provider.onPageNoChanged(2);
        expect(provider.pageNo, 1);
        expect(provider.singlePageNo, 2);
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('reader-bookmark-page-button')));
        await tester.pumpAndSettle();

        expect(
          imageFavs.isFavorited(
            sourceKey: 'jm',
            comicId: 'comic-r01',
            epId: 'ep-1',
            pageIndex: 2,
          ),
          isTrue,
        );
        expect(
          imageFavs.isFavorited(
            sourceKey: 'jm',
            comicId: 'comic-r01',
            epId: 'ep-1',
            pageIndex: 1,
          ),
          isFalse,
        );
        expect(find.text('已收藏第 3 页到单图收藏'), findsOneWidget);

        // Second tap cancels the same original pageIndex (2).
        await tester.tap(find.byKey(const Key('reader-bookmark-page-button')));
        await tester.pumpAndSettle();

        expect(
          imageFavs.isFavorited(
            sourceKey: 'jm',
            comicId: 'comic-r01',
            epId: 'ep-1',
            pageIndex: 2,
          ),
          isFalse,
        );
        await tester.pump(const Duration(milliseconds: 20));
      },
    );
  }
}
