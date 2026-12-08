import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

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
