import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../../../comic_source/domain_discovery.dart';
import '../../../foundation/disk_image_cache.dart';
import '../../../network/doh_resolver.dart';
import '../../../network/domain_health.dart';
import '../../../network/jm/jm_image.dart';
import '../../../network/jm/jm_image_health.dart';
import '../core/reader_v2_scheduler.dart';
import '../core/reader_v2_session.dart';
import '../data/reader_v2_page.dart';

typedef ReaderV2CandidateFetcher =
    Future<Uint8List> Function(
      String url,
      Map<String, String>? headers,
      ReaderV2Session session,
    );
typedef ReaderV2BytesLoader =
    Future<Uint8List> Function(ReaderV2Page page, ReaderV2Session session);

final class ReaderV2PageLoader {
  ReaderV2PageLoader({
    ReaderV2CandidateFetcher? candidateFetcher,
    this.maxCacheBytes = 256 * 1024 * 1024,
  }) : assert(maxCacheBytes > 0),
       _candidateFetcher = candidateFetcher ?? _fetchCandidate {
    _activeLoaders.add(WeakReference<ReaderV2PageLoader>(this));
  }

  static final List<WeakReference<ReaderV2PageLoader>> _activeLoaders =
      <WeakReference<ReaderV2PageLoader>>[];

  static const int maxPendingEntries = 64;
  static const int maxFailedCandidateEntries = 64;
  static const Duration decodeFailureTtl = Duration(seconds: 60);

  final ReaderV2CandidateFetcher _candidateFetcher;
  final int maxCacheBytes;
  final LinkedHashMap<String, Uint8List> _bytesCache =
      LinkedHashMap<String, Uint8List>();
  final LinkedHashMap<String, ({String url, bool isJm, bool hasFallbacks})>
  _pendingDecode =
      LinkedHashMap<String, ({String url, bool isJm, bool hasFallbacks})>();
  final LinkedHashMap<String, Map<String, DateTime>> _decodeFailedCandidates =
      LinkedHashMap<String, Map<String, DateTime>>();
  final Map<String, int> _inFlightDecodes = <String, int>{};
  int _cacheBytes = 0;

  @visibleForTesting
  int get bytesCacheEntryCount => _bytesCache.length;

  @visibleForTesting
  int get pendingDecodeCount => _pendingDecode.length;

  void beginDecode(String cacheKey) {
    _inFlightDecodes[cacheKey] = (_inFlightDecodes[cacheKey] ?? 0) + 1;
  }

  void endDecode(String cacheKey) {
    final current = _inFlightDecodes[cacheKey] ?? 0;
    if (current <= 1) {
      _inFlightDecodes.remove(cacheKey);
      if (!_bytesCache.containsKey(cacheKey)) {
        _pendingDecode.remove(cacheKey);
      }
    } else {
      _inFlightDecodes[cacheKey] = current - 1;
    }
  }

  static void beginDecodeForKey(String cacheKey) {
    _activeLoaders.removeWhere((ref) {
      final loader = ref.target;
      if (loader == null) return true;
      loader.beginDecode(cacheKey);
      return false;
    });
  }

  static void endDecodeForKey(String cacheKey) {
    _activeLoaders.removeWhere((ref) {
      final loader = ref.target;
      if (loader == null) return true;
      loader.endDecode(cacheKey);
      return false;
    });
  }

  void evictMemory(String cacheKey, {bool clearFailedCandidates = false}) {
    final removed = _bytesCache.remove(cacheKey);
    if (removed != null) {
      _cacheBytes -= removed.length;
    }
    _pendingDecode.remove(cacheKey);
    if (clearFailedCandidates) {
      _decodeFailedCandidates.remove(cacheKey);
    }
  }

  void _recordPendingDecode(
    String cacheKey, {
    required String url,
    required bool isJm,
    required bool hasFallbacks,
  }) {
    _pendingDecode.remove(cacheKey);
    _pendingDecode[cacheKey] = (
      url: url,
      isJm: isJm,
      hasFallbacks: hasFallbacks,
    );
    while (_pendingDecode.length > maxPendingEntries) {
      _pendingDecode.remove(_pendingDecode.keys.first);
    }
  }

  void confirmDecodeSuccess(String cacheKey) {
    final pending = _pendingDecode.remove(cacheKey);
    if (pending == null) return;
    _recordCandidateSuccess(
      pending.url,
      isJm: pending.isJm,
      hasFallbacks: pending.hasFallbacks,
    );
    final bytes = _bytesCache[cacheKey];
    if (bytes != null) {
      unawaited(DiskImageCache.instance.write(cacheKey, bytes));
    }
  }

