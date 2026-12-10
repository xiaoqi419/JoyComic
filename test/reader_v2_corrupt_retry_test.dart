import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:joycomic/foundation/disk_image_cache.dart';
import 'package:joycomic/views/reader_v2/core/reader_v2_scheduler.dart';
import 'package:joycomic/views/reader_v2/core/reader_v2_session.dart';
import 'package:joycomic/views/reader_v2/data/reader_v2_page.dart';
import 'package:joycomic/views/reader_v2/image/reader_v2_image_provider.dart';

// Valid 1x1 transparent PNG bytes.
final Uint8List _valid1x1Png = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

void main() {
  testWidgets('reopening a page refetches a corrupt disk cache automatically', (
    tester,
  ) async {
    final cacheDir = Directory.systemTemp.createTempSync('joycomic-reopen-');
    final cache = DiskImageCache.instance;
    cache.setDirectoryForTesting(cacheDir);
    addTearDown(() {
      cache.setDirectoryForTesting(null);
      cacheDir.deleteSync(recursive: true);
    });

    const page = ReaderV2Page(
      index: 0,
      url: 'https://cdn.example/reopen.png',
      cacheKey: 'reopen-corrupt-cache',
    );
    final session = ReaderV2Session(traceId: 'reopen-corrupt-cache');
    final scheduler = ReaderV2Scheduler(session: session);
    addTearDown(scheduler.dispose);
    var downloads = 0;
    final loader = ReaderV2PageLoader(
      candidateFetcher: (_, _, _) async {
        downloads++;
        return _valid1x1Png;
      },
    );
    final provider = ReaderV2ImageProvider(
      page: page,
      session: session,
      scheduler: scheduler,
      priority: ReaderV2Priority.visible,
      bytesLoader: loader.load,
    );

    await tester.runAsync(() async {
      // Keep the PNG signature but truncate the file before its pixels.
      await cache.write(page.cacheKey, _valid1x1Png.sublist(0, 8));
      final stream = provider.loadImage(
        provider,
        PaintingBinding.instance.instantiateImageCodecWithSize,
      );
      final image = await _waitForImageSuccess(stream);
      image.dispose();
    });

    expect(session.events.any((event) => event.stage == 'disk-cache-hit'), true);
    expect(downloads, 1);
  });

  testWidgets('corrupt image decode failure evicts memory cache so retry re-fetches valid image (B-04)', (
    tester,
  ) async {
    var fetchCount = 0;
    final loader = ReaderV2PageLoader(
      candidateFetcher: (_, __, ___) async {
        fetchCount++;
        if (fetchCount == 1) {
          // Valid JPEG magic header + truncated/corrupt body (fails codec decode).
          return Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, 0xE0, 0, 0, 99, 99]);
        }
        return _valid1x1Png;
      },
    );
    final session = ReaderV2Session(traceId: 'b04-corrupt-retry');
    final scheduler = ReaderV2Scheduler(session: session);
    addTearDown(scheduler.dispose);

    const page = ReaderV2Page(
      index: 0,
      url: 'https://img.example/page1.jpg',
      cacheKey: 'b04-page-0',
    );
    final provider = ReaderV2ImageProvider(
      page: page,
      session: session,
      scheduler: scheduler,
      priority: ReaderV2Priority.visible,
      bytesLoader: loader.load,
    );

    await tester.runAsync(() async {
      // Invoke real decode + eviction flow via ImageProvider.loadImage:
      final firstCompleter = provider.loadImage(
        provider,
        PaintingBinding.instance.instantiateImageCodecWithSize,
      );
      final firstError = await _waitForImageError(firstCompleter);
      expect(firstError, isNotNull);
      expect(fetchCount, 1);

      // Retry with a fresh provider instance (simulating user tapping 重试):
      final retryProvider = ReaderV2ImageProvider(
        page: page,
        session: session,
        scheduler: scheduler,
        priority: ReaderV2Priority.visible,
        bytesLoader: loader.load,
      );
      await ReaderV2PageLoader.evictCache(page.cacheKey);
      final secondCompleter = retryProvider.loadImage(
        retryProvider,
        PaintingBinding.instance.instantiateImageCodecWithSize,
      );
      final secondImage = await _waitForImageSuccess(secondCompleter);
      expect(fetchCount, 2);
      expect(secondImage.image.width, 1);
      expect(secondImage.image.height, 1);
      secondImage.dispose();
    });
  });

  test('DiskImageCache.delete removes cached entry cleanly (B-04)', () async {
    final dir = await Directory.systemTemp.createTemp('joycomic-disk-del-');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    final cache = DiskImageCache.forTesting(dir);
    await cache.write('corrupt-key', _valid1x1Png);
    expect(await cache.read('corrupt-key'), isNotNull);

    await cache.delete('corrupt-key');
    expect(await cache.read('corrupt-key'), isNull);
  });

  testWidgets('decode failure attributes fault to primary URL and falls back immediately (B-04 补充)', (
    tester,
  ) async {
    final requestedUrls = <String>[];
    final loader = ReaderV2PageLoader(
      candidateFetcher: (url, _, __) async {
        requestedUrls.add(url);
        if (url == 'https://bad.example/page1.jpg') {
          return Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, 0xE0, 0, 0, 99, 99]);
        }
        return _valid1x1Png;
      },
    );
    final session = ReaderV2Session(traceId: 'b04-fallback-attrib');
    final scheduler = ReaderV2Scheduler(session: session);
    addTearDown(scheduler.dispose);

    const page = ReaderV2Page(
      index: 0,
      url: 'https://bad.example/page1.jpg',
      fallbackUrls: <String>['https://good.example/page1.jpg'],
      cacheKey: 'b04-fallback-key',
    );
    final provider = ReaderV2ImageProvider(
      page: page,
      session: session,
      scheduler: scheduler,
      priority: ReaderV2Priority.visible,
      bytesLoader: loader.load,
    );

    await tester.runAsync(() async {
      final completer = provider.loadImage(
        provider,
        PaintingBinding.instance.instantiateImageCodecWithSize,
      );
      final imageInfo = await _waitForImageSuccess(completer);
      expect(imageInfo.image.width, 1);
      expect(imageInfo.image.height, 1);
      imageInfo.dispose();
    });

    expect(
      requestedUrls,
      <String>['https://bad.example/page1.jpg', 'https://good.example/page1.jpg'],
    );

    // Next attempt for the same page avoids repeating the failed primary candidate first.
    final secondProvider = ReaderV2ImageProvider(
      page: page,
      session: session,
      scheduler: scheduler,
      priority: ReaderV2Priority.visible,
      bytesLoader: loader.load,
    );
    await ReaderV2PageLoader.evictCache(page.cacheKey);
    await tester.runAsync(() async {
      final completer = secondProvider.loadImage(
        secondProvider,
        PaintingBinding.instance.instantiateImageCodecWithSize,
      );
      final imageInfo = await _waitForImageSuccess(completer);
      imageInfo.dispose();
    });

    expect(requestedUrls.last, 'https://good.example/page1.jpg');
  });

  testWidgets('first-frame codec failure triggers fallback URL immediately (B-04 余项 ①)', (
    tester,
  ) async {
    final requestedUrls = <String>[];
    final loader = ReaderV2PageLoader(
      candidateFetcher: (url, _, __) async {
        requestedUrls.add(url);
        return _valid1x1Png;
      },
    );
    final session = ReaderV2Session(traceId: 'b04-first-frame-fail');
    final scheduler = ReaderV2Scheduler(session: session);
    addTearDown(scheduler.dispose);

    const page = ReaderV2Page(
      index: 0,
      url: 'https://bad-frame.example/1.png',
      fallbackUrls: <String>['https://good-frame.example/1.png'],
      cacheKey: 'b04-first-frame-key',
    );
    final provider = ReaderV2ImageProvider(
      page: page,
      session: session,
      scheduler: scheduler,
      priority: ReaderV2Priority.visible,
      bytesLoader: loader.load,
    );

    var decodeCalls = 0;
    await tester.runAsync(() async {
      final completer = provider.loadImage(provider, (
        ui.ImmutableBuffer buffer, {
        ui.TargetImageSize Function(int, int)? getTargetSize,
      }) async {
        decodeCalls++;
        if (decodeCalls == 1) {
          return _ThrowingFirstFrameCodec();
        }
        return PaintingBinding.instance.instantiateImageCodecWithSize(
          buffer,
          getTargetSize: getTargetSize,
        );
      });
      final imageInfo = await _waitForImageSuccess(completer);
      expect(imageInfo.image.width, 1);
      expect(imageInfo.image.height, 1);
      imageInfo.dispose();
    });

    expect(
      requestedUrls,
      <String>['https://bad-frame.example/1.png', 'https://good-frame.example/1.png'],
    );
  });

  testWidgets('manual retry re-attempts recovered primary URL even when fallback stays unreachable (B-04 余项 ②)', (
    tester,
  ) async {
    var primaryRecovered = false;
    final requestedUrls = <String>[];
    final loader = ReaderV2PageLoader(
      candidateFetcher: (url, _, __) async {
        requestedUrls.add(url);
        if (url == 'https://primary.example/1.png') {
          return primaryRecovered
              ? _valid1x1Png
              : Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, 0xE0, 0, 0, 99, 99]);
        }
        throw const SocketException('fallback offline');
      },
    );
    final session = ReaderV2Session(traceId: 'b04-manual-recover');
    final scheduler = ReaderV2Scheduler(session: session);
    addTearDown(scheduler.dispose);

    const page = ReaderV2Page(
      index: 0,
      url: 'https://primary.example/1.png',
      fallbackUrls: <String>['https://fallback-offline.example/1.png'],
      cacheKey: 'b04-recover-key',
    );

    final firstProvider = ReaderV2ImageProvider(
      page: page,
      session: session,
      scheduler: scheduler,
      priority: ReaderV2Priority.visible,
      bytesLoader: loader.load,
    );
    await tester.runAsync(() async {
      final err = await _waitForImageError(
        firstProvider.loadImage(
          firstProvider,
          PaintingBinding.instance.instantiateImageCodecWithSize,
        ),
      );
      expect(err, isNotNull);
    });

    // Primary recovers while fallback remains down; user taps manual retry (which calls evictCache).
    primaryRecovered = true;
    await ReaderV2PageLoader.evictCache(page.cacheKey);
    final retryProvider = ReaderV2ImageProvider(
      page: page,
      session: session,
      scheduler: scheduler,
      priority: ReaderV2Priority.visible,
      bytesLoader: loader.load,
    );
    await tester.runAsync(() async {
      final imageInfo = await _waitForImageSuccess(
        retryProvider.loadImage(
          retryProvider,
          PaintingBinding.instance.instantiateImageCodecWithSize,
        ),
      );
      expect(imageInfo.image.width, 1);
      imageInfo.dispose();
    });
    expect(requestedUrls.last, 'https://primary.example/1.png');
  });

  test('evicted preloaded page drops pending decode metadata and does not write detached bytes to disk (R-10)', () async {
    final loader = ReaderV2PageLoader(
      maxCacheBytes: _valid1x1Png.length,
      candidateFetcher: (_, __, ___) async => _valid1x1Png,
    );
    final session = ReaderV2Session(traceId: 'r10-budget');

    const page0 = ReaderV2Page(
      index: 0,
      url: 'https://cdn.example/0.png',
      cacheKey: 'r10-page-0',
    );
    const page1 = ReaderV2Page(
      index: 1,
      url: 'https://cdn.example/1.png',
      cacheKey: 'r10-page-1',
    );

    await loader.load(page0, session);
    expect(loader.bytesCacheEntryCount, 1);
    expect(loader.pendingDecodeCount, 1);

    await loader.load(page1, session);
    // Page 0 was evicted from _bytesCache; its pending-decode entry must be removed too.
    expect(loader.bytesCacheEntryCount, 1);
    expect(loader.pendingDecodeCount, 1);
    await DiskImageCache.instance.delete('r10-page-0');

    loader.confirmDecodeSuccess('r10-page-0');
    expect(await DiskImageCache.instance.read('r10-page-0'), isNull);
  });

  testWidgets('concurrent preload eviction during active decode still falls back on decode failure (B-04 / R-10 并发回归)', (
    tester,
  ) async {
    final requestedUrls = <String>[];
    final loader = ReaderV2PageLoader(
      maxCacheBytes: _valid1x1Png.length,
      candidateFetcher: (url, _, __) async {
        requestedUrls.add(url);
        if (url == 'https://bad-concurrent.example/0.jpg') {
          return Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, 0xE0, 0, 0, 99, 99]);
        }
        return _valid1x1Png;
      },
    );
    final session = ReaderV2Session(traceId: 'b04-r10-concurrent');
    final scheduler = ReaderV2Scheduler(session: session);
    addTearDown(scheduler.dispose);

    const page0 = ReaderV2Page(
      index: 0,
      url: 'https://bad-concurrent.example/0.jpg',
      fallbackUrls: <String>['https://good-concurrent.example/0.png'],
      cacheKey: 'b04-r10-page-0',
    );
    const page1 = ReaderV2Page(
      index: 1,
      url: 'https://preload.example/1.png',
      cacheKey: 'b04-r10-page-1',
    );
    final provider0 = ReaderV2ImageProvider(
      page: page0,
      session: session,
      scheduler: scheduler,
      priority: ReaderV2Priority.visible,
      bytesLoader: loader.load,
    );

    var evictedDuringDecode = false;
    await tester.runAsync(() async {
      final completer = provider0.loadImage(provider0, (
        ui.ImmutableBuffer buffer, {
        ui.TargetImageSize Function(int, int)? getTargetSize,
      }) async {
        if (!evictedDuringDecode) {
          evictedDuringDecode = true;
          // Evict page0 from _bytesCache while page0 decode is active!
          await loader.load(page1, session);
        }
        return PaintingBinding.instance.instantiateImageCodecWithSize(
          buffer,
          getTargetSize: getTargetSize,
        );
      });
      final imageInfo = await _waitForImageSuccess(completer);
      expect(imageInfo.image.width, 1);
      imageInfo.dispose();
    });

    expect(
      requestedUrls,
      containsAllInOrder(<String>[
        'https://bad-concurrent.example/0.jpg',
        'https://preload.example/1.png',
        'https://good-concurrent.example/0.png',
      ]),
    );
  });

  testWidgets('cancelling load does not delete valid existing DiskImageCache entry (B-04 / R-10 取消任务)', (
    tester,
  ) async {
    final cacheDir = Directory.systemTemp.createTempSync('joycomic-cancel-cache-');
    DiskImageCache.instance.setDirectoryForTesting(cacheDir);
    addTearDown(() {
      DiskImageCache.instance.setDirectoryForTesting(null);
      if (cacheDir.existsSync()) cacheDir.deleteSync(recursive: true);
    });

    const page = ReaderV2Page(
      index: 0,
      url: 'https://cdn.example/cancel-page.png',
      cacheKey: 'b04-cancel-keeps-disk-cache',
    );
    final session = ReaderV2Session(traceId: 'b04-cancel');
    final scheduler = ReaderV2Scheduler(session: session);
    addTearDown(scheduler.dispose);

    final gate = Completer<void>();
    final loader = ReaderV2PageLoader(
      candidateFetcher: (_, __, activeSession) async {
        await gate.future;
        activeSession.throwIfCancelled();
        return _valid1x1Png;
      },
    );
    final provider = ReaderV2ImageProvider(
      page: page,
      session: session,
      scheduler: scheduler,
      priority: ReaderV2Priority.visible,
      bytesLoader: loader.load,
    );

    await tester.runAsync(() async {
      await DiskImageCache.instance.write(page.cacheKey, _valid1x1Png);
      expect(await DiskImageCache.instance.read(page.cacheKey), isNotNull);

      final completer = provider.loadImage(
        provider,
        PaintingBinding.instance.instantiateImageCodecWithSize,
      );
      final errFuture = _waitForImageError(completer);
      // Wait for candidateFetcher to start so we cancel while the remote fetch is in flight,
      // bypassing disk-cache hit in this test only after the load has bypassed or during fetch.
      session.cancel('chapter switched');
      gate.complete();
      final error = await errFuture;
      expect(error, isA<ReaderV2Cancelled>());
      expect(
        await DiskImageCache.instance.read(page.cacheKey),
        equals(_valid1x1Png),
      );
    });
  });
}

