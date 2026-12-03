import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:joycomic/foundation/app_package_info.dart';
import 'package:joycomic/foundation/app_update_checker.dart';
import 'package:joycomic/theme/app_theme.dart';
import 'package:joycomic/views/settings/about_page.dart';

typedef _StubHandler =
    ResponseBody Function(RequestOptions options);

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.handler);

  final _StubHandler handler;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return handler(options);
  }
}

ResponseBody _jsonResponse(
  Object body, {
  int statusCode = 200,
  Map<String, List<String>> headers = const {},
}) {
  return ResponseBody.fromString(
    jsonEncode(body),
    statusCode,
    headers: <String, List<String>>{
      Headers.contentTypeHeader: <String>['application/json'],
      ...headers,
    },
  );
}

Dio _stubDio(_StubHandler handler) {
  final dio = Dio(
    BaseOptions(validateStatus: (status) => status != null && status < 500),
  );
  dio.httpClientAdapter = _StubAdapter(handler);
  return dio;
}

Future<AppPackageInfo> _info(String version) async => AppPackageInfo(
  appName: 'JoyComic',
  version: version,
  buildNumber: '1',
);

void main() {
  group('isNewerVersion', () {
    test('compares semver numeric segments and prefixes', () {
      expect(isNewerVersion('1.0.0', 'v1.0.1'), isTrue);
      expect(isNewerVersion('1.2.0', '1.10.0'), isTrue);
      expect(isNewerVersion('1.0.0+1', '1.0.0'), isFalse);
      expect(isNewerVersion('1.1', '1.1.0'), isFalse);
      expect(isNewerVersion('1.1.0', '1.0.9'), isFalse);
    });

    test('handles prerelease and invalid versions safely', () {
      expect(isNewerVersion('1.1.0-beta.1', '1.1.0'), isTrue);
      expect(isNewerVersion('1.1.0-beta.1', '1.1.0-beta.2'), isTrue);
      expect(isNewerVersion('1.1.0', '1.1.0-beta.2'), isFalse);
      expect(isNewerVersion('未知', '1.0.1'), isFalse);
      expect(isNewerVersion('1.0.0', 'not-a-version'), isFalse);
    });
  });

  group('AppUpdateChecker', () {
    test('detects newer version from releases/latest API', () async {
      final dio = _stubDio((options) {
        expect(options.uri.toString(), joyComicLatestReleaseApiUrl);
        return _jsonResponse(<String, Object?>{
          'tag_name': 'v1.2.0',
          'html_url':
              'https://github.com/xiaoqi419/JoyComic/releases/tag/v1.2.0',
          'body': '新增液态玻璃底栏',
        });
      });

      final result = await AppUpdateChecker.checkForUpdate(
        packageInfoLoader: () => _info('1.0.0'),
        dio: dio,
      );

      expect(result.hasUpdate, isTrue);
      expect(result.hasError, isFalse);
      expect(result.latestVersion, 'v1.2.0');
      expect(
        result.releaseUrl,
        'https://github.com/xiaoqi419/JoyComic/releases/tag/v1.2.0',
      );
      expect(result.releaseNotes, '新增液态玻璃底栏');
    });

    test('falls back to releases list when releases/latest returns 404', () async {
      final dio = _stubDio((options) {
        final url = options.uri.toString();
        if (url == joyComicLatestReleaseApiUrl) {
          return _jsonResponse(<String, Object?>{'message': 'Not Found'}, statusCode: 404);
        }
        if (url == joyComicReleasesListApiUrl) {
          return _jsonResponse(<Object?>[
            <String, Object?>{
              'tag_name': 'v1.1.0-beta.1',
              'draft': false,
              'html_url':
                  'https://github.com/xiaoqi419/JoyComic/releases/tag/v1.1.0-beta.1',
              'body': 'Beta',
            },
          ]);
        }
        return _jsonResponse(<Object?>[]);
      });

      final result = await AppUpdateChecker.checkForUpdate(
        packageInfoLoader: () => _info('1.0.0'),
        dio: dio,
      );

      expect(result.hasUpdate, isTrue);
      expect(result.latestVersion, 'v1.1.0-beta.1');
    });

    test('falls back to web redirect location when GitHub API is rate limited', () async {
      final dio = _stubDio((options) {
        final url = options.uri.toString();
        if (url == joyComicLatestReleaseWebUrl) {
          return ResponseBody.fromString(
            '',
            302,
            headers: <String, List<String>>{
              'location': <String>[
                'https://github.com/xiaoqi419/JoyComic/releases/tag/v2.0.0',
              ],
            },
          );
        }
        return _jsonResponse(<String, Object?>{'message': 'rate limit'}, statusCode: 403);
      });

      final result = await AppUpdateChecker.checkForUpdate(
        packageInfoLoader: () => _info('1.0.0'),
        dio: dio,
      );

      expect(result.hasUpdate, isTrue);
      expect(result.latestVersion, 'v2.0.0');
      expect(
        result.releaseUrl,
        'https://github.com/xiaoqi419/JoyComic/releases/tag/v2.0.0',
      );
    });

    test('returns hasUpdate false when already on latest version', () async {
      final dio = _stubDio((options) {
        return _jsonResponse(<String, Object?>{
          'tag_name': 'v1.0.0',
          'html_url':
              'https://github.com/xiaoqi419/JoyComic/releases/tag/v1.0.0',
        });
      });

      final result = await AppUpdateChecker.checkForUpdate(
        packageInfoLoader: () => _info('1.0.0'),
        dio: dio,
      );

      expect(result.hasUpdate, isFalse);
      expect(result.hasError, isFalse);
    });
  });

  testWidgets('AboutPage checks update and opens GitHub release URL', (
    tester,
  ) async {
    Uri? launched;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: AboutPage(
          packageInfoLoader: () => _info('1.0.0'),
          launchUrl: (uri) async {
            launched = uri;
            return true;
          },
          updateChecker: () async => const AppUpdateResult(
            currentVersion: '1.0.0',
            latestVersion: 'v1.2.0',
            releaseUrl:
                'https://github.com/xiaoqi419/JoyComic/releases/tag/v1.2.0',
            releaseNotes: '修复更新检测',
            hasUpdate: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.pumpAndSettle();
    await tester.tap(find.text('检查更新'));
    await tester.pumpAndSettle();

    expect(find.text('发现新版本 v1.2.0'), findsOneWidget);
    await tester.tap(find.text('前往 GitHub 下载'));
    await tester.pumpAndSettle();

    expect(
      launched.toString(),
      'https://github.com/xiaoqi419/JoyComic/releases/tag/v1.2.0',
    );
  });
}