  bool recordDecodeFailure(String cacheKey) {
    final pending = _pendingDecode.remove(cacheKey);
    final removedBytes = _bytesCache.remove(cacheKey);
    if (removedBytes != null) {
      _cacheBytes -= removedBytes.length;
    }
    if (pending == null) return false;
    final existing = _decodeFailedCandidates.remove(cacheKey) ?? <String, DateTime>{};
    existing[pending.url] = DateTime.now();
    _decodeFailedCandidates[cacheKey] = existing;
    while (_decodeFailedCandidates.length > maxFailedCandidateEntries) {
      _decodeFailedCandidates.remove(_decodeFailedCandidates.keys.first);
    }
    _recordCandidateFailure(
      pending.url,
      StateError('invalid image decode'),
      isJm: pending.isJm,
      hasFallbacks: pending.hasFallbacks,
    );
    return true;
  }

  static void confirmDecodeSuccessForKey(String cacheKey) {
    _activeLoaders.removeWhere((ref) {
      final loader = ref.target;
      if (loader == null) return true;
      loader.confirmDecodeSuccess(cacheKey);
      return false;
    });
  }

  static Future<({bool candidateFailed, bool cacheEvicted})>
  recordDecodeFailureForKey(String cacheKey) async {
    var candidateFailed = false;
    var memoryEvicted = false;
    _activeLoaders.removeWhere((ref) {
      final loader = ref.target;
      if (loader == null) return true;
      if (loader._bytesCache.containsKey(cacheKey)) memoryEvicted = true;
      if (loader.recordDecodeFailure(cacheKey)) candidateFailed = true;
      return false;
    });
    final diskEvicted = await DiskImageCache.instance.delete(cacheKey);
    return (
      candidateFailed: candidateFailed,
      cacheEvicted: memoryEvicted || diskEvicted,
    );
  }

  static Future<void> evictCache(String cacheKey) async {
    _activeLoaders.removeWhere((ref) {
      final loader = ref.target;
      if (loader == null) return true;
      loader.evictMemory(cacheKey, clearFailedCandidates: true);
      return false;
    });
    await DiskImageCache.instance.delete(cacheKey);
  }

  Future<Uint8List> load(ReaderV2Page page, ReaderV2Session session) async {
    session.throwIfCancelled();
    final cached = _takeCached(page.cacheKey);
    if (cached != null) {
      session.record(
        'bytes-cache-hit',
        page: page.index,
        detail: '${cached.length}',
      );
      return cached;
    }

    final uri = Uri.tryParse(page.url);
    final scheme = uri?.scheme.toLowerCase() ?? '';
    if (scheme != 'http' && scheme != 'https') {
      session.throwIfCancelled();
      final file = scheme == 'file' && uri != null
          ? File.fromUri(uri)
          : File(page.url);
      final bytes = await file.readAsBytes();
      session.throwIfCancelled();
      if (!_looksLikeImage(bytes)) {
        throw StateError('invalid local image bytes len=${bytes.length}');
      }
      session.record(
        'bytes',
        page: page.index,
        detail: 'local ${bytes.length}',
      );
      _store(page.cacheKey, bytes);
      return bytes;
    }

    final diskCached = await DiskImageCache.instance.read(page.cacheKey);
    session.throwIfCancelled();
    if (diskCached != null && _looksLikeImage(diskCached)) {
      session.record(
        'disk-cache-hit',
        page: page.index,
        detail: '${diskCached.length}',
      );
      _store(page.cacheKey, diskCached);
      return diskCached;
    }

    final rawCandidates = <String>{
      ...jmImageUrlCandidates(page.url, additionalBases: page.fallbackUrls),
      ...page.fallbackUrls,
    }.where((url) => url.trim().isNotEmpty).toList(growable: false);
    final jmRequest = isJmImageUrl(page.url);
    final orderedCandidates = jmRequest
        ? jmImageHealth.orderUrls(rawCandidates)
        : (rawCandidates.length > 1
              ? SourceDomainRegistry.instance
                    .imageHealth('shared-media')
                    .orderUrls(rawCandidates)
              : rawCandidates);
    final failedEntries = _decodeFailedCandidates[page.cacheKey];
    if (failedEntries != null && failedEntries.isNotEmpty) {
      final now = DateTime.now();
      failedEntries.removeWhere(
        (_, failedAt) => now.difference(failedAt) >= decodeFailureTtl,
      );
      if (failedEntries.isEmpty) {
        _decodeFailedCandidates.remove(page.cacheKey);
      }
    }
    final candidates = (failedEntries != null && failedEntries.isNotEmpty)
        ? () {
            final untried = orderedCandidates
                .where((url) => !failedEntries.containsKey(url))
                .toList(growable: false);
            return untried.isNotEmpty ? untried : orderedCandidates;
          }()
        : orderedCandidates;
    Object? lastError;
    StackTrace? lastStack;
    for (final candidate in candidates) {
      try {
        session.throwIfCancelled();
        session.record('download', page: page.index, detail: candidate);
        var bytes = await _candidateFetcher(candidate, page.headers, session);
        session.throwIfCancelled();
        final transformer = page.bytesTransformer;
        if (transformer != null) {
          session.record('transform', page: page.index);
          bytes = await transformer(bytes);
          session.throwIfCancelled();
        }
        if (!_looksLikeImage(bytes)) {
          throw StateError('invalid image bytes len=${bytes.length}');
        }
        session.record('bytes', page: page.index, detail: '${bytes.length}');
        _store(page.cacheKey, bytes);
        if (bytes.length <= maxCacheBytes) {
          _recordPendingDecode(
            page.cacheKey,
            url: candidate,
            isJm: jmRequest,
            hasFallbacks: page.fallbackUrls.isNotEmpty,
          );
        }
        return bytes;
      } catch (error, stackTrace) {
        if (error is ReaderV2Cancelled) rethrow;
        lastError = error;
        lastStack = stackTrace;
        _recordCandidateFailure(
          candidate,
          error,
          isJm: jmRequest,
          hasFallbacks: page.fallbackUrls.isNotEmpty,
        );
        session.record('candidate-error', page: page.index, detail: '$error');
      }
    }
    Error.throwWithStackTrace(
      lastError ?? StateError('no image candidate'),
      lastStack ?? StackTrace.current,
    );
  }

