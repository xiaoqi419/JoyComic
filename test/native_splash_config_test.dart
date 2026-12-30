import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('flutter_native_splash remote assets and configuration', () {
    test('local large splash PNG binaries are not kept under assets/', () {
      expect(File('assets/splash_bg_light.png').existsSync(), isFalse);
      expect(File('assets/splash_bg_dark.png').existsSync(), isFalse);
    });

    test('pubspec.yaml points flutter_native_splash to build/splash without color conflict', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('flutter_native_splash:'));

      final splashSection = pubspec.split('\nflutter_native_splash:').last;
      final topLevelSplash = splashSection.split('\n  android_12:').first;
      expect(topLevelSplash, contains('android: true'));
      expect(topLevelSplash, contains('ios: true'));
      expect(topLevelSplash, contains('web: false'));
      expect(
        topLevelSplash,
        contains('background_image: "build/splash/splash_bg_light.png"'),
      );
      expect(
        topLevelSplash,
        contains('background_image_dark: "build/splash/splash_bg_dark.png"'),
      );
      expect(
        RegExp(r'^  color\s*:', multiLine: true).hasMatch(topLevelSplash),
        isFalse,
        reason: 'flutter_native_splash forbids setting top-level color together with background_image',
      );
      expect(splashSection, contains('android_12:'));
    });

    test('CI pipelines fetch splash PNGs from object storage before running flutter_native_splash', () {
      for (final filePath in const ['codemagic.yaml', 'azure-pipelines.yml']) {
        final content = File(filePath).readAsStringSync();
        final lightIdx = content.indexOf('https://ywbmimg.yqzynkj.cn/splash_bg_light.png');
        final darkIdx = content.indexOf('https://ywbmimg.yqzynkj.cn/splash_bg_dark.png');
        final splashCmdIdx = content.indexOf('dart run flutter_native_splash:create');

        expect(lightIdx, greaterThan(-1), reason: '$filePath missing light splash URL');
        expect(darkIdx, greaterThan(-1), reason: '$filePath missing dark splash URL');
        expect(splashCmdIdx, greaterThan(lightIdx));
        expect(splashCmdIdx, greaterThan(darkIdx));
      }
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
