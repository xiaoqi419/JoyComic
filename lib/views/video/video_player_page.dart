/// JM video detail and playback with native, WebView, and browser fallbacks.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:joycomic/theme/app_theme_context.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';
import 'package:webview_flutter_wkwebview/webview_flutter_wkwebview.dart';

import '../../database/joy_database.dart';
import '../../database/video_history_helper.dart';
import '../../foundation/log.dart';
import '../../network/jm/jm_network.dart';
import '../../network/jm/jm_video_adapter.dart';
import '../../network/maccms/maccms_video_network.dart';
import '../../network/res.dart';
import '../../network/video/video_source_models.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_safe_area.dart';
import '../../theme/app_spacing.dart';
import 'hls_quality.dart';
import 'widgets/media_kit_video_player.dart';
import 'widgets/video_episode_panel.dart';

typedef JmVideoDetailLoader = Future<Res<JmVideoDetail>> Function(String id);
typedef UnifiedVideoDetailLoader =
    Future<Res<UnifiedVideoDetail>> Function(String id);
typedef DirectVideoPlayerBuilder =
    Widget Function(
      BuildContext context,
      String source,
      VoidCallback onFailure,
    );
typedef DirectHlsWebViewBuilder =
    Widget Function(
      BuildContext context,
      String source,
      VoidCallback onFailure,
    );
typedef VideoWebViewBuilder =
    Widget Function(
      BuildContext context,
      String url,
      ValueChanged<String> onExtracted,
    );
typedef ExternalVideoLauncher = Future<bool> Function(Uri uri);
typedef RemoteVideoUriChecker = Future<bool> Function(Uri uri);
typedef HlsManifestLoader = Future<String> Function(Uri uri);
typedef VideoOrientationsSetter =
    Future<void> Function(List<DeviceOrientation> orientations);
typedef VideoUiModeSetter = Future<void> Function(SystemUiMode mode);

