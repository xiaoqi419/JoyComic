/// GitHub Release 更新检测与跳转工具。
library;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart' as launcher;

import 'app_package_info.dart';
import 'log.dart';

const String joyComicRepoOwner = 'xiaoqi419';
const String joyComicRepoName = 'JoyComic';
const String joyComicReleasesUrl =
    'https://github.com/xiaoqi419/JoyComic/releases';
const String joyComicLatestReleaseApiUrl =
    'https://api.github.com/repos/xiaoqi419/JoyComic/releases/latest';
const String joyComicReleasesListApiUrl =
    'https://api.github.com/repos/xiaoqi419/JoyComic/releases?per_page=1';
const String joyComicTagsApiUrl =
    'https://api.github.com/repos/xiaoqi419/JoyComic/tags?per_page=1';
const String joyComicLatestReleaseWebUrl =
    'https://github.com/xiaoqi419/JoyComic/releases/latest';

typedef ExternalUrlLauncher = Future<bool> Function(Uri uri);
typedef AppUpdateCheckFn = Future<AppUpdateResult> Function();

class AppUpdateResult {
  const AppUpdateResult({
    required this.currentVersion,
    required this.latestVersion,
    required this.releaseUrl,
    this.releaseNotes = '',
    required this.hasUpdate,
    this.errorMessage,
  });

  final String currentVersion;
  final String latestVersion;
  final String releaseUrl;
  final String releaseNotes;
  final bool hasUpdate;
  final String? errorMessage;

  bool get hasError => errorMessage != null && errorMessage!.isNotEmpty;
}

class _ParsedSemver {
  const _ParsedSemver(this.core, this.prerelease);

  final List<int> core;
  final List<String> prerelease;
}

_ParsedSemver? _parseSemver(String raw) {
  var text = raw.trim();
  if (text.isEmpty) return null;
  if (text.startsWith('v') || text.startsWith('V')) {
    text = text.substring(1).trim();
  }
  final plusIndex = text.indexOf('+');
  if (plusIndex >= 0) {
    text = text.substring(0, plusIndex);
  }
  if (text.isEmpty) return null;

  String corePart = text;
  List<String> prerelease = const [];
  final dashIndex = text.indexOf('-');
  if (dashIndex >= 0) {
    corePart = text.substring(0, dashIndex);
    final pre = text.substring(dashIndex + 1).trim();
    if (pre.isNotEmpty) {
      prerelease = pre.split('.');
    }
  }

  final rawSegments = corePart.split('.');
  if (rawSegments.isEmpty) return null;
  final core = <int>[];
  for (final seg in rawSegments) {
    final value = int.tryParse(seg.trim());
    if (value == null || value < 0) return null;
    core.add(value);
  }
  return _ParsedSemver(core, prerelease);
}

int _comparePrerelease(List<String> a, List<String> b) {
  if (a.isEmpty && b.isEmpty) return 0;
  if (a.isEmpty) return 1; // 正式版 > 预发布版
  if (b.isEmpty) return -1;

  final len = a.length > b.length ? a.length : b.length;
  for (var i = 0; i < len; i++) {
    if (i >= a.length) return -1;
    if (i >= b.length) return 1;
    final sa = a[i];
    final sb = b[i];
    final na = int.tryParse(sa);
    final nb = int.tryParse(sb);
    if (na != null && nb != null) {
      if (na != nb) return na.compareTo(nb);
    } else if (na != null) {
      return -1; // 数字标识符优先级低于非数字标识符
    } else if (nb != null) {
      return 1;
    } else {
      final cmp = sa.compareTo(sb);
      if (cmp != 0) return cmp;
    }
  }
  return 0;
}

/// 比较 [latest] 是否严格高于 [current]。
bool isNewerVersion(String current, String latest) {
  final cur = _parseSemver(current);
  final lat = _parseSemver(latest);
  if (cur == null || lat == null) return false;

  final len = cur.core.length > lat.core.length
      ? cur.core.length
      : lat.core.length;
  for (var i = 0; i < len; i++) {
    final c = i < cur.core.length ? cur.core[i] : 0;
    final l = i < lat.core.length ? lat.core[i] : 0;
    if (l != c) return l > c;
  }

  return _comparePrerelease(lat.prerelease, cur.prerelease) > 0;
}