  void _recordCandidateSuccess(
    String candidate, {
    required bool isJm,
    required bool hasFallbacks,
  }) {
    final candidateUri = Uri.tryParse(candidate);
    final host = candidateUri?.host;
    if (host == null || host.isEmpty) return;
    if (isJm) {
      jmImageHealth.recordSuccess(host);
      jmBaseUrl = '${candidateUri!.scheme}://$host';
    } else if (hasFallbacks) {
      SourceDomainRegistry.instance
          .imageHealth('shared-media')
          .recordSuccess(host);
    }
  }

  void _recordCandidateFailure(
    String candidate,
    Object error, {
    required bool isJm,
    required bool hasFallbacks,
  }) {
    final host = Uri.tryParse(candidate)?.host;
    if (host == null || host.isEmpty) return;
    if (isJm) {
      jmImageHealth.recordFailure(host, _imageFailure(error));
    } else if (hasFallbacks) {
      final imgFail = _imageFailure(error);
      SourceDomainRegistry.instance
          .imageHealth('shared-media')
          .recordFailure(
            host,
            imgFail == ImageFailure.timeout
                ? EndpointFailureClass.timeout
                : EndpointFailureClass.network,
          );
    }
  }

  Uint8List? _takeCached(String key) {
    final bytes = _bytesCache.remove(key);
    if (bytes == null) return null;
    _bytesCache[key] = bytes;
    return bytes;
  }

  void _store(String key, Uint8List bytes) {
    if (bytes.length > maxCacheBytes) return;
    final replaced = _bytesCache.remove(key);
    if (replaced != null) _cacheBytes -= replaced.length;
    _bytesCache[key] = bytes;
    _cacheBytes += bytes.length;
    while (_cacheBytes > maxCacheBytes && _bytesCache.isNotEmpty) {
      final oldestKey = _bytesCache.keys.first;
      final removed = _bytesCache.remove(oldestKey);
      if (removed != null) _cacheBytes -= removed.length;
      if ((_inFlightDecodes[oldestKey] ?? 0) <= 0) {
        _pendingDecode.remove(oldestKey);
      }
    }
  }