final class _ThrowingFirstFrameCodec implements ui.Codec {
  @override
  int get frameCount => 1;

  @override
  int get repetitionCount => 0;

  @override
  Future<ui.FrameInfo> getNextFrame() {
    return Future<ui.FrameInfo>.error(StateError('corrupt frame 0'));
  }

  @override
  void dispose() {}
}

Future<Object?> _waitForImageError(ImageStreamCompleter streamCompleter) {
  final completer = Completer<Object?>();
  late ImageStreamListener listener;
  listener = ImageStreamListener(
    (_, __) {
      streamCompleter.removeListener(listener);
      if (!completer.isCompleted) {
        completer.complete(null);
      }
    },
    onError: (error, _) {
      streamCompleter.removeListener(listener);
      if (!completer.isCompleted) {
        completer.complete(error);
      }
    },
  );
  streamCompleter.addListener(listener);
  return completer.future.timeout(const Duration(seconds: 10));
}

Future<ImageInfo> _waitForImageSuccess(ImageStreamCompleter streamCompleter) {
  final completer = Completer<ImageInfo>();
  late ImageStreamListener listener;
  listener = ImageStreamListener(
    (image, _) {
      streamCompleter.removeListener(listener);
      if (!completer.isCompleted) {
        completer.complete(image);
      }
    },
    onError: (error, stackTrace) {
      streamCompleter.removeListener(listener);
      if (!completer.isCompleted) {
        completer.completeError(error, stackTrace);
      }
    },
  );
  streamCompleter.addListener(listener);
  return completer.future.timeout(const Duration(seconds: 10));
}
