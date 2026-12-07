/// Unified multi-domain and image-CDN speed test and fastest-endpoint selector.
library;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../foundation/log.dart';
import '../network/doh_resolver.dart';
import '../network/domain_health.dart';
import 'comic_source.dart';
import 'domain_discovery.dart';
import 'source_adapter.dart';
import 'source_registry.dart';

enum EndpointKind { api, image }

enum EndpointQuality { smooth, normal, laggy, unreachable }

/// Classifies latency into the 3 reachable quality tiers (+ unreachable).
EndpointQuality classifyEndpointLatency(
  int? latencyMs, {
  required bool reachable,
}) {
  if (!reachable || latencyMs == null) return EndpointQuality.unreachable;
  if (latencyMs < 350) return EndpointQuality.smooth;
  if (latencyMs <= 900) return EndpointQuality.normal;
  return EndpointQuality.laggy;
}

class SourceEndpointCandidate {
  const SourceEndpointCandidate({
    required this.url,
    required this.label,
    required this.kind,
    this.probePath = '/',
    this.probeMethod = 'HEAD',
    this.headers = const <String, String>{},
  });

  final String url;
  final String label;
  final EndpointKind kind;
  final String probePath;
  final String probeMethod;
  final Map<String, String> headers;
}

class EndpointSpeedResult {
  const EndpointSpeedResult({
    required this.candidate,
    required this.reachable,
    this.latencyMs,
    this.statusCode,
    required this.quality,
    this.error,
  });

  final SourceEndpointCandidate candidate;
  final bool reachable;
  final int? latencyMs;
  final int? statusCode;
  final EndpointQuality quality;
  final String? error;

  String get qualityLabel => switch (quality) {
        EndpointQuality.smooth => '顺畅',
        EndpointQuality.normal => '普通',
        EndpointQuality.laggy => '卡顿',
        EndpointQuality.unreachable => '不可达',
      };
}

class SourceSpeedTestReport {
  SourceSpeedTestReport({
    required this.sourceKey,
    required this.sourceName,
    required this.testedAt,
    required List<EndpointSpeedResult> apiResults,
    required List<EndpointSpeedResult> imageResults,
  }) : apiResults = List<EndpointSpeedResult>.unmodifiable(apiResults),
       imageResults = List<EndpointSpeedResult>.unmodifiable(imageResults);

  final String sourceKey;
  final String sourceName;
  final DateTime testedAt;
  final List<EndpointSpeedResult> apiResults;
  final List<EndpointSpeedResult> imageResults;

  EndpointSpeedResult? get fastestApi {
    for (final result in apiResults) {
      if (result.reachable) return result;
    }
    return null;
  }

  EndpointSpeedResult? get fastestImage {
    for (final result in imageResults) {
      if (result.reachable) return result;
    }
    return null;
  }
}

typedef EndpointProbeFunc =
    Future<({bool reachable, int? latencyMs, int? statusCode, String? error})>
    Function(SourceEndpointCandidate candidate);

/// Probes candidate endpoints for enabled [ComicSourceAdapter] plugins and
/// applies the lowest-latency reachable API & image hosts.
class SourceSpeedTester {
  SourceSpeedTester({EndpointProbeFunc? probe, Dio? dio})
    : _customProbe = probe,
      _dio = dio ?? _createDefaultProbeDio();

