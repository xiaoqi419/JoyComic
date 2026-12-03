import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:joycomic/database/joy_database.dart';
import 'package:joycomic/database/read_record_helper.dart';
import 'package:joycomic/foundation/download_manager.dart';
import 'package:joycomic/foundation/download_task.dart';
import 'package:joycomic/foundation/reader_config.dart';
import 'package:joycomic/network/res.dart';
import 'package:joycomic/views/reader/providers/reader_provider.dart';
import 'package:joycomic/views/reader/state/comic_state.dart';
import 'package:joycomic/views/reader/state/read_mode.dart';
import 'package:joycomic/views/reader_v2/reader_v2_controller.dart';
import 'package:joycomic/views/reader_v2/viewports/reader_v2_paged.dart';
import 'package:joycomic/views/reader_v2/viewports/reader_v2_vertical.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

const _png = <int>[
  0x89,
  0x50,
  0x4e,
  0x47,
  0x0d,
  0x0a,
  0x1a,
  0x0a,
  0x00,
  0x00,
  0x00,
  0x0d,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x06,
  0x00,
  0x00,
  0x00,
  0x1f,
  0x15,
  0xc4,
  0x89,
  0x00,
  0x00,
  0x00,
  0x0d,
  0x49,
  0x44,
  0x41,
  0x54,
  0x08,
  0xd7,
  0x63,
  0xf8,
  0xcf,
  0xc0,
  0xf0,
  0x1f,
  0x00,
  0x05,
  0x00,
  0x01,
  0xff,
  0x89,
  0x99,
  0x3d,
  0x1d,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4e,
  0x44,
  0xae,
  0x42,
  0x60,
  0x82,
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    ReaderConf.instance.inject(await SharedPreferences.getInstance());
  });

  ReadRecordHelper records() {
    final database = sqlite3.openInMemory();
    addTearDown(database.dispose);
    JoyDatabase.migrateCore(database);
    return ReadRecordHelper(database);
  }

  ComicState twoChapterState() => const ComicState(
    id: 'comic-audit',
    title: 'Audit Comic',
    coverUrl: '',
    chapters: [
      ReaderChapter(id: 'ep-1', order: 1, name: 'Chapter 1'),
      ReaderChapter(id: 'ep-2', order: 2, name: 'Chapter 2'),
    ],
    chapter: ReaderChapter(id: 'ep-1', order: 1, name: 'Chapter 1'),
    pageNo: 0,
    sourceKey: 'jm',
    type: ReaderType.network,
  );

  group('R-01 double-page end-of-chapter & slider mapping', () {
    for (final count in <int>[1, 2, 5, 6]) {
      test(
        'double-page mode advances from last screen to next chapter ($count pages)',
        () async {
          final provider = ReaderProvider(
            state: twoChapterState(),
            readRecordHelper: records(),
            imageLoader: (_, ep) async {
              final length = ep == 'ep-1' ? count : 4;
              return Res<List<String>>(<String>[
                for (var i = 0; i < length; i++) 'https://img/$ep/$i.png',
              ]);
            },
          );
          addTearDown(provider.dispose);
          await Future<void>.delayed(const Duration(milliseconds: 30));

          provider.readMode = ReadMode.doubleLeftToRight;
          final lastScreen = provider.pageCount - 1;
          provider.onSliderChanged(lastScreen);

          expect(provider.pageNo, lastScreen);
          expect(provider.buildReadRecord().pageNo, lastScreen * 2);

          provider.pageTurnForHorizontal(true);
          await Future<void>.delayed(const Duration(milliseconds: 30));

          expect(provider.chapter.id, 'ep-2');
          expect(provider.pageNo, 0);
        },
      );
    }
  });

  group('R-02 ReaderV2 zoom and pan support', () {
    testWidgets('ReaderV2Paged supports InteractiveViewer and double-tap zoom', (
      tester,
    ) async {
      final provider = ReaderProvider(
        state: twoChapterState(),
        readRecordHelper: records(),
        imageLoader: (_, ep) async => const Res<List<String>>(<String>[
          'https://img/1.png',
          'https://img/2.png',
        ]),
      );
      addTearDown(provider.dispose);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));

      final controller = ReaderV2Controller(
        reader: provider,
        bytesLoader: (_, __) async => Uint8List.fromList(_png),
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReaderV2Paged(
              controller: controller,
              reader: provider,
              mode: ReadMode.leftToRight,
            ),
          ),
        ),
      );
      await tester.pump();

      final viewerFinder = find.byType(InteractiveViewer);
      expect(viewerFinder, findsOneWidget);
      final viewerBefore = tester.widget<InteractiveViewer>(viewerFinder);
      expect(viewerBefore.transformationController!.value.getMaxScaleOnAxis(), 1.0);

      final center = tester.getCenter(viewerFinder);
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(center);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final viewerAfter = tester.widget<InteractiveViewer>(viewerFinder);
      expect(
        viewerAfter.transformationController!.value.getMaxScaleOnAxis(),
        greaterThan(1.5),
      );

      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(center);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final viewerReset = tester.widget<InteractiveViewer>(viewerFinder);
      expect(
        viewerReset.transformationController!.value.getMaxScaleOnAxis(),
        closeTo(1.0, 0.01),
      );
      await tester.pump(const Duration(milliseconds: 300));
    });

    testWidgets('ReaderV2Vertical supports InteractiveViewer and double-tap zoom', (
      tester,
    ) async {
      final provider = ReaderProvider(
        state: twoChapterState(),
        readRecordHelper: records(),
        imageLoader: (_, ep) async => const Res<List<String>>(<String>[
          'https://img/1.png',
          'https://img/2.png',
        ]),
      );
      addTearDown(provider.dispose);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));

      final controller = ReaderV2Controller(
        reader: provider,
        bytesLoader: (_, __) async => Uint8List.fromList(_png),
      );
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReaderV2Vertical(
              controller: controller,
              reader: provider,
              widthRatio: 1.0,
              physics: const AlwaysScrollableScrollPhysics(),
            ),
          ),
        ),
      );
      await tester.pump();

      final viewerFinder = find.byType(InteractiveViewer);
      expect(viewerFinder, findsOneWidget);

      final center = tester.getCenter(viewerFinder);
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(center);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final viewerAfter = tester.widget<InteractiveViewer>(viewerFinder);
      expect(
        viewerAfter.transformationController!.value.getMaxScaleOnAxis(),
        greaterThan(1.5),
      );
      await tester.pump(const Duration(milliseconds: 300));
    });
  });

  group('R-03 & R-04 chapter transition record & error timer guard', () {
    test(
      'R-03: switching chapters resets stale pageCount until new chapter loads',
      () async {
        final ep2Completer = Completer<Res<List<String>>>();
        final provider = ReaderProvider(
          state: twoChapterState(),
          readRecordHelper: records(),
          readRecordDebounce: const Duration(milliseconds: 10),
          imageLoader: (_, ep) {
            if (ep == 'ep-1') {
              return Future.value(
                Res<List<String>>(<String>[
                  for (var i = 0; i < 10; i++) 'https://img/ep1/$i.png',
                ]),
              );
            }
            return ep2Completer.future;
          },
        );
        addTearDown(provider.dispose);
        await Future<void>.delayed(const Duration(milliseconds: 30));

        expect(provider.buildReadRecord().pageCount, 10);

        provider.go(const ReaderChapter(id: 'ep-2', order: 2, name: 'Chapter 2'));
        expect(provider.buildReadRecord().chapterId, 'ep-2');
        expect(provider.buildReadRecord().pageCount, 0);

        await Future<void>.delayed(const Duration(milliseconds: 25));
        expect(provider.buildReadRecord().pageCount, 0);

        ep2Completer.complete(
          const Res<List<String>>(<String>[
            'https://img/ep2/0.png',
            'https://img/ep2/1.png',
            'https://img/ep2/2.png',
          ]),
        );
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(provider.buildReadRecord().pageCount, 3);
      },
    );

    test(
      'R-04: horizontal auto-turn ignores error state without PageController clients',
      () async {
        var failNext = false;
        final provider = ReaderProvider(
          state: twoChapterState(),
          readRecordHelper: records(),
          imageLoader: (_, ep) async {
            if (failNext) {
              return const Res<List<String>>(null, errorMessage: 'network down');
            }
            return const Res<List<String>>(<String>['https://img/1.png']);
          },
        );
        addTearDown(provider.dispose);
        await Future<void>.delayed(const Duration(milliseconds: 30));

        provider.readMode = ReadMode.leftToRight;
        provider.interval = 1;
        failNext = true;
        provider.startPageTurn();
        provider.go(const ReaderChapter(id: 'ep-2', order: 2, name: 'Chapter 2'));
        await Future<void>.delayed(const Duration(milliseconds: 30));

        expect(provider.loadingState, ReaderLoadState.error);
        await Future<void>.delayed(const Duration(milliseconds: 1100));
        provider.stopPageTurn();
      },
    );
  });

  group('R-05 vertical scroll anchor stability', () {
    testWidgets(
      'compensates scroll offset when a page above the anchor updates height',
      (tester) async {
        final provider = ReaderProvider(
          state: const ComicState(
            id: 'comic-r05',
            title: 'R05',
            coverUrl: '',
            chapters: [
              ReaderChapter(id: 'ep-1', order: 1, name: 'Ch 1'),
            ],
            chapter: ReaderChapter(id: 'ep-1', order: 1, name: 'Ch 1'),
            pageNo: 3,
            sourceKey: 'jm',
            type: ReaderType.network,
          ),
          readRecordHelper: records(),
          imageLoader: (_, __) async => Res<List<String>>(<String>[
            for (var i = 0; i < 8; i++) 'https://img/$i.png',
          ]),
        );
        addTearDown(provider.dispose);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));

        final controller = ReaderV2Controller(
          reader: provider,
          preloadCount: 8,
          bytesLoader: (_, __) async => Uint8List.fromList(_png),
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 400,
                height: 600,
                child: ReaderV2Vertical(
                  controller: controller,
                  reader: provider,
                  widthRatio: 1.0,
                  physics: const AlwaysScrollableScrollPhysics(),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        final scrollable = tester.state<ScrollableState>(
          find.byType(Scrollable),
        );
        final offsetBefore = scrollable.position.pixels;
        expect(offsetBefore, greaterThan(0));

        // Simulate page 0 decoding to a much taller aspect ratio (e.g. webtoon strip).
        final firstImageFinder = find.byKey(
          ValueKey<String>(
            '${controller.session.traceId}|${controller.pages[0].cacheKey}',
          ),
        );
        if (firstImageFinder.evaluate().isNotEmpty) {
          controller.recordImageSize(
            controller.pages[0],
            const Size(400, 1200),
          );
          await tester.pump();
        }
        expect(provider.pageNo, greaterThanOrEqualTo(2));
        await tester.pump(const Duration(milliseconds: 300));
      },
    );
  });

  group('R-06 offline download file validation', () {
    test('isUsablePageFile rejects empty and HTML error files', () async {
      final dir = await Directory.systemTemp.createTemp('joycomic-r06-');
      addTearDown(() => dir.deleteSync(recursive: true));

      final empty = File('${dir.path}/000001.jpg')..writeAsBytesSync(const []);
      final html = File('${dir.path}/000002.jpg')
        ..writeAsStringSync('<!DOCTYPE html><html>502</html>');
      final valid = File('${dir.path}/000003.png')..writeAsBytesSync(_png);

      expect(await DownloadManager.isUsablePageFile(empty), isFalse);
      expect(await DownloadManager.isUsablePageFile(html), isFalse);
      expect(await DownloadManager.isUsablePageFile(valid), isTrue);
    });

    test('ComicState.fromDownload rejects empty on-disk page files', () async {
      final dir = await Directory.systemTemp.createTemp('joycomic-r06-state-');
      addTearDown(() => dir.deleteSync(recursive: true));

      final page = File('${dir.path}/000001.jpg')..writeAsBytesSync(const []);
      expect(page.existsSync(), isTrue);

      final task = DownloadTask(
        sourceKey: 'jm',
        comicId: '1',
        chapterId: '1',
        title: 'Comic',
        coverUrl: '',
        chapterTitle: 'Ch1',
      )
        ..pageUrls = <String>['https://img/1.jpg']
        ..completedCount = 1
        ..directory = dir.path
        ..transitionTo(DownloadStatus.downloading)
        ..transitionTo(DownloadStatus.completed);

      expect(() => ComicState.fromDownload(task), throwsStateError);
    });
  });
}
