import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:joycomic/foundation/app_data.dart';
import 'package:joycomic/foundation/download_task.dart';
import 'package:joycomic/foundation/pdf_exporter.dart';
import 'package:joycomic/theme/app_theme.dart';
import 'package:joycomic/views/common/privacy_gate.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (call) async => '.');
  });

  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await AppData.instance.init();
    await AppData.instance.setAppLockPin(null);
    await AppData.instance.setPrivacyBlurOnBackground(false);
  });

  tearDown(() async {
    await AppData.instance.setAppLockPin(null);
    await AppData.instance.setPrivacyBlurOnBackground(false);
  });

  test('AppData stores SHA-256 PIN lock and background blur setting cleanly', () async {
    expect(AppData.instance.hasAppLockPin, isFalse);
    expect(AppData.instance.privacyBlurOnBackground, isFalse);

    await AppData.instance.setAppLockPin('1357');
    expect(AppData.instance.hasAppLockPin, isTrue);
    expect(AppData.instance.verifyAppLockPin('1357'), isTrue);
    expect(AppData.instance.verifyAppLockPin('0000'), isFalse);

    await AppData.instance.setPrivacyBlurOnBackground(true);
    expect(AppData.instance.privacyBlurOnBackground, isTrue);

    await AppData.instance.setAppLockPin(null);
    expect(AppData.instance.hasAppLockPin, isFalse);
  });

  testWidgets('PrivacyGate enforces PIN lock and lifecycle blur shield', (
    tester,
  ) async {
    await AppData.instance.setAppLockPin('2468');
    await AppData.instance.setPrivacyBlurOnBackground(true);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const PrivacyGate(
          child: Scaffold(body: Center(child: Text('secret-reader-body'))),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('privacy-lock-overlay')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('privacy-pin-input')), '1111');
    await tester.tap(find.byKey(const Key('privacy-unlock-button')));
    await tester.pumpAndSettle();
    expect(find.text('密码错误，请重试'), findsOneWidget);
    expect(find.byKey(const Key('privacy-lock-overlay')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('privacy-pin-input')), '2468');
    await tester.tap(find.byKey(const Key('privacy-unlock-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('privacy-lock-overlay')), findsNothing);
    expect(find.text('secret-reader-body'), findsOneWidget);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(find.byKey(const Key('privacy-blur-shield')), findsOneWidget);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.byKey(const Key('privacy-blur-shield')), findsNothing);
  });

  test('exportDownloadTaskToPdf exports PNG/JPEG chapter pages to valid PDF', () async {
    final tempDir = await Directory.systemTemp.createTemp('joycomic_pdf_test_');
    addTearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    final chapterDir = Directory(p.join(tempDir.path, 'chapter'))..createSync();
    final image1 = img.Image(width: 120, height: 180);
    img.fill(image1, color: img.ColorRgb8(200, 48, 51));
    final image2 = img.Image(width: 120, height: 180);
    img.fill(image2, color: img.ColorRgb8(30, 40, 60));

    final file1 = File(p.join(chapterDir.path, '0000.jpg'))
      ..writeAsBytesSync(img.encodeJpg(image1));
    final file2 = File(p.join(chapterDir.path, '0001.png'))
      ..writeAsBytesSync(img.encodePng(image2));
    expect(await file1.exists(), isTrue);
    expect(await file2.exists(), isTrue);

    final task = DownloadTask(
      id: 1,
      sourceKey: 'jm',
      comicId: '1494761',
      chapterId: '1',
      title: 'Test/Comic:Title',
      chapterTitle: '第 1 话',
      pageUrls: const <String>[
        'https://cdn.example.com/1.jpg',
        'https://cdn.example.com/2.png',
      ],
      completedCount: 2,
      directory: chapterDir.path,
      status: DownloadStatus.completed,
    );

    final outDir = Directory(p.join(tempDir.path, 'out'))..createSync();
    final pdfFile = await exportDownloadTaskToPdf(task, outputDirectory: outDir);

    expect(await pdfFile.exists(), isTrue);
    final bytes = await pdfFile.readAsBytes();
    expect(bytes.length, greaterThan(100));
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
  });

  test('exportImagesToPdf inspects magic bytes rather than trusting .jpg filename extension', () async {
    final tempDir = await Directory.systemTemp.createTemp('joycomic_pdf_magic_');
    addTearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    // Save PNG-encoded bytes inside a file named `.jpg` to verify magic-byte handling.
    final image = img.Image(width: 64, height: 64);
    img.fill(image, color: img.ColorRgb8(120, 180, 220));
    final mismatchedFile = File(p.join(tempDir.path, '0000.jpg'))
      ..writeAsBytesSync(img.encodePng(image));
    final outFile = File(p.join(tempDir.path, 'magic.pdf'));

    final result = await exportImagesToPdf(
      imageFiles: <File>[mismatchedFile],
      outputFile: outFile,
      title: 'Magic Bytes Test',
    );
    expect(await result.exists(), isTrue);
    final bytes = await result.readAsBytes();
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
  });
}