  static final Dio _dio = () {
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 4),
        receiveTimeout: const Duration(seconds: 20),
        responseType: ResponseType.bytes,
        validateStatus: (status) => status != null && status < 500,
      ),
    );
    attachResilientDns(dio);
    return dio;
  }();

  static Future<Uint8List> _fetchCandidate(
    String url,
    Map<String, String>? headers,
    ReaderV2Session session,
  ) async {
    final token = CancelToken();
    void cancel(ReaderV2Cancelled error) => token.cancel(error.reason);
    session.addCancelListener(cancel);
    try {
      final response = await _dio.get<List<int>>(
        url,
        cancelToken: token,
        options: Options(headers: _safeHeaders(headers)),
      );
      session.throwIfCancelled();
      final status = response.statusCode ?? 0;
      final data = response.data;
      if (status < 200 || status >= 300 || data == null || data.isEmpty) {
        throw StateError('bad response status=$status');
      }
      return data is Uint8List ? data : Uint8List.fromList(data);
    } finally {
      session.removeCancelListener(cancel);
    }
  }

  static Map<String, String>? _safeHeaders(Map<String, String>? headers) {
    if (headers == null || headers.isEmpty) return headers;
    final result = Map<String, String>.of(headers);
    for (final key in const [
      'Accept-Encoding',
      'Content-Encoding',
      'Content-Length',
      'Transfer-Encoding',
      'Connection',
    ]) {
      result.remove(key);
      result.remove(key.toLowerCase());
    }
    return result.isEmpty ? null : result;
  }

  static bool _looksLikeImage(Uint8List bytes) {
    if (bytes.length < 3) return false;
    if (bytes[0] == 0xff && bytes[1] == 0xd8) return true;
    if (bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4e) {
      return true;
    }
    if (bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46) {
      return true;
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return true;
    }
    // AVIF / ISOBMFF: `....ftypavif` / `avis` / `mif1`
    return bytes.length >= 12 &&
        bytes[4] == 0x66 &&
        bytes[5] == 0x74 &&
        bytes[6] == 0x79 &&
        bytes[7] == 0x70 &&
        ((bytes[8] == 0x61 && bytes[9] == 0x76 && bytes[10] == 0x69) ||
            (bytes[8] == 0x6d &&
                bytes[9] == 0x69 &&
                bytes[10] == 0x66 &&
                bytes[11] == 0x31));
  }

  static ImageFailure _imageFailure(Object error) {
    final message = error.toString().toLowerCase();
    if (message.contains('timeout') || message.contains('timed out')) {
      return ImageFailure.timeout;
    }
    if (message.contains('invalid image') || message.contains('bad response')) {
      return ImageFailure.invalidResponse;
    }
    return ImageFailure.network;
  }
}

final class ReaderV2ImageProvider extends ImageProvider<ReaderV2ImageProvider> {
  const ReaderV2ImageProvider({
    required this.page,
    required this.session,
    required this.scheduler,
    required this.priority,
    required this.bytesLoader,
  });

  final ReaderV2Page page;
  final ReaderV2Session session;
  final ReaderV2Scheduler scheduler;
  final ReaderV2Priority priority;
  final ReaderV2BytesLoader bytesLoader;

  @override
  Future<ReaderV2ImageProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<ReaderV2ImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    ReaderV2ImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _loadCodec(decode),
      scale: 1,
      informationCollector: () sync* {
        yield DiagnosticsProperty<ImageProvider>('readerV2', this);
      },
    );
  }

  Future<ui.Codec> _loadCodec(ImageDecoderCallback decode) async {
    var remainingCandidates = (page.fallbackUrls.length + 1).clamp(1, 4);
    var retriedCache = false;
    while (true) {
      ReaderV2PageLoader.beginDecodeForKey(page.cacheKey);
      try {
        final bytes = await scheduler.schedule<Uint8List>(
          key: page.cacheKey,
          page: page.index,
          priority: priority,
          task: () => bytesLoader(page, session),
        );
        session.throwIfCancelled();
        session.record('decode', page: page.index, detail: '${bytes.length}');
        final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
        try {
          final codec = await decode(buffer);
          final ui.FrameInfo firstFrame;
          try {
            firstFrame = await codec.getNextFrame();
          } catch (_) {
            codec.dispose();
            rethrow;
          }
          if (session.isCancelled) {
            firstFrame.image.dispose();
            codec.dispose();
            session.throwIfCancelled();
          }
          ReaderV2PageLoader.confirmDecodeSuccessForKey(page.cacheKey);
          return _ValidatedFirstFrameCodec(codec, firstFrame);
        } on ReaderV2Cancelled {
          rethrow;
        } catch (_) {
          if (session.isCancelled) rethrow;
          final failure = await ReaderV2PageLoader.recordDecodeFailureForKey(
            page.cacheKey,
          );
          if (failure.candidateFailed) {
            if (--remainingCandidates > 0) continue;
          } else if (failure.cacheEvicted &&
              !retriedCache &&
              const ['http', 'https'].contains(Uri.tryParse(page.url)?.scheme)) {
            // Bad cached bytes do not use up a network candidate.
            retriedCache = true;
            continue;
          }
          rethrow;
        }
      } finally {
        ReaderV2PageLoader.endDecodeForKey(page.cacheKey);
      }
    }
  }
}

final class _ValidatedFirstFrameCodec implements ui.Codec {
  _ValidatedFirstFrameCodec(this._inner, this._firstFrame);

  final ui.Codec _inner;
  ui.FrameInfo? _firstFrame;

  @override
  int get frameCount => _inner.frameCount;

  @override
  int get repetitionCount => _inner.repetitionCount;

  @override
  Future<ui.FrameInfo> getNextFrame() {
    final first = _firstFrame;
    if (first != null) {
      _firstFrame = null;
      return SynchronousFuture<ui.FrameInfo>(first);
    }
    return _inner.getNextFrame();
  }

  @override
  void dispose() {
    _firstFrame?.image.dispose();
    _firstFrame = null;
    _inner.dispose();
  }
}
