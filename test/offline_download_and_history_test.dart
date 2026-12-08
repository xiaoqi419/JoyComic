import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:joycomic/database/read_record_helper.dart';
import 'package:joycomic/foundation/download_task.dart';
import 'package:joycomic/foundation/pdf_exporter.dart';
import 'package:joycomic/views/reader/state/comic_state.dart';
import 'package:path/path.dart' as p;

void main() {
  test('inspectOfflineDownloadFiles & ComicState.fromDownload detect missing offline page files (B-07)', () async {
    final dir = await Directory.systemTemp.createTemp('joycomic-b07-');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    final file0 = File(p.join(dir.path, DownloadTask.pageFileName(0, 'https://img/0.jpg')));
    final file1 = File(p.join(dir.path, DownloadTask.pageFileName(1, 'https://img/1.jpg')));
    await file0.writeAsBytes(<int>[1, 2, 3, 4]);
    await file1.writeAsBytes(<int>[5, 6, 7, 8]);

    final task = DownloadTask(
      id: 1,
      comicId: 'c1',
      sourceKey: 'jm',
      chapterId: 'ep1',
      title: 'Comic 1',
      chapterTitle: '第1话',
      pageUrls: const <String>['https://img/0.jpg', 'https://img/1.jpg'],
      completedCount: 2,
      directory: dir.path,
      status: DownloadStatus.completed,
    );

    final intact = inspectOfflineDownloadFiles(task);
    expect(intact.isComplete, isTrue);
    expect(intact.missingCount, 0);
    expect(intact.emptyCount, 0);

    // Delete page 1 to simulate missing local file while DB still says completed.
    await file1.delete();
    final broken = inspectOfflineDownloadFiles(task);
    expect(broken.isComplete, isFalse);
    expect(broken.missingCount, 1);
    expect(broken.emptyCount, 0);

    expect(() => ComicState.fromDownload(task), throwsStateError);
  });

  test('resolveReadRecordState opens completed download offline at history page and falls back otherwise (B-08)', () async {
    final dir = await Directory.systemTemp.createTemp('joycomic-b08-');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    final urls = <String>[
      'https://img/0.jpg',
      'https://img/1.jpg',
      'https://img/2.jpg',
      'https://img/3.jpg',
    ];
    for (var i = 0; i < urls.length; i++) {
      final f = File(p.join(dir.path, DownloadTask.pageFileName(i, urls[i])));
      await f.writeAsBytes(<int>[10, 20, 30, i + 1]);
    }

    final completedTask = DownloadTask(
      id: 2,
      comicId: 'c2',
      sourceKey: 'picacg',
      chapterId: 'ep-9',
      title: 'Offline Ready Comic',
      chapterTitle: '第9话',
      pageUrls: urls,
      completedCount: 4,
      directory: dir.path,
      status: DownloadStatus.completed,
    );

    const record = ReadRecord(
      source: 'picacg',
      comic: 'c2',
      title: 'Offline Ready Comic',
      chapterId: 'ep-9',
      chapterTitle: '第9话',
      pageNo: 2,
      updatedAt: 999,
    );

    final offlineState = resolveReadRecordState(
      record,
      findDownload: (source, comic, ep) =>
          source == 'picacg' && comic == 'c2' && ep == 'ep-9'
              ? completedTask
              : null,
    );
    expect(offlineState.type, ReaderType.local);
    expect(offlineState.pageNo, 2);
    expect(offlineState.localPagePaths, hasLength(4));

    final networkFallback = resolveReadRecordState(
      record,
      findDownload: (_, __, ___) => null,
    );
    expect(networkFallback.type, ReaderType.network);
    expect(networkFallback.pageNo, 2);
  });

  test('non-empty HTML error pages fail offline integrity, reader state, history resume, and PDF export (B-07, B-08)', () async {
    final dir = await Directory.systemTemp.createTemp('joycomic-html-err-');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    final validPng = img.encodePng(img.Image(width: 2, height: 2));
    final file0 = File(p.join(dir.path, DownloadTask.pageFileName(0, 'https://img/0.png')));
    final file1 = File(p.join(dir.path, DownloadTask.pageFileName(1, 'https://img/1.jpg')));
    await file0.writeAsBytes(validPng);
    await file1.writeAsString('  <!DOCTYPE html><html><body>502 Bad Gateway</body></html>');

    final task = DownloadTask(
      id: 3,
      comicId: 'c3',
      sourceKey: 'jm',
      chapterId: 'ep-html',
      title: 'Corrupt HTML Chapter',
      chapterTitle: '第3话',
      pageUrls: const <String>['https://img/0.png', 'https://img/1.jpg'],
      completedCount: 2,
      directory: dir.path,
      status: DownloadStatus.completed,
    );

    final integrity = inspectOfflineDownloadFiles(task);
    expect(integrity.isComplete, isFalse);
    expect(integrity.missingCount, 0);
    expect(integrity.emptyCount, 1);

    expect(() => ComicState.fromDownload(task), throwsStateError);

    const record = ReadRecord(
      source: 'jm',
      comic: 'c3',
      title: 'Corrupt HTML Chapter',
      chapterId: 'ep-html',
      chapterTitle: '第3话',
      pageNo: 1,
      updatedAt: 1000,
    );
    final resumed = resolveReadRecordState(
      record,
      findDownload: (_, __, ___) => task,
    );
    expect(resumed.type, ReaderType.network);

    await expectLater(
      exportDownloadTaskToPdf(task, outputDirectory: dir),
      throwsStateError,
    );
  });

  test('PDF export rejects truncated JPEG instead of producing partial PDF (R-07)', () async {
    final dir = await Directory.systemTemp.createTemp('joycomic-r07-');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    final file0 = File(p.join(dir.path, '000001.jpg'));
    final file1 = File(p.join(dir.path, '000002.png'));
    await file0.writeAsBytes(<int>[0xFF, 0xD8, 0xFF, 0xE0, 0, 0, 99, 99]);
    await file1.writeAsBytes(img.encodePng(img.Image(width: 10, height: 10)));

    await expectLater(
      exportImagesToPdf(
        imageFiles: <File>[file0, file1],
        outputFile: File(p.join(dir.path, 'out.pdf')),
      ),
      throwsStateError,
    );

    final task = DownloadTask(
      id: 4,
      comicId: 'c4',
      sourceKey: 'jm',
      chapterId: 'ep-r07',
      title: 'Truncated Chapter',
      chapterTitle: '第4话',
      pageUrls: const <String>['https://img/0.jpg', 'https://img/1.png'],
      completedCount: 2,
      directory: dir.path,
      status: DownloadStatus.completed,
    );
    await expectLater(
      exportDownloadTaskToPdf(task, outputDirectory: dir),
      throwsStateError,
    );
  });

  test('UTF-8 BOM HTML error pages and truncated JPEGs fail offline integrity checks (B-07, B-08 补充)', () async {
    final dir = await Directory.systemTemp.createTemp('joycomic-bom-trunc-');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    final bomHtml = File(p.join(dir.path, '000001.jpg'));
    final truncatedJpg = File(p.join(dir.path, '000002.jpg'));
    await bomHtml.writeAsBytes(<int>[
      0xEF, 0xBB, 0xBF,
      ...'<!DOCTYPE html><html>error</html>'.codeUnits,
    ]);
    await truncatedJpg.writeAsBytes(<int>[0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46]);

    final task = DownloadTask(
      id: 5,
      comicId: 'c5',
      sourceKey: 'picacg',
      chapterId: 'ep-5',
      title: 'BOM And Truncated',
      chapterTitle: '第5话',
      pageUrls: const <String>['https://img/0.jpg', 'https://img/1.jpg'],
      completedCount: 2,
      directory: dir.path,
      status: DownloadStatus.completed,
    );

    final integrity = inspectOfflineDownloadFiles(task);
    expect(integrity.isComplete, isFalse);
    expect(integrity.emptyCount, 2);
    expect(() => ComicState.fromDownload(task), throwsStateError);

    const record = ReadRecord(
      source: 'picacg',
      comic: 'c5',
      title: 'BOM And Truncated',
      chapterId: 'ep-5',
      chapterTitle: '第5话',
      pageNo: 0,
      updatedAt: 2000,
    );
    final resumed = resolveReadRecordState(
      record,
      findDownload: (_, __, ___) => task,
    );
    expect(resumed.type, ReaderType.network);
  });

  test('JSON error payloads saved as image files fail offline integrity, reader state, and history resume (R-08 / B-07, B-08 余项)', () async {
    final dir = await Directory.systemTemp.createTemp('joycomic-json-err-');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    final jsonErrFile = File(p.join(dir.path, '000001.jpg'));
    await jsonErrFile.writeAsString('{"error":"image unavailable"}');

    final task = DownloadTask(
      id: 6,
      comicId: 'c6',
      sourceKey: 'jm',
      chapterId: 'ep-6',
      title: 'JSON Error Page',
      chapterTitle: '第6话',
      pageUrls: const <String>['https://img/0.jpg'],
      completedCount: 1,
      directory: dir.path,
      status: DownloadStatus.completed,
    );

    final integrity = inspectOfflineDownloadFiles(task);
    expect(integrity.isComplete, isFalse);
    expect(integrity.emptyCount, 1);
    expect(() => ComicState.fromDownload(task), throwsStateError);

    const record = ReadRecord(
      source: 'jm',
      comic: 'c6',
      title: 'JSON Error Page',
      chapterId: 'ep-6',
      chapterTitle: '第6话',
      pageNo: 0,
      updatedAt: 3000,
    );
    final resumed = resolveReadRecordState(
      record,
      findDownload: (_, __, ___) => task,
    );
    expect(resumed.type, ReaderType.network);
  });

  test('plain-text Bad Gateway and header-only truncated GIF fail offline integrity and history resume (R-08 / B-07 / B-08 余项)', () async {
    final dir = await Directory.systemTemp.createTemp('joycomic-text-gif-err-');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    final textErrFile = File(p.join(dir.path, '000001.jpg'));
    final truncGifFile = File(p.join(dir.path, '000002.gif'));
    await textErrFile.writeAsString('Bad Gateway');
    // GIF89a header without trailing 0x3B terminator.
    await truncGifFile.writeAsBytes(<int>[
      0x47, 0x49, 0x46, 0x38, 0x39, 0x61, 0x01, 0x00, 0x01, 0x00, 0x80, 0x00, 0x00, 0x00,
    ]);

    final task = DownloadTask(
      id: 7,
      comicId: 'c7',
      sourceKey: 'jm',
      chapterId: 'ep-7',
      title: 'Text And Truncated GIF',
      chapterTitle: '第7话',
      pageUrls: const <String>['https://img/0.jpg', 'https://img/1.gif'],
      completedCount: 2,
      directory: dir.path,
      status: DownloadStatus.completed,
    );

    final integrity = inspectOfflineDownloadFiles(task);
    expect(integrity.isComplete, isFalse);
    expect(integrity.emptyCount, 2);
    expect(() => ComicState.fromDownload(task), throwsStateError);

    const record = ReadRecord(
      source: 'jm',
      comic: 'c7',
      title: 'Text And Truncated GIF',
      chapterId: 'ep-7',
      chapterTitle: '第7话',
      pageNo: 0,
      updatedAt: 4000,
    );
    final resumed = resolveReadRecordState(
      record,
      findDownload: (_, __, ___) => task,
    );
    expect(resumed.type, ReaderType.network);
  });

  test('UTF-8 JSON/text error with Chinese character split at byte 64 fails offline integrity checks (R-08 多字节响应)', () async {
    final dir = await Directory.systemTemp.createTemp('joycomic-utf8-split64-');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    // Build a UTF-8 JSON error whose byte #64 falls inside a 3-byte Chinese character.
    // '{"error":"' (10 bytes) + 17 * '啊' (51 bytes) = 61 bytes; 18th '啊' spans bytes 61..63, 19th '啊' spans 64..66.
    // Use prefix of length 62 before '啊' so bytes 62, 63 are partial (first 2 bytes of '啊') inside 64-byte slice!
    const payload = '{"error":"1234567890123456789012345678901234567890123456789012啊"}';
    final bytes = utf8.encode(payload);
    // Offset check: 10 + 52 = 62 ASCII bytes, so index 62..64 is the 3-byte char '啊' (split across byte 64).
    expect(bytes.length, greaterThan(64));

    final splitJsonFile = File(p.join(dir.path, '000001.jpg'));
    await splitJsonFile.writeAsBytes(bytes);

    final task = DownloadTask(
      id: 8,
      comicId: 'c8',
      sourceKey: 'jm',
      chapterId: 'ep-8',
      title: 'Split UTF8 Error',
      chapterTitle: '第8话',
      pageUrls: const <String>['https://img/0.jpg'],
      completedCount: 1,
      directory: dir.path,
      status: DownloadStatus.completed,
    );

    final integrity = inspectOfflineDownloadFiles(task);
    expect(integrity.isComplete, isFalse);
    expect(integrity.emptyCount, 1);
    expect(() => ComicState.fromDownload(task), throwsStateError);

    const record = ReadRecord(
      source: 'jm',
      comic: 'c8',
      title: 'Split UTF8 Error',
      chapterId: 'ep-8',
      chapterTitle: '第8话',
      pageNo: 0,
      updatedAt: 5000,
    );
    final resumed = resolveReadRecordState(
      record,
      findDownload: (_, __, ___) => task,
    );
    expect(resumed.type, ReaderType.network);

    // Also test a pure Chinese message without '{' prefix split at byte 64!
    final pureChinese = '${'一' * 21}二${'错' * 10}'; // 63 bytes before '错' -> byte 63 is lead byte of '错', 64 splits it!
    final splitChineseFile = File(p.join(dir.path, '000002.jpg'));
    await splitChineseFile.writeAsBytes(utf8.encode(pureChinese));
    expect(await isUsableOfflinePageFile(splitChineseFile), isFalse);
    expect(isUsableOfflinePageFileSync(splitChineseFile), isFalse);
  });
}
