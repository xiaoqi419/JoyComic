import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Android project configuration', () {
    test('Gradle configures applicationId, minSdk >= 23, R8, and optional release keystore', () {
      final gradle = File('android/app/build.gradle.kts').readAsStringSync();

      expect(gradle, contains('namespace = "top.ojason.joycomic"'));
      expect(gradle, contains('applicationId = "top.ojason.joycomic"'));
      expect(gradle, contains('minSdk = maxOf(flutter.minSdkVersion, 23)'));
      expect(gradle, contains('isMinifyEnabled = true'));
      expect(gradle, contains('isShrinkResources = true'));
      expect(gradle, contains('key.properties'));
      expect(File('android/app/proguard-rules.pro').existsSync(), isTrue);
    });

    test('AndroidManifest configures label, network permissions, cleartext, and backup safety', () {
      final manifest = File(
        'android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();

      expect(manifest, contains('android:label="Joy Comic"'));
      expect(manifest, contains('android.permission.INTERNET'));
      expect(manifest, contains('android:usesCleartextTraffic="true"'));
      expect(manifest, contains('android:allowBackup="false"'));
      expect(manifest, contains('android:enableOnBackInvokedCallback="true"'));
      expect(manifest, contains('android:scheme="https"'));
      expect(
        manifest,
        contains('io.flutter.embedding.android.EnableImpeller'),
      );
    });

    test('bundled font files are not truncated SFNT binaries', () {
      final fontDir = Directory('assets/fonts');
      if (!fontDir.existsSync()) return;
      for (final entity in fontDir.listSync().whereType<File>()) {
        final lower = entity.path.toLowerCase();
        if (!lower.endsWith('.ttf') && !lower.endsWith('.otf')) continue;
        final bytes = entity.readAsBytesSync();
        expect(bytes.length, greaterThan(12), reason: entity.path);
        final numTables = (bytes[4] << 8) | bytes[5];
        for (var i = 0; i < numTables; i++) {
          final off = 12 + i * 16;
          final tableOffset =
              (bytes[off + 8] << 24) |
              (bytes[off + 9] << 16) |
              (bytes[off + 10] << 8) |
              bytes[off + 11];
          final tableLen =
              (bytes[off + 12] << 24) |
              (bytes[off + 13] << 16) |
              (bytes[off + 14] << 8) |
              bytes[off + 15];
          expect(
            tableOffset + tableLen,
            lessThanOrEqualTo(bytes.length),
            reason: 'Truncated font table in ${entity.path}',
          );
        }
      }
    });

    test('MainActivity enables edge-to-edge and high refresh rate', () {
      final kt = File(
        'android/app/src/main/kotlin/top/ojason/joycomic/MainActivity.kt',
      ).readAsStringSync();

      expect(kt, contains('package top.ojason.joycomic'));
      expect(kt, contains('WindowCompat.setDecorFitsSystemWindows(window, false)'));
      expect(kt, contains('preferredDisplayModeId'));
    });

    test('iOS-only CNTabBarRouteObserver is guarded to iOS platform', () {
      final mainSource = File('lib/main.dart').readAsStringSync();

      expect(mainSource, contains('defaultTargetPlatform == TargetPlatform.iOS'));
      expect(mainSource, contains('CNTabBarRouteObserver()'));
    });

    test('GitHub Actions Android APK workflow builds split-per-abi APKs', () {
      final workflow = File(
        '.github/workflows/build-android.yml',
      ).readAsStringSync();

      expect(workflow, contains('runs-on: ubuntu-latest'));
      expect(workflow, contains('flutter build apk --release --split-per-abi'));
      expect(workflow, contains('app-arm64-v8a-release.apk'));
      expect(workflow, contains('actions/upload-artifact@v7'));
    });
  });
}