class AppUpdateChecker {
  AppUpdateChecker._();

  static const Duration _timeout = Duration(seconds: 8);

  static Dio _createDio() {
    return Dio(
      BaseOptions(
        connectTimeout: _timeout,
        receiveTimeout: _timeout,
        sendTimeout: _timeout,
        headers: const <String, Object?>{
          'Accept': 'application/vnd.github+json',
          'User-Agent': 'JoyComic',
        },
        validateStatus: (status) => status != null && status < 500,
      ),
    );
  }

  static Future<AppUpdateResult> checkForUpdate({
    AppPackageInfoLoader? packageInfoLoader,
    Dio? dio,
  }) async {
    final info = await (packageInfoLoader ?? loadAppPackageInfo)();
    final currentVersion = info.version;
    final client = dio ?? _createDio();
    final ownsDio = dio == null;
    String? lastError;

    try {
      // 1. 优先查 GitHub Releases Latest API
      final latestAttempt = await _tryLatestReleaseApi(client);
      if (latestAttempt.release != null) {
        return _buildResult(currentVersion, latestAttempt.release!);
      }
      lastError = latestAttempt.error ?? lastError;

      // 2. 回退查 Releases 列表第一条（兼容仅有预发布版、/latest 返回 404 的情况）
      final listAttempt = await _tryReleasesListApi(client);
      if (listAttempt.release != null) {
        return _buildResult(currentVersion, listAttempt.release!);
      }
      lastError = listAttempt.error ?? lastError;

      // 3. 回退查 Tags API
      final tagsAttempt = await _tryTagsApi(client);
      if (tagsAttempt.release != null) {
        return _buildResult(currentVersion, tagsAttempt.release!);
      }
      lastError = tagsAttempt.error ?? lastError;

      // 4. 最后回退通过网页 /releases/latest 302 Location 提取最新 tag（绕过 API 限流）
      final webAttempt = await _tryLatestWebRedirect(client);
      if (webAttempt.release != null) {
        return _buildResult(currentVersion, webAttempt.release!);
      }
      lastError = webAttempt.error ?? lastError;

      return AppUpdateResult(
        currentVersion: currentVersion,
        latestVersion: '',
        releaseUrl: joyComicReleasesUrl,
        hasUpdate: false,
        errorMessage: lastError ?? '暂未获取到发布版本信息',
      );
    } catch (error, stackTrace) {
      Log.w('App update check failed', error: error);
      Log.d('App update check stack', stackTrace.toString());
      return AppUpdateResult(
        currentVersion: currentVersion,
        latestVersion: '',
        releaseUrl: joyComicReleasesUrl,
        hasUpdate: false,
        errorMessage: error.toString(),
      );
    } finally {
      if (ownsDio) {
        client.close();
      }
    }
  }

  static AppUpdateResult _buildResult(
    String currentVersion,
    _RemoteRelease remote,
  ) {
    final hasUpdate = isNewerVersion(currentVersion, remote.tagName);
    return AppUpdateResult(
      currentVersion: currentVersion,
      latestVersion: remote.tagName,
      releaseUrl: remote.url,
      releaseNotes: remote.notes,
      hasUpdate: hasUpdate,
    );
  }

  static Future<({_RemoteRelease? release, String? error})>
  _tryLatestReleaseApi(Dio client) async {
    try {
      final response = await client.get<Object?>(joyComicLatestReleaseApiUrl);
      if (response.statusCode == 200 && response.data is Map) {
        final release = _parseReleaseMap(
          Map<String, dynamic>.from(response.data! as Map),
        );
        if (release != null) return (release: release, error: null);
      }
      return (
        release: null,
        error: 'releases/latest HTTP ${response.statusCode ?? 'unknown'}',
      );
    } catch (error) {
      return (release: null, error: error.toString());
    }
  }