  static Dio _createDefaultProbeDio() {
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(milliseconds: 3500),
        receiveTimeout: const Duration(milliseconds: 3500),
        sendTimeout: const Duration(milliseconds: 3500),
        validateStatus: (status) => status != null && status < 500,
      ),
    );
    attachResilientDns(dio);
    return dio;
  }

  static final SourceSpeedTester instance = SourceSpeedTester();

  final EndpointProbeFunc? _customProbe;
  final Dio _dio;
  final DifferentialBlockChecker _blockChecker = DifferentialBlockChecker();
  final Map<String, SourceSpeedTestReport> latestReports =
      <String, SourceSpeedTestReport>{};
  final ValueNotifier<int> endpointUpdates = ValueNotifier<int>(0);
  Set<String> _lastUpdatedSourceKeys = const <String>{};

  Set<String> get lastUpdatedSourceKeys => _lastUpdatedSourceKeys;

  /// Marks [sourceKeys] as having updated endpoints and notifies observers
  /// (e.g. HomePage) so failed or stale views can refresh automatically.
  void markEndpointsUpdated(Set<String> sourceKeys) {
    if (sourceKeys.isEmpty) return;
    _lastUpdatedSourceKeys = Set<String>.unmodifiable(sourceKeys);
    endpointUpdates.value++;
  }

  /// Differential reachability check comparing [targetUrl] against an
  /// independent control host to separate DNS/SNI blocks from offline state.
  Future<BlockCheckResult> diagnoseNetwork(String targetUrl) =>
      _blockChecker.check(targetUrl);

  Future<({bool reachable, int? latencyMs, int? statusCode, String? error})>
  _defaultProbe(SourceEndpointCandidate candidate) async {
    final baseUri = Uri.tryParse(candidate.url.trim());
    if (baseUri == null || !baseUri.hasScheme || baseUri.host.isEmpty) {
      return (
        reachable: false,
        latencyMs: null,
        statusCode: null,
        error: 'invalid-url',
      );
    }

    final targetUri = candidate.probePath.trim().isEmpty
        ? baseUri
        : baseUri.resolve(candidate.probePath.trim());
    final method = candidate.probeMethod.trim().isEmpty
        ? 'HEAD'
        : candidate.probeMethod.trim().toUpperCase();
    final stopwatch = Stopwatch()..start();
    try {
      Response<dynamic> response = await _dio.request<dynamic>(
        targetUri.toString(),
        options: Options(
          method: method,
          headers: candidate.headers.isEmpty ? null : candidate.headers,
          responseType: method == 'GET' ? ResponseType.stream : null,
        ),
      );
      if (method == 'HEAD' && response.statusCode == 405) {
        response = await _dio.request<dynamic>(
          targetUri.toString(),
          options: Options(
            method: 'GET',
            headers: candidate.headers.isEmpty ? null : candidate.headers,
            responseType: ResponseType.stream,
          ),
        );
      }
      stopwatch.stop();
      final statusCode = response.statusCode;
      final reachable =
          statusCode != null && statusCode < 500 && statusCode != 400;
      return (
        reachable: reachable,
        latencyMs: reachable ? stopwatch.elapsedMilliseconds : null,
        statusCode: statusCode,
        error: reachable ? null : 'HTTP $statusCode',
      );
    } catch (error) {
      stopwatch.stop();
      return (
        reachable: false,
        latencyMs: null,
        statusCode: null,
        error: error.toString(),
      );
    }
  }

  Future<EndpointSpeedResult> _probeCandidate(
    SourceEndpointCandidate candidate,
  ) async {
    final probe = _customProbe ?? _defaultProbe;
    final outcome = await probe(candidate);
    return EndpointSpeedResult(
      candidate: candidate,
      reachable: outcome.reachable,
      latencyMs: outcome.latencyMs,
      statusCode: outcome.statusCode,
      quality: classifyEndpointLatency(
        outcome.latencyMs,
        reachable: outcome.reachable,
      ),
      error: outcome.error,
    );
  }

  static int _compareResults(
    EndpointSpeedResult left,
    EndpointSpeedResult right,
  ) {
    if (left.reachable != right.reachable) {
      return left.reachable ? -1 : 1;
    }
    final leftLatency = left.latencyMs ?? 1 << 30;
    final rightLatency = right.latencyMs ?? 1 << 30;
    return leftLatency.compareTo(rightLatency);
  }

  Future<SourceSpeedTestReport> testSource(
    ComicSourceAdapter adapter, {
    ComicSource? liveSource,
    bool applyFastest = true,
    bool? runDiscovery,
  }) async {
    final shouldDiscover = runDiscovery ?? (_customProbe == null);
    if (shouldDiscover) {
      try {
        await adapter.discoverEndpoints().timeout(const Duration(seconds: 4));
      } catch (_) {}
    }
    final candidates = adapter.endpointCandidates;
    final probed = await Future.wait([
      for (final candidate in candidates) _probeCandidate(candidate),
    ]);

    final sourceKey = adapter.descriptor.key;
    final apiHealth = SourceDomainRegistry.instance.apiHealth(sourceKey);
    final imageHealth = SourceDomainRegistry.instance.imageHealth(sourceKey);
    for (final result in probed) {
      final tracker = result.candidate.kind == EndpointKind.api
          ? apiHealth
          : imageHealth;
      if (result.reachable) {
        tracker.recordSuccess(result.candidate.url);
      } else {
        tracker.recordFailure(
          result.candidate.url,
          EndpointFailureClass.network,
        );
      }
    }

    final apiResults = probed
        .where((result) => result.candidate.kind == EndpointKind.api)
        .toList()
      ..sort(_compareResults);
    final imageResults = probed
        .where((result) => result.candidate.kind == EndpointKind.image)
        .toList()
      ..sort(_compareResults);

    final report = SourceSpeedTestReport(
      sourceKey: sourceKey,
      sourceName: adapter.descriptor.name,
      testedAt: DateTime.now(),
      apiResults: apiResults,
      imageResults: imageResults,
    );
    latestReports[sourceKey] = report;

    if (applyFastest && liveSource != null) {
      final prevApi = liveSource.data['apiBaseUrl']?.toString() ?? '';
      final prevImg =
          (liveSource.data['imageBaseUrl'] ??
                  liveSource.data['preferredMediaDomain'])
              ?.toString() ??
          '';
      adapter.applyFastestEndpoints(
        liveSource,
        apiUrl: report.fastestApi?.candidate.url,
        imageUrl: report.fastestImage?.candidate.url,
      );
      final nextApi = liveSource.data['apiBaseUrl']?.toString() ?? '';
      final nextImg =
          (liveSource.data['imageBaseUrl'] ??
                  liveSource.data['preferredMediaDomain'])
              ?.toString() ??
          '';
      if (nextApi != prevApi || nextImg != prevImg) {
        markEndpointsUpdated(<String>{sourceKey});
      }
    }

    final apiHost = Uri.tryParse(report.fastestApi?.candidate.url ?? '')?.host;
    final imgHost = Uri.tryParse(report.fastestImage?.candidate.url ?? '')?.host;
    Log.i(
      '[SPEED] ${adapter.descriptor.key} 优选完成',
      'api=${apiHost ?? 'none'}(${report.fastestApi?.latencyMs ?? '-'}ms) '
          'img=${imgHost ?? 'none'}(${report.fastestImage?.latencyMs ?? '-'}ms)',
    );
    return report;
  }

  Future<List<SourceSpeedTestReport>> testAllEnabledSources({
    bool applyFastest = true,
  }) async {
    final tasks = <Future<SourceSpeedTestReport>>[];
    for (final liveSource in ComicSource.sources) {
      final adapter = SourceRegistry.findAdapter(liveSource.key);
      if (adapter == null || adapter.endpointCandidates.isEmpty) continue;
      tasks.add(
        testSource(adapter, liveSource: liveSource, applyFastest: applyFastest),
      );
    }
    return Future.wait(tasks);
  }
}