Future<void> applyVideoFullscreenState({
  required bool fullscreen,
  required List<DeviceOrientation> restoreOrientations,
  VideoOrientationsSetter? setOrientations,
  VideoUiModeSetter? setUiMode,
}) async {
  final orientations = setOrientations ?? SystemChrome.setPreferredOrientations;
  final uiMode =
      setUiMode ?? (mode) => SystemChrome.setEnabledSystemUIMode(mode);
  if (fullscreen) {
    await orientations(const <DeviceOrientation>[
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    await uiMode(SystemUiMode.immersiveSticky);
    return;
  }
  await orientations(restoreOrientations);
  await uiMode(SystemUiMode.edgeToEdge);
}

class NavigationApprovalTracker {
  int _generation = 0;
  final Map<String, int> _approved = <String, int>{};
  final Map<String, int> _loaded = <String, int>{};

  int get generation => _generation;

  int beginRequest() => ++_generation;

  void approve(String url, int generation) {
    if (generation == _generation) _approved[url] = generation;
  }

  bool consume(String url) {
    final approvedGeneration = _approved.remove(url);
    if (approvedGeneration == null || approvedGeneration != _generation) {
      return false;
    }
    _loaded[url] = approvedGeneration;
    return true;
  }

  void revoke(String url, int generation) {
    if (_approved[url] == generation) _approved.remove(url);
  }

  bool isLoaded(String url) => _loaded[url] == _generation;
}

bool isMainFrameNavigation(NavigationRequest request) => request.isMainFrame;

Future<bool> shouldAllowVideoSubframeNavigation(
  NavigationRequest request, {
  RemoteVideoUriChecker? remoteUriChecker,
}) async {
  if (request.isMainFrame) return false;
  if (request.url == 'about:blank') return true;
  final uri = safeRemoteHttpUri(request.url);
  if (uri == null) return false;
  return (remoteUriChecker ?? isResolvedPublicHttpUri)(uri);
}

const videoWebViewPlaybackPolicy = (
  allowsInlineMediaPlayback: true,
  requiresUserAction: false,
);

PlatformWebViewControllerCreationParams videoWebViewCreationParams({
  required bool useWebKit,
}) {
  if (useWebKit) {
    return WebKitWebViewControllerCreationParams(
      allowsInlineMediaPlayback:
          videoWebViewPlaybackPolicy.allowsInlineMediaPlayback,
      mediaTypesRequiringUserAction:
          videoWebViewPlaybackPolicy.requiresUserAction
          ? const <PlaybackMediaTypes>{
              PlaybackMediaTypes.audio,
              PlaybackMediaTypes.video,
            }
          : const <PlaybackMediaTypes>{},
    );
  }
  return const PlatformWebViewControllerCreationParams();
}

String resolveJmVideoPageUrl(
  String videoId, {
  String fullUrl = '',
  String backlink = '',
  String initialBacklink = '',
}) {
  final fallback = Uri.parse('https://18comic.vip/video/$videoId');
  final publicBase = Uri.parse('https://18comic.vip/');
  for (final raw in <String>[fullUrl, backlink, initialBacklink]) {
    final uri = validatedHttpUri(raw, base: publicBase);
    if (uri != null && isTrustedJmPageUri(uri, initial: uri)) {
      return uri.toString();
    }
  }
  return fallback.toString();
}

String _describeRemoteUri(String raw, {Uri? base}) {
  final uri = validatedHttpUri(raw, base: base);
  if (uri == null) return 'invalid-uri';
  return '${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}${uri.path}';
}

bool isCurrentGenerationResource<T extends Object>(
  T candidate,
  T current,
  int generation,
  int currentGeneration,
) => identical(candidate, current) && generation == currentGeneration;

Key videoWebViewKey(String url) => ValueKey<String>(url);

typedef MediaKitWidgetBuilder =
    Widget Function(
      BuildContext context,
      String source,
      String mediaKey,
      Duration initialPosition,
      void Function(String mediaKey, Duration position, Duration duration)
          onProgress,
      VoidCallback onToggleFullscreen,
      VoidCallback onFailure,
    );

class VideoPlayerPage extends StatefulWidget {
  const VideoPlayerPage({
    super.key,
    required this.videoId,
    this.sourceKey = 'jm',
    this.videoType = '',
    this.initialTitle = '',
    this.initialBacklink = '',
    this.initialLineIndex,
    this.initialEpisodeIndex,
    this.loader,
    this.macCmsLoader,
    this.historyHelper,
    this.directPlayerBuilder,
    this.mediaKitBuilder,
    this.directHlsWebViewBuilder,
    this.webViewBuilder,
    this.externalLauncher,
    this.remoteUriChecker,
    this.hlsManifestLoader,
    this.restoreOrientations = const <DeviceOrientation>[
      DeviceOrientation.portraitUp,
    ],
  });

  final String videoId;
  final String sourceKey;
  final String videoType;
  final String initialTitle;
  final String initialBacklink;
  final int? initialLineIndex;
  final int? initialEpisodeIndex;
  final JmVideoDetailLoader? loader;
  final UnifiedVideoDetailLoader? macCmsLoader;
  final VideoHistoryHelper? historyHelper;
  final DirectVideoPlayerBuilder? directPlayerBuilder;
  final MediaKitWidgetBuilder? mediaKitBuilder;
  final DirectHlsWebViewBuilder? directHlsWebViewBuilder;
  final VideoWebViewBuilder? webViewBuilder;
  final ExternalVideoLauncher? externalLauncher;
  final RemoteVideoUriChecker? remoteUriChecker;
  final HlsManifestLoader? hlsManifestLoader;
  final List<DeviceOrientation> restoreOrientations;

  @override
  State<VideoPlayerPage> createState() => _VideoPlayerPageState();
}

class _VideoPlayerPageState extends State<VideoPlayerPage> {
  final Set<String> _failedSources = <String>{};
  int _loadGeneration = 0;
  int _playbackGeneration = 0;
  UnifiedVideoDetail? _detail;
  String? _error;
  String? _extractedSource;
  String? _directFallbackSource;
  bool _loading = true;
  bool _useWebView = false;
  bool _webFailed = false;
  final Set<String> _acceptedExtractionSources = <String>{};
  int? _pendingExtractionSession;
  String? _queuedExtractionSource;
  String? _activeExtractedSource;
  List<HlsVariant> _qualityVariants = const <HlsVariant>[];
  Uri? _selectedQualityUri;
  Uri? _qualityMasterUri;
  bool _isFullscreen = false;
  bool _retriedSignatureRefresh = false;
  Future<void> _fullscreenTransition = Future<void>.value();
  int _fullscreenGeneration = 0;

  int _selectedLineIndex = 0;
  int _selectedEpisodeIndex = 0;
  Duration _resumePosition = Duration.zero;
  Duration _lastDuration = Duration.zero;
  String? _approvedDirectSource;
  final GlobalKey _playerWidgetKey = GlobalKey();

  VideoSourceType get _sourceType => VideoSourceType.fromKey(widget.sourceKey);

  List<VideoPlayLine> get _lines => _detail?.lines ?? const <VideoPlayLine>[];

  List<VideoPlayEpisode> get _currentLineEpisodes {
    if (_lines.isEmpty) return const <VideoPlayEpisode>[];
    final safeLine = _selectedLineIndex.clamp(0, _lines.length - 1);
    return _lines[safeLine].episodes;
  }

  VideoPlayEpisode? get _currentEpisode {
    final detail = _detail;
    if (detail == null) return null;
    return detail
        .resolveEpisode(
          lineIndex: _selectedLineIndex,
          episodeIndex: _selectedEpisodeIndex,
        )
        .episode;
  }

  String get _activeRawVideoSrc => _currentEpisode?.url ?? '';

  bool get _hasNextEpisode {
    final episodes = _currentLineEpisodes;
    return _selectedEpisodeIndex + 1 < episodes.length;
  }

  VideoHistoryHelper? _safeHistoryHelper() {
    if (widget.historyHelper != null) return widget.historyHelper;
    try {
      return VideoHistoryHelper(JoyDatabase.instance.core);
    } catch (_) {
      return null;
    }
  }

  Future<Res<UnifiedVideoDetail>> _fetchDetail(String id) async {
    if (_sourceType == VideoSourceType.picacg) {
      final macCmsLoader =
          widget.macCmsLoader ?? MacCmsVideoNetwork().getVideoDetail;
      return macCmsLoader(id);
    }
    final jmLoader =
        widget.loader ??
        (targetId) =>
            JmNetwork().getVideoDetail(targetId, videoType: widget.videoType);
    final jmResult = await jmLoader(id);
    if (jmResult.error) return Res(null, errorMessage: jmResult.errorMessage);
    return Res(jmVideoDetailToUnified(jmResult.data));
  }

  String get _fullUrl {
    final detail = _detail;
    if (_sourceType == VideoSourceType.picacg) {
      return _directSource.isNotEmpty ? _directSource : _activeRawVideoSrc;
    }
    return resolveJmVideoPageUrl(
      widget.videoId,
      fullUrl: detail?.fullUrl ?? '',
      backlink: detail?.backlink ?? '',
      initialBacklink: widget.initialBacklink,
    );
  }

  String get _directSource {
    final raw = _extractedSource ?? _activeRawVideoSrc;
    if (raw.trim().isEmpty) return '';
    final original = safeRemoteHttpUri(
      raw,
      base: _sourceType == VideoSourceType.jm ? Uri.parse(_fullUrl) : null,
    );
    return (_selectedQualityUri ?? _qualityMasterUri ?? original)?.toString() ??
        '';
  }

  HlsManifestLoader get _hlsLoader =>
      widget.hlsManifestLoader ?? _loadHlsManifest;

  Future<String> _loadHlsManifest(Uri uri) async {
    final client = HttpClient();
    try {
      final request = await client
          .getUrl(uri)
          .timeout(const Duration(seconds: 8));
      request.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0');
      if (_fullUrl.isNotEmpty) {
        request.headers.set(HttpHeaders.refererHeader, _fullUrl);
      }
      final response = await request.close().timeout(
        const Duration(seconds: 8),
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException('manifest status ${response.statusCode}');
      }
      return readHlsManifest(response.timeout(const Duration(seconds: 8)));
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _discoverHlsQualities(
    Uri source,
    int generation,
    int playbackGeneration,
  ) async {
    if (!isHlsManifestCandidate(source)) return;
    try {
      final manifest = await _hlsLoader(source);
      final parsed = parseHlsVariants(manifest, source);
      final variants = <HlsVariant>[];
      bool isStale() =>
          !mounted ||
          generation != _loadGeneration ||
          playbackGeneration != _playbackGeneration ||
          source.toString() != _directSource;
      if (isStale()) return;
      for (final variant in parsed.take(12)) {
        if (isStale()) return;
        if (await _isRemoteUriAllowed(variant.uri)) variants.add(variant);
        if (isStale()) return;
      }
      final selectable = variants.length >= 2 ? variants : const <HlsVariant>[];
      setState(() {
        _qualityMasterUri = source;
        _qualityVariants = selectable;
        _selectedQualityUri = null;
      });
      Log.i(
        'Video HLS quality discovery',
        'source=${_describeRemoteUri(source.toString())} variants=${selectable.length}',
      );
    } catch (error) {
      if (!mounted ||
          generation != _loadGeneration ||
          playbackGeneration != _playbackGeneration) {
        return;
      }
      Log.w(
        'Video HLS quality discovery failed',
        error: '${_describeRemoteUri(source.toString())} ${error.runtimeType}',
      );
    }
  }

  String get _currentQualityLabel => _selectedQualityUri == null
      ? '自动'
      : _qualityVariants
            .firstWhere(
              (variant) => variant.uri == _selectedQualityUri,
              orElse: () => _qualityVariants.first,
            )
            .label;

  void _selectQuality(String value) {
    HlsVariant? selected;
    if (value.isNotEmpty) {
      for (final variant in _qualityVariants) {
        if (variant.uri.toString() == value) {
          selected = variant;
          break;
        }
      }
      if (selected == null) return;
    }
    if (selected?.uri == _selectedQualityUri ||
        selected == null && _selectedQualityUri == null) {
      return;
    }
    final nextSource = selected?.uri ?? _qualityMasterUri;
    setState(() {
      _selectedQualityUri = selected?.uri;
      if (nextSource != null && !_useWebView) {
        _approvedDirectSource = nextSource.toString();
      }
      if (_directFallbackSource != null) {
        _directFallbackSource = nextSource?.toString();
      }
    });
    Log.i('Video HLS quality selected', 'quality=${selected?.label ?? 'auto'}');
  }

  Future<bool> _isRemoteUriAllowed(Uri uri) async {
    final checker = widget.remoteUriChecker;
    if (checker != null) return checker(uri);
    return isPlaybackRemoteUriAllowed(
      uri,
      trustJmHosts: _sourceType == VideoSourceType.jm,
    );
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    final playbackGen = ++_playbackGeneration;
    final videoId = widget.videoId;
    Log.i('Video detail load', 'source=${_sourceType.key} id=$videoId');

    final savedHistory = _safeHistoryHelper()?.find(_sourceType.key, videoId);
    final requestedLine =
        widget.initialLineIndex ?? savedHistory?.lineIndex ?? 0;
    final requestedEp =
        widget.initialEpisodeIndex ?? savedHistory?.episodeIndex ?? 0;

    try {
      final result = await _fetchDetail(videoId);
      var canPlayDirectly = false;
      var sourceDescription = 'n/a';
      Uri? directSource;
      var resolvedLine = 0;
      var resolvedEp = 0;
      var resumePos = Duration.zero;

      final preferSavedHistory =
          widget.initialLineIndex == null &&
          widget.initialEpisodeIndex == null &&
          savedHistory != null;
      var matchesSavedHistory = false;
      var resolvedDuration = Duration.zero;

      if (!result.error) {
        final resolved = result.data.resolveEpisode(
          lineIndex: requestedLine,
          episodeIndex: requestedEp,
          episodeName: preferSavedHistory ? savedHistory.episodeName : null,
          lineName: preferSavedHistory ? savedHistory.lineName : null,
          episodeUrl: preferSavedHistory ? savedHistory.episodeUrl : null,
          episodeNameExplicit: preferSavedHistory
              ? savedHistory.episodeNameExplicit
              : null,
        );
        resolvedLine = resolved.lineIndex;
        resolvedEp = resolved.episodeIndex;
        final savedEpName = savedHistory?.episodeName.trim().toLowerCase() ?? '';
        final savedUrl = savedHistory?.episodeUrl.trim() ?? '';
        final savedLineName = savedHistory?.lineName.trim().toLowerCase() ?? '';
        final resolvedEpisode = resolved.episode;
        final resolvedEpName =
            resolvedEpisode?.name.trim().toLowerCase() ?? '';
        final resolvedUrl = resolvedEpisode?.url.trim() ?? '';
        final resolvedLineName =
            (resolvedLine >= 0 && resolvedLine < result.data.lines.length)
            ? result.data.lines[resolvedLine].name.trim().toLowerCase()
            : '';

        if (preferSavedHistory) {
          if (savedUrl.isNotEmpty && resolvedUrl == savedUrl) {
            matchesSavedHistory = true;
          } else if (savedHistory.episodeNameExplicit == true) {
            matchesSavedHistory =
                resolvedEpisode != null &&
                resolvedEpisode.hasExplicitName &&
                resolvedEpName == savedEpName;
          } else if (savedHistory.episodeNameExplicit == false) {
            final lineMatches = savedLineName.isNotEmpty
                ? resolvedLineName == savedLineName
                : resolved.lineIndex == savedHistory.lineIndex;
            matchesSavedHistory =
                lineMatches &&
                resolved.episodeIndex == savedHistory.episodeIndex;
          } else if (savedEpName.isNotEmpty) {
            final hasCrossLineExplicit = result.data.lines.any(
              (line) => line.episodes.any(
                (ep) =>
                    ep.hasExplicitName &&
                    ep.name.trim().toLowerCase() == savedEpName,
              ),
            );
            final ambiguousLegacy =
                resolvedEpisode != null &&
                !resolvedEpisode.hasExplicitName &&
                hasCrossLineExplicit;
            if (ambiguousLegacy) {
              matchesSavedHistory = false;
            } else {
              matchesSavedHistory =
                  resolvedEpisode != null &&
                  resolvedEpName == savedEpName &&
                  (resolvedEpisode.hasExplicitName ||
                      (resolved.lineIndex == savedHistory.lineIndex &&
                          resolved.episodeIndex == savedHistory.episodeIndex));
            }
          } else {
            matchesSavedHistory =
                resolved.lineIndex == savedHistory.lineIndex &&
                resolved.episodeIndex == savedHistory.episodeIndex;
          }
          if (matchesSavedHistory && savedHistory.positionMs > 0) {
            resumePos = Duration(milliseconds: savedHistory.positionMs);
          }
          if (matchesSavedHistory && savedHistory.durationMs > 0) {
            resolvedDuration = Duration(milliseconds: savedHistory.durationMs);
          }
        }
        final rawSrc = resolved.episode?.url ?? '';
        final jmPageUrl = _sourceType == VideoSourceType.jm
            ? resolveJmVideoPageUrl(
                videoId,
                fullUrl: result.data.fullUrl,
                backlink: result.data.backlink,
                initialBacklink: widget.initialBacklink,
              )
            : '';
        final baseUri = _sourceType == VideoSourceType.jm
            ? Uri.parse(jmPageUrl)
            : null;
        final source = safeRemoteHttpUri(rawSrc, base: baseUri);
        sourceDescription = _describeRemoteUri(rawSrc, base: baseUri);
        if (rawSrc.isNotEmpty && source != null) {
          canPlayDirectly = await _isRemoteUriAllowed(source);
          if (canPlayDirectly) directSource = source;
        }
      }
      if (!mounted ||
          generation != _loadGeneration ||
          playbackGen != _playbackGeneration) {
        return;
      }
      Log.i(
        'Video detail result',
        'source=${_sourceType.key} id=$videoId error=${result.error} '
            'url=$sourceDescription direct=$canPlayDirectly',
      );
      setState(() {
        _loading = false;
        if (result.error) {
          _approvedDirectSource = null;
          _error = result.errorMessageWithoutNull;
          _useWebView = _sourceType == VideoSourceType.jm;
        } else {
          _detail = result.data;
          _selectedLineIndex = resolvedLine;
          _selectedEpisodeIndex = resolvedEp;
          _resumePosition = resumePos;
          _lastDuration = resolvedDuration;
          _approvedDirectSource = canPlayDirectly ? directSource?.toString() : null;
          if (!canPlayDirectly && _sourceType == VideoSourceType.picacg) {
            _error = result.data.hasPlayableSource
                ? '播放地址安全校验未通过或域名解析失败'
                : '该作品暂无可用播放线路';
            _useWebView = false;
          } else {
            _error = null;
            _useWebView = !canPlayDirectly;
          }
        }
      });
      final shouldPreserveUnmatchedHistory =
          preferSavedHistory &&
          savedHistory.positionMs > 0 &&
          !matchesSavedHistory;
      if (!result.error && !shouldPreserveUnmatchedHistory) {
        _saveHistoryRecord(
          position: resumePos,
          duration: resolvedDuration,
        );
      }
      if (directSource != null) {
        unawaited(_discoverHlsQualities(directSource, generation, playbackGen));
      }
    } catch (error, stackTrace) {
      if (!mounted || generation != _loadGeneration) return;
      Log.e('Video detail exception', error: error, stackTrace: stackTrace);
      setState(() {
        _loading = false;
        _error = '视频详情加载失败';
        _useWebView = _sourceType == VideoSourceType.jm;
      });
    }
  }

  Future<void> _switchSelection({
    required int lineIndex,
    required int episodeIndex,
    bool preservePosition = false,
  }) async {
    final detail = _detail;
    if (detail == null) return;
    final resolved = detail.resolveEpisode(
      lineIndex: lineIndex,
      episodeIndex: episodeIndex,
    );
    final episode = resolved.episode;
    if (episode == null) return;

    final originLineIndex = _selectedLineIndex;
    final originEpisodeIndex = _selectedEpisodeIndex;

    final loadGen = _loadGeneration;
    final playbackGen = ++_playbackGeneration;
    final uri = safeRemoteHttpUri(
      episode.url,
      base: _sourceType == VideoSourceType.jm ? Uri.parse(_fullUrl) : null,
    );
    final allowed = uri != null && await _isRemoteUriAllowed(uri);
    if (!mounted ||
        loadGen != _loadGeneration ||
        playbackGen != _playbackGeneration) {
      return;
    }
    if (!allowed) {
      setState(() {
        _error = '播放地址安全校验未通过或域名解析失败';
      });
      return;
    }

    final sameOrigin =
        _selectedLineIndex == originLineIndex &&
        _selectedEpisodeIndex == originEpisodeIndex;
    final nextPosition =
        (preservePosition && sameOrigin) ? _resumePosition : Duration.zero;
    final nextDuration =
        (preservePosition && sameOrigin) ? _lastDuration : Duration.zero;

    setState(() {
      _selectedLineIndex = resolved.lineIndex;
      _selectedEpisodeIndex = resolved.episodeIndex;
      _resumePosition = nextPosition;
      _lastDuration = nextDuration;
      _approvedDirectSource = uri.toString();
      _qualityVariants = const <HlsVariant>[];
      _selectedQualityUri = null;
      _qualityMasterUri = null;
      _directFallbackSource = null;
      _useWebView = false;
      _webFailed = false;
      _error = null;
    });
    _saveHistoryRecord(position: nextPosition, duration: nextDuration);
    unawaited(_discoverHlsQualities(uri, loadGen, playbackGen));
  }

  Future<void> _switchLine(int lineIndex) async {
    final detail = _detail;
    if (detail == null ||
        lineIndex == _selectedLineIndex ||
        lineIndex < 0 ||
        lineIndex >= detail.lines.length) {
      return;
    }
    final targetLine = detail.lines[lineIndex];
    if (targetLine.episodes.isEmpty) return;
    final currentEpisode = _currentEpisode;
    final currentName = currentEpisode?.name ?? '';
    final matchedIndex = matchFallbackEpisodeIndex(
      targetLine.episodes,
      currentIndex: _selectedEpisodeIndex,
      currentName: currentName,
      currentHasExplicitName: currentEpisode?.hasExplicitName ?? false,
    );
    if (matchedIndex != null) {
      await _switchSelection(
        lineIndex: lineIndex,
        episodeIndex: matchedIndex,
        preservePosition: true,
      );
      return;
    }
    if (!mounted) return;
    _showLineEpisodeChoiceSheet(lineIndex);
  }

  void _showLineEpisodeChoiceSheet(int lineIndex) {
    final detail = _detail;
    if (detail == null || lineIndex < 0 || lineIndex >= detail.lines.length) {
      return;
    }
    final targetLine = detail.lines[lineIndex];
    if (targetLine.episodes.isEmpty) return;
    final currentName = _currentEpisode?.name.trim() ?? '';
    final displayCurrent = currentName.isEmpty
        ? '第${_selectedEpisodeIndex + 1}集'
        : currentName;
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '线路「${targetLine.name}」未找到「$displayCurrent」，请选择要播放的集数',
                style: Theme.of(sheetContext).textTheme.titleSmall,
              ),
              const SizedBox(height: AppSpacing.sm),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 280),
                child: GridView.builder(
                  shrinkWrap: true,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                    childAspectRatio: 2.6,
                  ),
                  itemCount: targetLine.episodes.length,
                  itemBuilder: (_, epIndex) => OutlinedButton(
                    onPressed: () {
                      Navigator.of(sheetContext).pop();
                      unawaited(
                        _switchSelection(
                          lineIndex: lineIndex,
                          episodeIndex: epIndex,
                        ),
                      );
                    },
                    child: Text(
                      targetLine.episodes[epIndex].name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _playNextEpisode() {
    if (!_hasNextEpisode) return;
    unawaited(
      _switchSelection(
        lineIndex: _selectedLineIndex,
        episodeIndex: _selectedEpisodeIndex + 1,
      ),
    );
  }

  String get _activeMediaKey => '$_selectedLineIndex:$_selectedEpisodeIndex';

  void _recordPlaybackProgress(
    String mediaKey,
    Duration position,
    Duration duration,
  ) {
    if (mediaKey != _activeMediaKey) return;
    _resumePosition = position;
    if (duration > Duration.zero) {
      _lastDuration = duration;
    }
    _saveHistoryRecord(position: position, duration: duration);
  }

  void _onPlaybackCompleted() {
    if (_hasNextEpisode && mounted) {
      _playNextEpisode();
    }
  }

  void _saveHistoryRecord({
    required Duration position,
    required Duration duration,
  }) {
    final helper = _safeHistoryHelper();
    final detail = _detail;
    if (helper == null || detail == null || widget.videoId.trim().isEmpty) {
      return;
    }
    final episode = _currentEpisode;
    final lineName =
        (_selectedLineIndex >= 0 && _selectedLineIndex < _lines.length)
        ? _lines[_selectedLineIndex].name
        : '';
    helper.upsert(
      VideoHistoryRecord(
        sourceKey: _sourceType.key,
        videoId: widget.videoId,
        title: detail.title.isNotEmpty ? detail.title : widget.initialTitle,
        coverUrl: detail.coverUrl,
        lineIndex: _selectedLineIndex,
        episodeIndex: _selectedEpisodeIndex,
        episodeName:
            (episode != null && episode.hasExplicitName) ? episode.name : '',
        lineName: lineName,
        episodeUrl: episode?.url ?? '',
        episodeNameExplicit: episode?.hasExplicitName,
        positionMs: position.inMilliseconds,
        durationMs: duration.inMilliseconds,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  @override
  void didUpdateWidget(covariant VideoPlayerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.videoId == widget.videoId &&
        oldWidget.videoType == widget.videoType &&
        oldWidget.sourceKey == widget.sourceKey &&
        oldWidget.initialLineIndex == widget.initialLineIndex &&
        oldWidget.initialEpisodeIndex == widget.initialEpisodeIndex) {
      return;
    }
    if (_isFullscreen) {
      unawaited(_queueFullscreenState(false, rollbackOnError: false));
    }
    _failedSources.clear();
    _retriedSignatureRefresh = false;
    _detail = null;
    _error = null;
    _extractedSource = null;
    _directFallbackSource = null;
    _acceptedExtractionSources.clear();
    _pendingExtractionSession = null;
    _queuedExtractionSource = null;
    _activeExtractedSource = null;
    _qualityVariants = const <HlsVariant>[];
    _selectedQualityUri = null;
    _qualityMasterUri = null;
    _selectedLineIndex = 0;
    _selectedEpisodeIndex = 0;
    _resumePosition = Duration.zero;
    _lastDuration = Duration.zero;
    _approvedDirectSource = null;
    _isFullscreen = false;
    _useWebView = false;
    _webFailed = false;
    _loading = true;
    _load();
  }

  @override
  void dispose() {
    unawaited(_queueFullscreenState(false, rollbackOnError: false));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final detail = _detail;
    final baseTitle = detail?.title.isNotEmpty == true
        ? detail!.title
        : widget.initialTitle;
    final currentEp = _currentEpisode;
    final fullPlayerTitle =
        currentEp != null && _currentLineEpisodes.length > 1
            ? '$baseTitle · ${currentEp.name}'
            : baseTitle;
    final semantic = context.semanticColors;

    return PopScope(
      canPop: !_isFullscreen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _isFullscreen) {
          unawaited(_toggleFullscreen());
        }
      },
      child: Scaffold(
        backgroundColor: semantic.readerCanvas,
      appBar: _isFullscreen
          ? null
          : AppBar(
              title: Text(baseTitle.isEmpty ? '影视播放' : baseTitle),
              backgroundColor: semantic.readerCanvas,
              foregroundColor: semantic.readerControlForeground,
            ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _isFullscreen
          ? SizedBox.expand(child: _buildPlayer(fullPlayerTitle))
          : Column(
              children: <Widget>[
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height * 0.42,
                  ),
                  child: AspectRatio(
                    aspectRatio: 16 / 9,
                    child: _buildPlayer(fullPlayerTitle),
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.only(
                      bottom: bottomContentInset(context, spacing: AppSpacing.md),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        if (_qualityVariants.length >= 2)
                          _buildQualitySelector(),
                        if (detail != null)
                          VideoEpisodePanel(
                            lines: detail.lines,
                            selectedLineIndex: _selectedLineIndex,
                            selectedEpisodeIndex: _selectedEpisodeIndex,
                            onSelectLine: (index) => _switchLine(index),
                            onSelectEpisode: (index) => _switchSelection(
                              lineIndex: _selectedLineIndex,
                              episodeIndex: index,
                            ),
                          ),
                        if (_error != null)
                          Padding(
                            padding: const EdgeInsets.all(AppSpacing.md),
                            child: Text(
                              _error!,
                              style: TextStyle(
                                color: semantic.readerControlForeground,
                              ),
                            ),
                          ),
                        if (detail != null &&
                            (detail.remarks.isNotEmpty ||
                                detail.year.isNotEmpty ||
                                detail.area.isNotEmpty ||
                                detail.description.isNotEmpty ||
                                detail.tags.isNotEmpty))
                          _buildDetailMetadata(
                            detail,
                            semantic.readerControlForeground,
                          ),
                        Center(
                          child: TextButton.icon(
                            style: TextButton.styleFrom(
                              foregroundColor: semantic.readerControlForeground
                                  .withValues(alpha: 0.78),
                              minimumSize: const Size(0, 44),
                            ),
                            onPressed: _openExternal,
                            icon: const Icon(Icons.open_in_new, size: 17),
                            label: const Text('浏览器打开'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
      ),
    );
  }

  Widget _buildDetailMetadata(
    UnifiedVideoDetail detail,
    Color foreground,
  ) {
    final metaParts = <String>[
      if (detail.remarks.isNotEmpty) detail.remarks,
      if (detail.year.isNotEmpty && detail.year != '0') detail.year,
      if (detail.area.isNotEmpty) detail.area,
      if (detail.lang.isNotEmpty) detail.lang,
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.md,
        AppSpacing.xs,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (metaParts.isNotEmpty)
            Text(
              metaParts.join(' · '),
              style: TextStyle(
                color: foreground.withValues(alpha: 0.72),
                fontSize: 12,
              ),
            ),
          if (detail.tags.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: detail.tags
                    .take(10)
                    .map(
                      (tag) => Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: foreground.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          tag,
                          style: TextStyle(
                            color: foreground.withValues(alpha: 0.85),
                            fontSize: 11,
                          ),
                        ),
                      ),
                    )
                    .toList(growable: false),
              ),
            ),
          if (detail.description.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                detail.description,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: foreground.withValues(alpha: 0.78),
                  fontSize: 12.5,
                  height: 1.45,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildQualitySelector() {
    final selectedLabel = _currentQualityLabel;
    final foreground = context.semanticColors.readerControlForeground;
    return Align(
      alignment: Alignment.centerRight,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.xs,
          AppSpacing.md,
          0,
        ),
        child: PopupMenuButton<String>(
          tooltip: '选择清晰度',
          onSelected: (value) {
            HapticFeedback.selectionClick();
            _selectQuality(value);
          },
          itemBuilder: (context) => <PopupMenuEntry<String>>[
            const PopupMenuItem<String>(value: '', child: Text('自动')),
            ..._qualityVariants.map(
              (variant) => PopupMenuItem<String>(
                value: variant.uri.toString(),
                child: Text(variant.label),
              ),
            ),
          ],
          child: Container(
            constraints: const BoxConstraints(minHeight: 36),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: foreground.withValues(alpha: 0.12),
              borderRadius: AppRadius.pill(36),
              border: Border.all(
                color: foreground.withValues(alpha: 0.18),
                width: 0.8,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  '清晰度：$selectedLabel',
                  style: TextStyle(
                    color: foreground,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(width: 2),
                Icon(
                  Icons.arrow_drop_down_rounded,
                  size: 18,
                  color: foreground.withValues(alpha: 0.85),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showQualitySheet() {
    if (_qualityVariants.length < 2) return;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.surfaceColor,
      showDragHandle: true,
      builder: (sheetContext) {
        final primary = sheetContext.colorScheme.primary;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              ListTile(
                title: const Text('自动'),
                trailing: _selectedQualityUri == null
                    ? Icon(Icons.check_rounded, color: primary)
                    : null,
                onTap: () {
                  HapticFeedback.selectionClick();
                  Navigator.of(sheetContext).pop();
                  _selectQuality('');
                },
              ),
              ..._qualityVariants.map(
                (variant) => ListTile(
                  title: Text(variant.label),
                  trailing: _selectedQualityUri == variant.uri
                      ? Icon(Icons.check_rounded, color: primary)
                      : null,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    Navigator.of(sheetContext).pop();
                    _selectQuality(variant.uri.toString());
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _showLinesSheet() {
    if (_lines.length <= 1) return;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.surfaceColor,
      showDragHandle: true,
      builder: (sheetContext) {
        final primary = sheetContext.colorScheme.primary;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: List<Widget>.generate(_lines.length, (index) {
              final line = _lines[index];
              return ListTile(
                title: Text(line.name),
                subtitle: Text('共 ${line.episodes.length} 集'),
                trailing: index == _selectedLineIndex
                    ? Icon(Icons.check_rounded, color: primary)
                    : null,
                onTap: () {
                  HapticFeedback.selectionClick();
                  Navigator.of(sheetContext).pop();
                  _switchLine(index);
                },
              );
            }),
          ),
        );
      },
    );
  }

  void _showEpisodesSheet() {
    final episodes = _currentLineEpisodes;
    if (episodes.length <= 1) return;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.surfaceColor,
      showDragHandle: true,
      builder: (sheetContext) {
        final scheme = sheetContext.colorScheme;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              0,
              AppSpacing.md,
              AppSpacing.md,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '选集（共 ${episodes.length} 集）',
                  style: Theme.of(sheetContext).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 340),
                  child: GridView.builder(
                    shrinkWrap: true,
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          crossAxisSpacing: 8,
                          mainAxisSpacing: 8,
                          childAspectRatio: 2.5,
                        ),
                    itemCount: episodes.length,
                    itemBuilder: (_, index) {
                      final selected = index == _selectedEpisodeIndex;
                      return OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          backgroundColor: selected
                              ? scheme.primaryContainer
                              : null,
                          foregroundColor: selected
                              ? scheme.onPrimaryContainer
                              : sheetContext.primaryTextColor,
                          side: BorderSide(
                            color: selected
                                ? scheme.primary
                                : sheetContext.borderColor,
                            width: selected ? 1.2 : 0.8,
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        onPressed: () {
                          HapticFeedback.selectionClick();
                          Navigator.of(sheetContext).pop();
                          _switchSelection(
                            lineIndex: _selectedLineIndex,
                            episodeIndex: index,
                          );
                        },
                        child: Text(
                          episodes[index].name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: selected
                                ? FontWeight.w700
                                : FontWeight.w400,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _toggleFullscreen() async {
    final next = !_isFullscreen;
    if (!mounted) return;
    setState(() => _isFullscreen = next);
    await _queueFullscreenState(next);
  }

  Future<void> _queueFullscreenState(
    bool fullscreen, {
    bool rollbackOnError = true,
  }) {
    final generation = ++_fullscreenGeneration;
    final restoreOrientations = widget.restoreOrientations;
    _fullscreenTransition = _fullscreenTransition.catchError((_) {}).then((
      _,
    ) async {
      if (generation != _fullscreenGeneration) return;
      try {
        await applyVideoFullscreenState(
          fullscreen: fullscreen,
          restoreOrientations: restoreOrientations,
        );
      } catch (error, stackTrace) {
        Log.e(
          'Video fullscreen transition failed',
          error: error.runtimeType,
          stackTrace: stackTrace,
        );
        if (rollbackOnError &&
            mounted &&
            generation == _fullscreenGeneration &&
            _isFullscreen == fullscreen) {
          setState(() => _isFullscreen = !fullscreen);
        }
      }
    });
    return _fullscreenTransition;
  }

  Widget _buildPlayer(String title) {
    final direct = _directSource;
    if (!_useWebView && direct.isNotEmpty && _approvedDirectSource == direct) {
      final source = direct;
      final session = _loadGeneration;
      final playbackSession = _playbackGeneration;
      void onFailure() =>
          _onNativeFailureForSource(source, session, playbackSession);
      final builder = widget.directPlayerBuilder;
      if (builder != null) {
        return builder(context, source, onFailure);
      }
      final mkBuilder = widget.mediaKitBuilder;
      if (mkBuilder != null) {
        return KeyedSubtree(
          key: _playerWidgetKey,
          child: mkBuilder(
            context,
            source,
            _activeMediaKey,
            _resumePosition,
            _recordPlaybackProgress,
            _toggleFullscreen,
            onFailure,
          ),
        );
      }
      return MediaKitVideoPlayer(
        key: _playerWidgetKey,
        mediaKey: _activeMediaKey,
        source: source,
        httpHeaders: _sourceType == VideoSourceType.jm && _fullUrl.isNotEmpty
            ? <String, String>{'Referer': _fullUrl}
            : const <String, String>{},
        title: title,
        initialPosition: _resumePosition,
        isFullscreen: _isFullscreen,
        onToggleFullscreen: _toggleFullscreen,
        onNextEpisode: _hasNextEpisode ? _playNextEpisode : null,
        qualityLabel: _qualityVariants.length >= 2 ? _currentQualityLabel : null,
        onOpenQuality: _qualityVariants.length >= 2 ? _showQualitySheet : null,
        onOpenLines: _lines.length > 1 ? _showLinesSheet : null,
        onOpenEpisodes:
            _currentLineEpisodes.length > 1 ? _showEpisodesSheet : null,
        onProgress: _recordPlaybackProgress,
        onCompleted: _onPlaybackCompleted,
        onFailure: onFailure,
      );
    }
    final directFallback = _directFallbackSource;
    if (_useWebView && directFallback != null && directFallback.isNotEmpty) {
      final builder = widget.directHlsWebViewBuilder;
      if (builder != null) {
        return builder(context, directFallback, _onDirectWebFailure);
      }
      if (widget.webViewBuilder == null) {
        return DirectHlsVideoWebView(
          key: videoWebViewKey('direct:${directFallback.hashCode}'),
          source: directFallback,
          onFailure: _onDirectWebFailure,
        );
      }
    }
    if (_webFailed || _sourceType == VideoSourceType.picacg) {
      final semantic = context.semanticColors;
      return ColoredBox(
        color: semantic.readerCanvas,
        child: Center(
          child: Text(
            _sourceType == VideoSourceType.picacg
                ? (_error ?? '暂无可播放的线路，请切换其他线路或用浏览器打开')
                : '网页播放失败，请使用浏览器打开',
            style: TextStyle(color: semantic.readerControlForeground),
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    final session = _loadGeneration;
    void onExtracted(String source) => _onExtractedForSession(source, session);
    final builder = widget.webViewBuilder;
    if (builder != null) return builder(context, _fullUrl, onExtracted);
    return ExtractingVideoWebView(
      key: videoWebViewKey(_fullUrl),
      url: _fullUrl,
      onExtracted: onExtracted,
      onFailure: _onWebFailure,
    );
  }

  static bool _hasSignedPlaybackParams(String url) {
    final query = Uri.tryParse(url)?.queryParameters;
    return query != null &&
        (query.containsKey('st') || query.containsKey('e'));
  }

  void _onNativeFailureForSource(
    String failed,
    int session,
    int playbackSession,
  ) {
    if (!mounted ||
        session != _loadGeneration ||
        playbackSession != _playbackGeneration ||
        failed != _directSource) {
      return;
    }
    if (failed.isNotEmpty) _failedSources.add(failed);
    Log.w(
      'Video native fallback',
      error: 'stage=native_failed src=${_describeRemoteUri(failed)}',
    );
    if (_activeExtractedSource == failed) _activeExtractedSource = null;

    if (_sourceType == VideoSourceType.picacg) {
      unawaited(
        _tryFallbackPicacgLine(failed, session, playbackSession),
      );
      return;
    }

    if (!_retriedSignatureRefresh &&
        _extractedSource == null &&
        _hasSignedPlaybackParams(failed)) {
      _retriedSignatureRefresh = true;
      unawaited(_refreshExpiredVideoSignature(failed, session));
      return;
    }
    setState(() {
      _approvedDirectSource = null;
      _directFallbackSource = failed.isEmpty ? null : failed;
      _useWebView = true;
    });
    _processQueuedExtraction(session);
  }

  Future<void> _tryFallbackPicacgLine(
    String failed,
    int session,
    int playbackSession,
  ) async {
    final currentEpisode = _currentEpisode;
    final currentName = currentEpisode?.name ?? '';
    final currentHasExplicitName = currentEpisode?.hasExplicitName ?? false;
    for (var i = 0; i < _lines.length; i++) {
      if (i == _selectedLineIndex) continue;
      final eps = _lines[i].episodes;
      final targetIdx = matchFallbackEpisodeIndex(
        eps,
        currentIndex: _selectedEpisodeIndex,
        currentName: currentName,
        currentHasExplicitName: currentHasExplicitName,
      );
      if (targetIdx == null) continue;
      final candidateRaw = eps[targetIdx].url;
      if (candidateRaw.isEmpty || _failedSources.contains(candidateRaw)) {
        continue;
      }
      final candidateUri = safeRemoteHttpUri(candidateRaw);
      if (candidateUri == null ||
          _failedSources.contains(candidateUri.toString())) {
        _failedSources.add(candidateRaw);
        continue;
      }
      final allowed = await _isRemoteUriAllowed(candidateUri);
      if (!mounted ||
          session != _loadGeneration ||
          playbackSession != _playbackGeneration) {
        return;
      }
      if (!allowed) {
        _failedSources
          ..add(candidateRaw)
          ..add(candidateUri.toString());
        continue;
      }
      final preservedPosition = _resumePosition;
      final preservedDuration = _lastDuration;
      final nextPlaybackGen = ++_playbackGeneration;
      setState(() {
        _selectedLineIndex = i;
        _selectedEpisodeIndex = targetIdx;
        _resumePosition = preservedPosition;
        _lastDuration = preservedDuration;
        _approvedDirectSource = candidateUri.toString();
        _qualityVariants = const <HlsVariant>[];
        _selectedQualityUri = null;
        _qualityMasterUri = null;
        _directFallbackSource = null;
        _useWebView = false;
        _webFailed = false;
        _error = null;
      });
      _saveHistoryRecord(
        position: preservedPosition,
        duration: preservedDuration,
      );
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('当前线路播放失败，已切换至 ${_lines[i].name}')),
        );
      unawaited(
        _discoverHlsQualities(candidateUri, session, nextPlaybackGen),
      );
      return;
    }
    if (!mounted ||
        session != _loadGeneration ||
        playbackSession != _playbackGeneration) {
      return;
    }
    setState(() {
      _approvedDirectSource = null;
      _directFallbackSource = failed.isEmpty ? null : failed;
      _useWebView = failed.isNotEmpty;
    });
  }

  Future<void> _refreshExpiredVideoSignature(String failed, int session) async {
    Log.i(
      'Video detail signature refresh',
      'id=${widget.videoId} stage=hls_signature_refresh',
    );
    try {
      final result = await _fetchDetail(widget.videoId);
      if (!mounted || session != _loadGeneration) return;
      if (!result.error) {
        final episode = result.data
            .resolveEpisode(
              lineIndex: _selectedLineIndex,
              episodeIndex: _selectedEpisodeIndex,
            )
            .episode;
        final pageUrl = resolveJmVideoPageUrl(
          widget.videoId,
          fullUrl: result.data.fullUrl,
          backlink: result.data.backlink,
          initialBacklink: widget.initialBacklink,
        );
        final refreshed = safeRemoteHttpUri(
          episode?.url ?? '',
          base: Uri.parse(pageUrl),
        );
        final refreshedStr = refreshed?.toString() ?? '';
        if (refreshed != null &&
            refreshedStr.isNotEmpty &&
            !_failedSources.contains(refreshedStr) &&
            await _isRemoteUriAllowed(refreshed) &&
            mounted &&
            session == _loadGeneration) {
          Log.i(
            'Video detail signature refreshed',
            'id=${widget.videoId} src=${_describeRemoteUri(refreshedStr)}',
          );
          setState(() {
            _error = null;
            _detail = result.data;
            _approvedDirectSource = refreshedStr;
            _qualityVariants = const <HlsVariant>[];
            _selectedQualityUri = null;
            _qualityMasterUri = null;
            _useWebView = false;
          });
          unawaited(
            _discoverHlsQualities(refreshed, session, _playbackGeneration),
          );
          return;
        }
      }
    } catch (error, stackTrace) {
      Log.w(
        'Video detail signature refresh failed',
        error: error,
        stackTrace: stackTrace,
      );
    }
    if (!mounted || session != _loadGeneration) return;
    setState(() {
      _approvedDirectSource = null;
      _directFallbackSource = failed.isEmpty ? null : failed;
      _useWebView = true;
    });
    _processQueuedExtraction(session);
  }

  void _processQueuedExtraction(int session) {
    final queued = _queuedExtractionSource;
    _queuedExtractionSource = null;
    if (queued != null && mounted && session == _loadGeneration) {
      scheduleMicrotask(() => _onExtractedForSession(queued, session));
    }
  }

  Future<void> _onExtractedForSession(String source, int session) async {
    final valid = safeRemoteHttpUri(source, base: Uri.parse(_fullUrl));
    if (valid == null ||
        _failedSources.contains(valid.toString()) ||
        _acceptedExtractionSources.contains(valid.toString()) ||
        !mounted ||
        session != _loadGeneration) {
      return;
    }
    if (_pendingExtractionSession == session ||
        _activeExtractedSource != null) {
      _queuedExtractionSource = valid.toString();
      return;
    }

    _pendingExtractionSession = session;
    try {
      if (!await _isRemoteUriAllowed(valid) ||
          !mounted ||
          session != _loadGeneration ||
          _failedSources.contains(valid.toString()) ||
          _acceptedExtractionSources.contains(valid.toString()) ||
          _activeExtractedSource != null) {
        return;
      }
      Log.i('Video source accepted', _describeRemoteUri(valid.toString()));
      _acceptedExtractionSources.add(valid.toString());
      _activeExtractedSource = valid.toString();
      setState(() {
        _extractedSource = valid.toString();
        _approvedDirectSource = valid.toString();
        _directFallbackSource = null;
        _qualityVariants = const <HlsVariant>[];
        _selectedQualityUri = null;
        _qualityMasterUri = null;
        _useWebView = false;
        _webFailed = false;
      });
      unawaited(_discoverHlsQualities(valid, session, _playbackGeneration));
    } finally {
      if (_pendingExtractionSession == session) {
        _pendingExtractionSession = null;
      }
      if (_activeExtractedSource == null) _processQueuedExtraction(session);
    }
  }

  void _onWebFailure() {
    Log.w('Video WebView fallback failed', error: 'id=${widget.videoId}');
    if (mounted) setState(() => _webFailed = true);
  }

  void _onDirectWebFailure() {
    final source = _directFallbackSource;
    Log.w(
      'Video direct HLS fallback failed',
      error: source == null ? 'missing-source' : _describeRemoteUri(source),
    );
    if (mounted) {
      setState(() {
        _directFallbackSource = null;
        _webFailed = _sourceType == VideoSourceType.picacg;
      });
    }
  }

  Future<void> _openExternal() async {
    final targetUrl = _fullUrl;
    final uri = targetUrl.isEmpty ? null : safeRemoteHttpUri(targetUrl);
    if (uri == null || !await _isRemoteUriAllowed(uri)) {
      _showLaunchError();
      return;
    }
    try {
      final launcher =
          widget.externalLauncher ??
          (target) => launchUrl(target, mode: LaunchMode.externalApplication);
      if (!await launcher(uri)) _showLaunchError();
    } catch (_) {
      _showLaunchError();
    }
  }

  void _showLaunchError() {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('无法打开外部浏览器')));
  }
}

VideoViewType nativeVideoViewType(TargetPlatform platform) {
  if (platform == TargetPlatform.iOS || platform == TargetPlatform.macOS) {
    return VideoViewType.platformView;
  }
  return VideoViewType.textureView;
}

VideoPlayerController createNativeVideoController(
  String source, {
  TargetPlatform? platform,
}) {
  final target = platform ?? defaultTargetPlatform;
  return VideoPlayerController.networkUrl(
    Uri.parse(source),
    viewType: nativeVideoViewType(target),
  );
}

String describeNativeVideoState(
  VideoPlayerValue value, {
  required VideoViewType viewType,
  required String source,
}) {
  final size = value.size;
  return 'source=${_describeRemoteUri(source)} '
      'view=${viewType.name} size=${size.width}x${size.height} '
      'aspect=${value.aspectRatio} '
      'duration=${value.duration.inMilliseconds}ms '
      'playing=${value.isPlaying} buffering=${value.isBuffering}';
}

bool isNativeVideoRenderable(VideoPlayerValue value) {
  final size = value.size;
  return value.isInitialized &&
      !value.hasError &&
      size.width > 0 &&
      size.height > 0 &&
      value.aspectRatio > 0;
}

Duration clampVideoPosition(Duration position, Duration duration) {
  if (position <= Duration.zero) return Duration.zero;
  if (duration <= Duration.zero || position <= duration) return position;
  return duration;
}

class NativeVideoPlayer extends StatefulWidget {
  const NativeVideoPlayer({
    super.key,
    required this.source,
    required this.onFailure,
    this.isFullscreen = false,
    this.onToggleFullscreen,
  });

  final String source;
  final VoidCallback onFailure;
  final bool isFullscreen;
  final VoidCallback? onToggleFullscreen;

  @override
  State<NativeVideoPlayer> createState() => _NativeVideoPlayerState();
}

class _NativeVideoPlayerState extends State<NativeVideoPlayer> {
  late VideoPlayerController _controller;
  int _controllerGeneration = 0;
  bool _ready = false;
  bool _reportedError = false;

  @override
  void initState() {
    super.initState();
    _controller = createNativeVideoController(widget.source)
      ..addListener(_onControllerChanged);
    _startInitialization();
  }

  void _startInitialization({
    Duration? resumePosition,
    bool shouldPlay = true,
  }) {
    final controller = _controller;
    final generation = ++_controllerGeneration;
    _initialize(
      controller,
      generation,
      resumePosition: resumePosition,
      shouldPlay: shouldPlay,
    );
  }

  Future<void> _initialize(
    VideoPlayerController controller,
    int generation, {
    Duration? resumePosition,
    required bool shouldPlay,
  }) async {
    try {
      await controller.initialize();
      if (!mounted ||
          !isCurrentGenerationResource(
            controller,
            _controller,
            generation,
            _controllerGeneration,
          )) {
        return;
      }
      Log.i(
        'Video native initialized',
        describeNativeVideoState(
          controller.value,
          viewType: controller.viewType,
          source: widget.source,
        ),
      );
      if (!isNativeVideoRenderable(controller.value)) {
        Log.w(
          'Video native media is not renderable',
          error: describeNativeVideoState(
            controller.value,
            viewType: controller.viewType,
            source: widget.source,
          ),
        );
        _reportFailure();
        return;
      }
      if (resumePosition != null && resumePosition > Duration.zero) {
        await controller.seekTo(
          clampVideoPosition(resumePosition, controller.value.duration),
        );
      }
      if (shouldPlay) await controller.play();
      Log.i('Video native ready', _describeRemoteUri(widget.source));
      if (mounted &&
          isCurrentGenerationResource(
            controller,
            _controller,
            generation,
            _controllerGeneration,
          )) {
        setState(() => _ready = true);
      }
    } catch (error, stackTrace) {
      if (mounted &&
          isCurrentGenerationResource(
            controller,
            _controller,
            generation,
            _controllerGeneration,
          )) {
        Log.e(
          'Video native initialization failed',
          error: '${_describeRemoteUri(widget.source)} $error',
          stackTrace: stackTrace,
        );
        _reportFailure();
      }
    }
  }

  void _onControllerChanged() {
    if (!mounted) return;
    if (_controller.value.hasError) {
      Log.e(
        'Video native controller error',
        error:
            '${_describeRemoteUri(widget.source)} ${_controller.value.errorDescription}',
      );
      _reportFailure();
    }
    if (_ready) setState(() {});
  }

  void _reportFailure() {
    if (_reportedError || !mounted) return;
    _reportedError = true;
    widget.onFailure();
  }

  @override
  void didUpdateWidget(covariant NativeVideoPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source == widget.source) return;
    final resumePosition = _controller.value.position;
    final shouldPlay = _controller.value.isPlaying;
    _controller
      ..removeListener(_onControllerChanged)
      ..dispose();
    _ready = false;
    _reportedError = false;
    _controller = createNativeVideoController(widget.source)
      ..addListener(_onControllerChanged);
    _startInitialization(
      resumePosition: resumePosition,
      shouldPlay: shouldPlay,
    );
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_onControllerChanged)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) return const Center(child: CircularProgressIndicator());
    final foreground = context.semanticColors.readerControlForeground;
    return Column(
      children: <Widget>[
        Expanded(
          child: Center(
            child: AspectRatio(
              aspectRatio: _controller.value.aspectRatio,
              child: VideoPlayer(_controller),
            ),
          ),
        ),
        Row(
          children: <Widget>[
            IconButton(
              color: foreground,
              onPressed: () {
                _controller.value.isPlaying
                    ? _controller.pause()
                    : _controller.play();
              },
              icon: Icon(
                _controller.value.isPlaying ? Icons.pause : Icons.play_arrow,
              ),
            ),
            Expanded(
              child: VideoProgressIndicator(
                _controller,
                allowScrubbing: true,
                colors: VideoProgressColors(
                  playedColor: Theme.of(context).colorScheme.primary,
                  bufferedColor: Theme.of(context).colorScheme.secondary,
                  backgroundColor: Theme.of(
                    context,
                  ).colorScheme.surfaceContainerHighest,
                ),
              ),
            ),
            IconButton(
              color: foreground,
              tooltip: widget.isFullscreen ? '退出全屏' : '全屏',
              onPressed: widget.onToggleFullscreen,
              icon: Icon(
                widget.isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

String buildDirectHlsVideoHtml(String source) {
  final encodedSource = base64Encode(utf8.encode(source));
  return '''<!doctype html>
<html>
<head>
  <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
  <style>
    html,body { margin:0; width:100%; height:100%; background:#000; overflow:hidden; }
    video { width:100%; height:100%; object-fit:contain; background:#000; }
  </style>
</head>
<body>
  <video id="player" controls autoplay playsinline preload="metadata"></video>
  <script>
    (() => {
      const player = document.getElementById('player');
      const send = (event, detail = '') => {
        try {
          VideoBridge.postMessage(JSON.stringify({
            type: 'direct_hls', event, detail: String(detail).slice(0, 64)
          }));
        } catch (_) {}
      };
      ['loadedmetadata','canplay','playing','waiting','stalled'].forEach(event => {
        player.addEventListener(event, () => send(event, player.readyState));
      });
      player.addEventListener('error', () => send('error', player.error ? player.error.code : 0));
      player.src = atob('$encodedSource');
      player.load();
      const promise = player.play();
      if (promise && promise.catch) promise.catch(() => send('autoplay-blocked'));
    })();
  </script>
</body>
</html>''';
}

bool isDirectHlsReadyEvent(String event) =>
    const <String>{'loadedmetadata', 'canplay', 'playing'}.contains(event);

class VideoLoadingSurface extends StatelessWidget {
  const VideoLoadingSurface({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final semantic = context.semanticColors;
    final foreground = semantic.readerControlForeground;
    return ColoredBox(
      color: semantic.readerCanvas,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            CircularProgressIndicator(color: foreground),
            const SizedBox(height: 12),
            Text(
              message,
              style: TextStyle(color: foreground.withValues(alpha: 0.72)),
            ),
          ],
        ),
      ),
    );
  }
}

class DirectHlsVideoWebView extends StatefulWidget {
  const DirectHlsVideoWebView({
    super.key,
    required this.source,
    required this.onFailure,
  });

  final String source;
  final VoidCallback onFailure;

  @override
  State<DirectHlsVideoWebView> createState() => _DirectHlsVideoWebViewState();
}

class _DirectHlsVideoWebViewState extends State<DirectHlsVideoWebView> {
  WebViewController? _controller;
  bool _failed = false;
  bool _ready = false;
  Timer? _startupTimeout;

  @override
  void initState() {
    super.initState();
    _startupTimeout = Timer(
      const Duration(seconds: 15),
      () => _fail('startup timeout'),
    );
    final source = safeRemoteHttpUri(widget.source);
    if (source == null) {
      scheduleMicrotask(() => _fail('invalid source'));
      return;
    }
    final controller = WebViewController.fromPlatformCreationParams(
      videoWebViewCreationParams(
        useWebKit: WebViewPlatform.instance is WebKitWebViewPlatform,
      ),
    );
    if (controller.platform is AndroidWebViewController) {
      unawaited(
        (controller.platform as AndroidWebViewController)
            .setMediaPlaybackRequiresUserGesture(false),
      );
    }
    _controller = controller
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel(
        'VideoBridge',
        onMessageReceived: (message) {
          if (_failed) return;
          try {
            final decoded = jsonDecode(message.message);
            if (decoded is! Map || decoded['type'] != 'direct_hls') return;
            final event = decoded['event']?.toString() ?? 'unknown';
            final detail = decoded['detail']?.toString() ?? '';
            if (!const <String>{
              'loadedmetadata',
              'canplay',
              'playing',
              'waiting',
              'stalled',
              'error',
              'autoplay-blocked',
            }.contains(event)) {
              return;
            }
            Log.i(
              'Video direct HLS event',
              'event=$event detail=${detail.substring(0, detail.length.clamp(0, 64))}',
            );
            if (isDirectHlsReadyEvent(event)) {
              _startupTimeout?.cancel();
              if (mounted) setState(() => _ready = true);
            }
            if (event == 'error') _fail('media error $detail');
          } catch (_) {
            _fail('invalid bridge message');
          }
        },
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) => request.url == 'about:blank'
              ? NavigationDecision.navigate
              : NavigationDecision.prevent,
          onWebResourceError: (error) {
            if (shouldFailWebViewForResourceError(error)) {
              _fail('resource ${error.errorCode}');
            }
          },
        ),
      );
    Log.i('Video direct HLS load', _describeRemoteUri(source.toString()));
    unawaited(_loadHtml(controller, source));
  }

  Future<void> _loadHtml(WebViewController controller, Uri source) async {
    try {
      await controller.loadHtmlString(
        buildDirectHlsVideoHtml(source.toString()),
        baseUrl: 'https://18comic.vip/',
      );
    } catch (error, stackTrace) {
      Log.e(
        'Video direct HLS document failed',
        error: error.runtimeType,
        stackTrace: stackTrace,
      );
      _fail('document load failed');
    }
  }

  void _fail(String reason) {
    if (_failed || !mounted) return;
    _failed = true;
    _startupTimeout?.cancel();
    Log.w('Video direct HLS failed', error: reason);
    widget.onFailure();
  }

  @override
  void dispose() {
    _startupTimeout?.cancel();
    Log.i('Video direct HLS dispose');
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return controller == null
        ? const VideoLoadingSurface(message: '正在初始化视频')
        : Stack(
            fit: StackFit.expand,
            children: <Widget>[
              WebViewWidget(controller: controller),
              if (!_ready)
                const IgnorePointer(
                  child: VideoLoadingSurface(message: '正在加载视频'),
                ),
            ],
          );
  }
}

const videoExtractionJavaScript = r'''
(() => {
  if (window.__joyComicVideoExtractorInstalled) return;
  window.__joyComicVideoExtractorInstalled = true;
  const bridgeToken = __JOY_BRIDGE_NONCE__;
  const seen = new Set();
  const send = src => {
    if (!src || seen.has(src)) return;
    seen.add(src);
    try {
      VideoBridge.postMessage(
        JSON.stringify({type:'video_src',src,token:bridgeToken})
      );
    } catch (_) {}
  };
  const read = value => {
    if (!value || typeof value !== 'object') return;
    [
      value.video_src,
      value.video && value.video.video_src,
      value.data && value.data.video_src,
      value.data && value.data.video && value.data.video.video_src,
    ].forEach(send);
  };
  const inspect = () => {
    const video = document.querySelector('video');
    send(video && (video.currentSrc || video.src));
    document.querySelectorAll('source').forEach(source => send(source.src));
  };
  const originalFetch = window.fetch;
  if (typeof originalFetch === 'function') {
    window.fetch = async (...args) => {
      const response = await originalFetch(...args);
      response.clone().text().then(text => {
        try { read(JSON.parse(text)); } catch (_) {}
      });
      return response;
    };
  }
  const observer = new MutationObserver(inspect);
  observer.observe(document.documentElement || document, {
    childList: true,
    subtree: true,
    attributes: true,
    attributeFilter: ['src'],
  });
  const interval = window.setInterval(inspect, 500);
  window.setTimeout(() => {
    window.clearInterval(interval);
    observer.disconnect();
  }, 9000);
  inspect();
})();
''';

class ExtractingVideoWebView extends StatefulWidget {
  const ExtractingVideoWebView({
    super.key,
    required this.url,
    required this.onExtracted,
    required this.onFailure,
  });

  final String url;
  final ValueChanged<String> onExtracted;
  final VoidCallback onFailure;

  @override
  State<ExtractingVideoWebView> createState() => _ExtractingVideoWebViewState();
}

class _ExtractingVideoWebViewState extends State<ExtractingVideoWebView> {
  String _bridgeNonce = createVideoBridgeNonce();
  Uri? _currentPage;
  final NavigationApprovalTracker _navigationApprovals =
      NavigationApprovalTracker();
  final Set<String> _pendingHosts = <String>{};
  int _navigationGeneration = 0;
  WebViewController? _controller;
  Timer? _timeout;
  bool _completed = false;

  @override
  void initState() {
    super.initState();
    final initial = validatedHttpUri(widget.url);
    if (initial == null || !isTrustedJmPageUri(initial, initial: initial)) {
      scheduleMicrotask(_fail);
      return;
    }
    _currentPage = initial;
    final controller = WebViewController.fromPlatformCreationParams(
      videoWebViewCreationParams(
        useWebKit: WebViewPlatform.instance is WebKitWebViewPlatform,
      ),
    );
    if (controller.platform is AndroidWebViewController) {
      unawaited(
        (controller.platform as AndroidWebViewController)
            .setMediaPlaybackRequiresUserGesture(false),
      );
    }
    _controller = controller
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel(
        'VideoBridge',
        onMessageReceived: (message) {
          if (_completed) return;
          final currentPage = _currentPage;
          if (currentPage == null) return;
          final source = parseExtractedVideoMessage(
            message.message,
            pageUrl: currentPage.toString(),
            expectedNonce: _bridgeNonce,
          );
          if (source == null) {
            Log.w('Video WebView extraction rejected');
            return;
          }
          Log.i('Video WebView extracted', _describeRemoteUri(source));
          // Keep the timeout alive until the parent accepts this source. If
          // it is already known-bad, the parent can reject it and extraction
          // still gets a chance to find another source or time out.
          widget.onExtracted(source);
        },
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) async {
            if (!isMainFrameNavigation(request)) {
              final allowed = await shouldAllowVideoSubframeNavigation(request);
              if (!mounted || _completed) return NavigationDecision.prevent;
              if (!allowed) {
                Log.w(
                  'Video WebView subframe blocked',
                  error: _describeRemoteUri(request.url),
                );
              }
              return allowed
                  ? NavigationDecision.navigate
                  : NavigationDecision.prevent;
            }
            final uri = validatedHttpUri(request.url);
            if (uri == null || !isTrustedJmPageUri(uri, initial: initial)) {
              Log.w(
                'Video WebView navigation blocked',
                error: _describeRemoteUri(request.url),
              );
              return NavigationDecision.prevent;
            }
            final requestUrl = uri.toString();
            if (_navigationApprovals.consume(requestUrl)) {
              return NavigationDecision.navigate;
            }
            _verifyAndLoad(uri, initial);
            return NavigationDecision.prevent;
          },
          onPageStarted: (url) {
            Log.i('Video WebView page started', _describeRemoteUri(url));
            if (!_updateCurrentPage(url, initial, newNavigation: true)) return;
            _startTimeout();
            _installExtractionHooks();
          },
          onPageFinished: (url) {
            Log.i('Video WebView page finished', _describeRemoteUri(url));
            if (!_updateCurrentPage(url, initial)) return;
            _installExtractionHooks();
          },
          onWebResourceError: (error) {
            if (shouldFailWebViewForResourceError(error)) {
              _fail('resource ${error.errorCode}: ${error.description}');
            }
          },
        ),
      );
    Log.i('Video WebView load', _describeRemoteUri(initial.toString()));
    _loadInitialPage(initial);
  }

  Future<void> _loadInitialPage(Uri initial) async {
    final requestGeneration = _navigationApprovals.beginRequest();
    if (!await isJmPlaybackRemoteUriAllowed(initial) ||
        !mounted ||
        requestGeneration != _navigationApprovals.generation) {
      _fail('initial page DNS or lifecycle check failed');
      return;
    }
    final requestUrl = initial.toString();
    _navigationApprovals.approve(requestUrl, requestGeneration);
    _startTimeout();
    try {
      await _controller?.loadRequest(initial);
    } catch (error, stackTrace) {
      _navigationApprovals.revoke(requestUrl, requestGeneration);
      Log.e(
        'Video WebView initial request failed',
        error: error,
        stackTrace: stackTrace,
      );
      _fail('initial request exception');
    }
  }

  Future<void> _verifyAndLoad(Uri uri, Uri initial) async {
    final host = uri.host.toLowerCase();
    final requestGeneration = _navigationApprovals.beginRequest();
    if (!_pendingHosts.add('$host#$requestGeneration')) return;
    try {
      if (!await isJmPlaybackRemoteUriAllowed(uri) ||
          !mounted ||
          _completed ||
          requestGeneration != _navigationApprovals.generation ||
          !isTrustedJmPageUri(uri, initial: initial)) {
        return;
      }
      final requestUrl = uri.toString();
      _navigationApprovals.approve(requestUrl, requestGeneration);
      try {
        await _controller?.loadRequest(uri);
      } catch (error, stackTrace) {
        _navigationApprovals.revoke(requestUrl, requestGeneration);
        Log.e(
          'Video WebView redirect failed',
          error: error,
          stackTrace: stackTrace,
        );
        _fail('redirect request exception');
      }
    } finally {
      _pendingHosts.remove('$host#$requestGeneration');
    }
  }

  void _startTimeout() {
    _timeout?.cancel();
    _timeout = Timer(
      const Duration(seconds: 15),
      () => _fail('extraction timeout'),
    );
  }

  bool _updateCurrentPage(
    String rawUrl,
    Uri initial, {
    bool newNavigation = false,
  }) {
    final page = validatedHttpUri(rawUrl);
    if (page == null ||
        !isTrustedJmPageUri(page, initial: initial) ||
        !_navigationApprovals.isLoaded(page.toString())) {
      _fail('unapproved page callback');
      return false;
    }
    _currentPage = page;
    if (newNavigation) {
      _navigationGeneration++;
      _bridgeNonce = createVideoBridgeNonce();
    }
    return true;
  }

  Future<void> _installExtractionHooks() async {
    final controller = _controller;
    if (controller == null || _completed) return;
    final generation = _navigationGeneration;
    final nonce = _bridgeNonce;
    try {
      await controller.runJavaScript(
        videoExtractionJavaScript.replaceFirst(
          '__JOY_BRIDGE_NONCE__',
          jsonEncode(nonce),
        ),
      );
      if (!mounted || generation != _navigationGeneration) return;
    } catch (error, stackTrace) {
      Log.w(
        'Video WebView script injection deferred',
        error: error,
        stackTrace: stackTrace,
      );
      // The page may not have a JavaScript context yet. The page-finished
      // callback retries, and the bounded timeout remains the final fallback.
    }
  }

  void _fail([String reason = 'unknown']) {
    if (_completed || !mounted) return;
    _completed = true;
    _timeout?.cancel();
    Log.w('Video WebView failed', error: reason);
    widget.onFailure();
  }

  @override
  void dispose() {
    _completed = true;
    _timeout?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) {
      return const VideoLoadingSurface(message: '正在初始化播放页');
    }
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        WebViewWidget(controller: controller),
        const IgnorePointer(child: VideoLoadingSurface(message: '正在获取视频地址')),
      ],
    );
  }
}

Uri? validatedHttpUri(String value, {Uri? base}) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return null;
  final parsed = Uri.tryParse(trimmed);
  if (parsed == null) return null;
  final resolved = parsed.hasScheme ? parsed : base?.resolveUri(parsed);
  if (resolved == null ||
      (resolved.scheme != 'http' && resolved.scheme != 'https') ||
      resolved.host.isEmpty ||
      resolved.userInfo.isNotEmpty) {
    return null;
  }
  return resolved;
}

Uri? safeRemoteHttpUri(String value, {Uri? base}) {
  final uri = validatedHttpUri(value, base: base);
  return uri != null && isPublicRemoteHttpUri(uri) ? uri : null;
}

bool _isPublicIpv4(List<int> octets) {
  if (octets.length != 4 || octets.any((part) => part < 0 || part > 255)) {
    return false;
  }
  final first = octets[0];
  final second = octets[1];
  if (first == 0 ||
      first == 10 ||
      first == 127 ||
      (first == 100 && second >= 64 && second <= 127) ||
      (first == 169 && second == 254) ||
      (first == 172 && second >= 16 && second <= 31) ||
      (first == 192 && second == 0) ||
      (first == 192 && second == 168) ||
      (first == 198 && (second == 18 || second == 19)) ||
      (first == 198 && second == 51) ||
      (first == 203 && second == 0) ||
      first >= 224) {
    return false;
  }
  return true;
}

bool _isPublicIpLiteral(String host) {
  if (host.contains('%')) return false;
  final numericIpv4Like =
      host.contains('.') &&
      host
          .split('.')
          .every((part) => RegExp(r'^(?:0x)?[0-9a-fA-F]+$').hasMatch(part));
  if (numericIpv4Like) return false;
  final address = InternetAddress.tryParse(host);
  if (address == null) {
    // Decimal and hexadecimal integer forms can be interpreted as IPv4 by
    // URL clients (for example, 2130706433 == 127.0.0.1).
    if (RegExp(r'^\d+$').hasMatch(host) || host.startsWith('0x')) {
      return false;
    }
    return true;
  }
  if (address.isLoopback || address.isLinkLocal || address.isMulticast) {
    return false;
  }
  final bytes = address.rawAddress;
  if (bytes.length == 4) return _isPublicIpv4(bytes);
  if (bytes.length != 16) return false;

  final mappedIpv4 =
      bytes.sublist(0, 10).every((byte) => byte == 0) &&
      bytes[10] == 0xff &&
      bytes[11] == 0xff;
  if (mappedIpv4) return _isPublicIpv4(bytes.sublist(12));

  final first = bytes[0];
  final isUnspecified = bytes.every((byte) => byte == 0);
  final isUniqueLocal = (first & 0xfe) == 0xfc;
  final isLinkLocal = first == 0xfe && (bytes[1] & 0xc0) == 0x80;
  final isMulticast = first == 0xff;
  final isDocumentation =
      first == 0x20 && bytes[1] == 0x01 && bytes[2] == 0x0d && bytes[3] == 0xb8;
  return !(isUnspecified ||
      isUniqueLocal ||
      isLinkLocal ||
      isMulticast ||
      isDocumentation);
}

bool isPublicRemoteHttpUri(Uri uri) {
  if ((uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return false;
  }
  final host = uri.host.toLowerCase().replaceFirst(RegExp(r'\.$'), '');
  if (host == 'localhost' ||
      host.endsWith('.localhost') ||
      host.endsWith('.local') ||
      host.endsWith('.internal')) {
    return false;
  }
  return _isPublicIpLiteral(host);
}

bool isTrustedJmPlaybackHost(String rawHost) {
  final host = rawHost.toLowerCase().replaceFirst(RegExp(r'\.$'), '');
  final configuredHost = Uri.tryParse(JmNetwork().baseUrl)?.host;
  final imageHosts = <String>{
    for (final raw in jmBuiltInImgUrls)
      if (Uri.tryParse(raw)?.host case final imageHost?) imageHost,
  };
  final hosts = <String>{
    '18comic.vip',
    'iiooxx.rocks',
    ...jmBuiltInDomains,
    ...imageHosts,
    if (configuredHost != null && configuredHost.isNotEmpty)
      configuredHost.toLowerCase(),
  };
  return hosts.any((allowed) {
    final normalized = allowed.toLowerCase().replaceFirst(RegExp(r'\.$'), '');
    return host == normalized || host.endsWith('.$normalized');
  });
}

Future<bool> isPlaybackRemoteUriAllowed(
  Uri uri, {
  bool trustJmHosts = false,
  RemoteVideoUriChecker? dnsChecker,
}) async {
  if (!isPublicRemoteHttpUri(uri)) return false;
  if (trustJmHosts && isTrustedJmPlaybackHost(uri.host)) return true;
  return (dnsChecker ?? isResolvedPublicHttpUri)(uri);
}

int? matchFallbackEpisodeIndex(
  List<VideoPlayEpisode> episodes, {
  required int currentIndex,
  required String currentName,
  bool currentHasExplicitName = true,
}) {
  if (episodes.isEmpty || !currentHasExplicitName) return null;
  final cleanName = currentName.trim().toLowerCase();
  if (cleanName.isNotEmpty) {
    for (var i = 0; i < episodes.length; i++) {
      final candidate = episodes[i];
      if (candidate.hasExplicitName &&
          candidate.name.trim().toLowerCase() == cleanName) {
        return i;
      }
    }
    return null;
  }
  if (currentIndex >= 0 &&
      currentIndex < episodes.length &&
      episodes[currentIndex].hasExplicitName &&
      episodes[currentIndex].name.trim().isEmpty) {
    return currentIndex;
  }
  return null;
}

Future<bool> isJmPlaybackRemoteUriAllowed(
  Uri uri, {
  RemoteVideoUriChecker? dnsChecker,
}) => isPlaybackRemoteUriAllowed(
  uri,
  trustJmHosts: true,
  dnsChecker: dnsChecker,
);

Future<bool> isResolvedPublicHttpUri(Uri uri) async {
  if (!isPublicRemoteHttpUri(uri)) return false;
  if (InternetAddress.tryParse(uri.host) != null) return true;
  try {
    final addresses = await InternetAddress.lookup(
      uri.host,
    ).timeout(const Duration(seconds: 2));
    return addresses.isNotEmpty &&
        addresses.every((address) => _isPublicIpLiteral(address.address));
  } catch (_) {
    return false;
  }
}

bool isTrustedJmPageUri(Uri uri, {required Uri initial}) {
  if (!isPublicRemoteHttpUri(uri)) return false;
  final configuredHost = Uri.tryParse(JmNetwork().baseUrl)?.host;
  final hosts = <String>{
    '18comic.vip',
    ...jmBuiltInDomains,
    if (configuredHost != null && configuredHost.isNotEmpty)
      configuredHost.toLowerCase(),
  };
  bool matchesTrustedHost(String host) =>
      hosts.any((allowed) => host == allowed || host.endsWith('.$allowed'));
  if (!matchesTrustedHost(initial.host.toLowerCase())) return false;
  return matchesTrustedHost(uri.host.toLowerCase());
}

bool shouldFailWebViewForResourceError(WebResourceError error) =>
    error.isForMainFrame != false;

String createVideoBridgeNonce() {
  final random = Random.secure();
  return List<int>.generate(
    24,
    (_) => random.nextInt(256),
  ).map((value) => value.toRadixString(16).padLeft(2, '0')).join();
}

String? parseExtractedVideoMessage(
  String message, {
  required String pageUrl,
  String? expectedNonce,
}) {
  try {
    final decoded = jsonDecode(message);
    if (decoded is! Map ||
        decoded['type'] != 'video_src' ||
        decoded['src'] is! String ||
        (expectedNonce != null && decoded['token'] != expectedNonce)) {
      return null;
    }
    return safeRemoteHttpUri(
      decoded['src'] as String,
      base: validatedHttpUri(pageUrl),
    )?.toString();
  } catch (_) {
    return null;
  }
}