  static Future<({_RemoteRelease? release, String? error})>
  _tryReleasesListApi(Dio client) async {
    try {
      final response = await client.get<Object?>(joyComicReleasesListApiUrl);
      if (response.statusCode == 200 && response.data is List) {
        for (final item in response.data! as List) {
          if (item is Map) {
            final map = Map<String, dynamic>.from(item);
            if (map['draft'] == true) continue;
            final release = _parseReleaseMap(map);
            if (release != null) return (release: release, error: null);
          }
        }
      }
      return (
        release: null,
        error: 'releases list HTTP ${response.statusCode ?? 'unknown'}',
      );
    } catch (error) {
      return (release: null, error: error.toString());
    }
  }

  static Future<({_RemoteRelease? release, String? error})> _tryTagsApi(
    Dio client,
  ) async {
    try {
      final response = await client.get<Object?>(joyComicTagsApiUrl);
      if (response.statusCode == 200 && response.data is List) {
        for (final item in response.data! as List) {
          if (item is Map) {
            final tag = item['name']?.toString().trim() ?? '';
            if (tag.isNotEmpty) {
              return (
                release: _RemoteRelease(
                  tagName: tag,
                  url:
                      '$joyComicReleasesUrl/tag/${Uri.encodeComponent(tag)}',
                  notes: '',
                ),
                error: null,
              );
            }
          }
        }
      }
      return (
        release: null,
        error: 'tags API HTTP ${response.statusCode ?? 'unknown'}',
      );
    } catch (error) {
      return (release: null, error: error.toString());
    }
  }

  static Future<({_RemoteRelease? release, String? error})>
  _tryLatestWebRedirect(Dio client) async {
    try {
      final response = await client.get<Object?>(
        joyComicLatestReleaseWebUrl,
        options: Options(
          followRedirects: false,
          validateStatus: (status) => status != null && status < 500,
        ),
      );
      final location = response.headers.value('location')?.trim() ?? '';
      final match = RegExp(r'/releases/tag/([^/?#]+)').firstMatch(location);
      if (match != null) {
        final rawTag = Uri.decodeComponent(match.group(1)!);
        final resolvedUrl = location.startsWith('http')
            ? location
            : 'https://github.com$location';
        return (
          release: _RemoteRelease(
            tagName: rawTag,
            url: resolvedUrl,
            notes: '',
          ),
          error: null,
        );
      }
      return (
        release: null,
        error: 'web latest HTTP ${response.statusCode ?? 'unknown'}',
      );
    } catch (error) {
      return (release: null, error: error.toString());
    }
  }

  static _RemoteRelease? _parseReleaseMap(Map<String, dynamic> map) {
    final tag = map['tag_name']?.toString().trim() ?? '';
    if (tag.isEmpty) return null;
    final htmlUrl = map['html_url']?.toString().trim() ?? '';
    final notes = map['body']?.toString().trim() ?? '';
    return _RemoteRelease(
      tagName: tag,
      url: htmlUrl.isNotEmpty
          ? htmlUrl
          : '$joyComicReleasesUrl/tag/${Uri.encodeComponent(tag)}',
      notes: notes,
    );
  }
}

class _RemoteRelease {
  const _RemoteRelease({
    required this.tagName,
    required this.url,
    required this.notes,
  });

  final String tagName;
  final String url;
  final String notes;
}

Future<bool> _defaultLaunchExternal(Uri uri) =>
    launcher.launchUrl(uri, mode: launcher.LaunchMode.externalApplication);

/// 弹出更新提示框，引导跳转到对应 GitHub Release 页面下载。
Future<void> showUpdateDialog(
  BuildContext context,
  AppUpdateResult result, {
  ExternalUrlLauncher launchUrl = _defaultLaunchExternal,
}) async {
  final notes = result.releaseNotes.trim();
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text('发现新版本 ${result.latestVersion}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('当前版本：${result.currentVersion}'),
            const SizedBox(height: 8),
            if (notes.isNotEmpty)
              Text(
                notes,
                maxLines: 8,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(dialogContext).textTheme.bodySmall,
              )
            else
              const Text('点击下方按钮前往 GitHub Releases 下载最新版本。'),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: const Text('稍后再说'),
        ),
        FilledButton(
          onPressed: () async {
            Navigator.of(dialogContext).pop();
            final uri = Uri.tryParse(result.releaseUrl) ??
                Uri.parse(joyComicReleasesUrl);
            await launchUrl(uri);
          },
          child: const Text('前往 GitHub 下载'),
        ),
      ],
    ),
  );
}
