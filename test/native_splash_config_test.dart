import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  const pngSignature = <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

  group('flutter_native_splash assets and configuration', () {
    test('light and dark splash background PNG assets exist and are valid PNGs', () {
      for (final assetPath in const [
        'assets/splash_bg_light.png',
        'assets/splash_bg_dark.png',
      ]) {
        final file = File(assetPath);
        expect(file.existsSync(), isTrue, reason: '$assetPath must exist');
        final bytes = file.readAsBytesSync();
        expect(bytes.length, greaterThan(8));
        expect(
          bytes.sublist(0, 8),
          pngSignature,
          reason: '$assetPath must start with the 8-byte PNG signature',
        );
      }
    });

    test('pubspec.yaml configures iOS light and dark splash backgrounds without color conflict', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('flutter_native_splash:'));

      final splashSection = pubspec.split('\nflutter_native_splash:').last;
      expect(splashSection, contains('android: false'));
      expect(splashSection, contains('ios: true'));
      expect(splashSection, contains('web: false'));
      expect(
        splashSection,
        contains('background_image: "assets/splash_bg_light.png"'),
      );
      expect(
        splashSection,
        contains('background_image_dark: "assets/splash_bg_dark.png"'),
      );
      expect(
        RegExp(r'^\s*color\s*:', multiLine: true).hasMatch(splashSection),
        isFalse,
        reason: 'flutter_native_splash forbids setting color together with background_image',
      );
    });

    test('CI pipelines invoke dart run flutter_native_splash:create', () {
      final codemagic = File('codemagic.yaml').readAsStringSync();
      final azure = File('azure-pipelines.yml').readAsStringSync();

      expect(codemagic, contains('dart run flutter_native_splash:create'));
      expect(azure, contains('dart run flutter_native_splash:create'));
    });

    test('lib/main.dart preserves and removes FlutterNativeSplash during startup', () {
      final mainSource = File('lib/main.dart').readAsStringSync();

      expect(
        mainSource,
        contains("import 'package:flutter_native_splash/flutter_native_splash.dart';"),
      );
      expect(mainSource, contains('FlutterNativeSplash.preserve'));
      expect(mainSource, contains('FlutterNativeSplash.remove'));
    });
  });
}
