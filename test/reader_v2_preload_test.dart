import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:joycomic/database/joy_database.dart';
import 'package:joycomic/database/read_record_helper.dart';
import 'package:joycomic/network/res.dart';
import 'package:joycomic/views/reader/providers/reader_provider.dart';
import 'package:joycomic/views/reader/state/comic_state.dart';
import 'package:joycomic/views/reader_v2/reader_v2_controller.dart';
import 'package:sqlite3/sqlite3.dart';

const _stubPng = <int>[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<({ReaderProvider reader, ReaderV2Controller controller})> createHarness({
    int pageCount = 30,
    int preloadCount = 4,
    required Future<Uint8List> Function(int index) onLoad,
  }) async {
    final database = sqlite3.openInMemory();
    addTearDown(database.dispose);
    JoyDatabase.migrateCore(database);

    const chapter = ReaderChapter(id: 'ep-1', order: 1, name: 'Episode 1');
    final reader = ReaderProvider(
      state: const ComicState(
        id: 'comic-1',
        title: 'Comic',
        chapters: <ReaderChapter>[chapter],
        chapter: chapter,
        pageNo: 0,
        sourceKey: 'test',
      ),
      readRecordHelper: ReadRecordHelper(database),
      imageLoader: (_, __) async => Res<List<String>>(
        List<String>.generate(
          pageCount,
          (index) => 'https://example.test/$index.png',
        ),
      ),
    );
    addTearDown(reader.dispose);
    while (reader.loadingState == ReaderLoadState.loading ||
        reader.loadingState == ReaderLoadState.idle) {
      await Future<void>.delayed(Duration.zero);
    }
    final controller = ReaderV2Controller(
      reader: reader,
      preloadCount: preloadCount,
      bytesLoader: (page, _) => onLoad(page.index),
    );
    addTearDown(controller.dispose);
    return (reader: reader, controller: controller);
  }

  test(
    'proactively preloads current + next N pages when chapter opens and advances',
    () async {
      final loaded = <int>[];
      final state = await createHarness(
        preloadCount: 4,
        onLoad: (index) async {
          loaded.add(index);
          return Uint8List.fromList(_stubPng);
        },
      );

      await state.controller.scheduler.idle;
      expect(loaded.first, 0);
      expect(loaded, <int>[0, 1, 2, 3, 4]);
      expect(state.controller.scheduler.maxObservedActive, lessThanOrEqualTo(3));

      loaded.clear();
      state.controller.setCurrentPage(3);
      await state.controller.scheduler.idle;
      expect(loaded, <int>[5, 6, 7]);
    },
  );

  test(
    'jumping far ahead prunes stale queued preload jobs outside new window',
    () async {
      final started = <int>[];
      final gates = <int, Completer<Uint8List>>{};
      final state = await createHarness(
        pageCount: 30,
        preloadCount: 4,
        onLoad: (index) {
          started.add(index);
          if (index >= 20) {
            return Future<Uint8List>.value(Uint8List.fromList(_stubPng));
          }
          final gate = Completer<Uint8List>();
          gates[index] = gate;
          return gate.future;
        },
      );

      await Future<void>.delayed(Duration.zero);
      // maxConcurrent = 3 starts 0, 1, 2 while 3 and 4 sit queued.
      expect(started, <int>[0, 1, 2]);
      expect(state.controller.scheduler.queuedCount, 2);

      // Jump far ahead so queued 3 & 4 are pruned out of [20..24].
      state.controller.setCurrentPage(20);
      await Future<void>.delayed(Duration.zero);

      expect(
        state.controller.session.events.any((e) => e.stage == 'pruned'),
        isTrue,
      );

      // Complete initial in-flight 0, 1, 2 so 20..24 start and finish.
      for (final index in <int>[0, 1, 2]) {
        gates[index]?.complete(Uint8List.fromList(_stubPng));
      }
      await state.controller.scheduler.idle;

      expect(started.contains(3), isFalse);
      expect(started.contains(4), isFalse);
      expect(started, containsAll(<int>[20, 21, 22, 23, 24]));
    },
  );

  test('failed preload clears warmed key so subsequent visit retries', () async {
    var failPage2Once = true;
    final page2Attempts = <int>[];
    final state = await createHarness(
      pageCount: 10,
      preloadCount: 2,
      onLoad: (index) async {
        if (index == 2) {
          page2Attempts.add(page2Attempts.length + 1);
          if (failPage2Once) {
            failPage2Once = false;
            throw StateError('transient preload error');
          }
        }
        return Uint8List.fromList(_stubPng);
      },
    );

    await state.controller.scheduler.idle;
    expect(page2Attempts, <int>[1]);

    state.controller.setCurrentPage(1);
    await state.controller.scheduler.idle;
    expect(page2Attempts, <int>[1, 2]);
  });
}
