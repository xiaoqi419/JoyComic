/// Generic per-source host health tracking, exponential cooldown, URL
/// ordering, request coalescing, and failover execution across endpoints.
library;

import 'dart:async';

import 'doh_resolver.dart';

/// Failure classes that temporarily cool an API or media host.
///
/// Auth (`401`) and decoded business-level errors are excluded so valid hosts
/// with expired sessions or invalid credentials are never penalized.
enum EndpointFailureClass { timeout, network, empty, serverError, transform }

/// Mutable health metrics for a single normalized hostname.
class EndpointHealthRecord {
  DateTime? lastSuccessAt;
  DateTime? coolUntil;
  int consecutiveFailures = 0;
  EndpointFailureClass? lastFailure;
}

/// Process-local host health tracker usable by any API client or image CDN.
///
/// - Successes promote a host to the front of [order] (most recent first).
/// - Transport / server / decode failures apply exponential backoff
///   (`baseCooldown * 2^(n-1)`, capped at [maxCooldown]).
/// - Business responses (`401`, explicit `isBusinessError`) leave cooldown alone.
/// - [singleFlight] shares concurrent operations by key and cleans up in `finally`.
class HostHealthTracker {
  HostHealthTracker({
    DateTime Function()? clock,
    this.baseCooldown = const Duration(seconds: 10),
    this.maxCooldown = const Duration(seconds: 60),
  }) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  final Duration baseCooldown;
  final Duration maxCooldown;
  final Map<String, EndpointHealthRecord> _hosts =
      <String, EndpointHealthRecord>{};
  final Map<String, Future<dynamic>> _inflight = <String, Future<dynamic>>{};

  static String normalizeHostKey(String host) => host
      .replaceAll(RegExp(r'^https?://'), '')
      .split('/')
      .first
      .trim()
      .toLowerCase();

  void recordSuccess(String host) {
    final key = normalizeHostKey(host);
    if (key.isEmpty) return;
    final h = _hosts.putIfAbsent(key, EndpointHealthRecord.new);
    h.lastSuccessAt = _clock();
    h.consecutiveFailures = 0;
    h.coolUntil = null;
    h.lastFailure = null;
  }

  void recordFailure(String host, EndpointFailureClass failure) {
    final key = normalizeHostKey(host);
    if (key.isEmpty) return;
    final h = _hosts.putIfAbsent(key, EndpointHealthRecord.new);
    h.consecutiveFailures += 1;
    h.lastFailure = failure;
    final multiplier = 1 << (h.consecutiveFailures - 1).clamp(0, 16);
    var cooldown = baseCooldown * multiplier;
    if (cooldown > maxCooldown) cooldown = maxCooldown;
    h.coolUntil = _clock().add(cooldown);
  }

  void recordBusinessResponse(
    String host, {
    int? statusCode,
    bool isBusinessError = false,
  }) {
    if (statusCode == 401 || isBusinessError) {
      return;
    }
    if (statusCode != null && statusCode >= 500) {
      recordFailure(host, EndpointFailureClass.serverError);
      return;
    }
    if (statusCode != null && statusCode >= 200 && statusCode < 300) {
      recordSuccess(host);
    }
  }

  bool isCoolingDown(String host) {
    final h = _hosts[normalizeHostKey(host)];
    if (h == null || h.coolUntil == null) return false;
    return h.coolUntil!.isAfter(_clock());
  }

  bool hasKnownSuccess(String host) {
    final h = _hosts[normalizeHostKey(host)];
    if (h == null || h.lastSuccessAt == null) return false;
    return !isCoolingDown(host);
  }

  bool hasAnyKnownSuccess(Iterable<String> hosts) => hosts.any(hasKnownSuccess);

  EndpointHealthRecord? recordFor(String host) => _hosts[normalizeHostKey(host)];

  void clear() {
    _hosts.clear();
  }

  /// Returns [candidates] ordered:
  /// 1. Not-cooling successes (most recent first)
  /// 2. Untested / recovered hosts
  /// 3. Cooling hosts (soonest cooldown expiry first)
  List<String> order(Iterable<String> candidates) {
    final list = candidates.toList(growable: false);
    final now = _clock();
    final indexed = <({String host, int index})>[
      for (var i = 0; i < list.length; i++) (host: list[i], index: i),
    ];

    int tier(String host) {
      final h = _hosts[normalizeHostKey(host)];
      if (h == null) return 1;
      if (h.coolUntil != null && h.coolUntil!.isAfter(now)) return 2;
      return h.lastSuccessAt == null ? 1 : 0;
    }

    indexed.sort((a, b) {
      final ta = tier(a.host);
      final tb = tier(b.host);
      if (ta != tb) return ta.compareTo(tb);
      if (ta == 0) {
        final ha = _hosts[normalizeHostKey(a.host)]!;
        final hb = _hosts[normalizeHostKey(b.host)]!;
        final cmp = hb.lastSuccessAt!.compareTo(ha.lastSuccessAt!);
        if (cmp != 0) return cmp;
      }
      if (ta == 2) {
        final ha = _hosts[normalizeHostKey(a.host)]!;
        final hb = _hosts[normalizeHostKey(b.host)]!;
        final cmp = ha.coolUntil!.compareTo(hb.coolUntil!);
        if (cmp != 0) return cmp;
      }
      return a.index.compareTo(b.index);
    });

    return [for (final item in indexed) item.host];
  }

  /// Orders full URLs according to the health of their hostnames.
  List<String> orderUrls(Iterable<String> urls) {
    final values = urls.toList(growable: false);
    final orderedHosts = order([
      for (final url in values) Uri.tryParse(url)?.host ?? url,
    ]);
    final byHost = <String, List<String>>{};
    for (final url in values) {
      final host = (Uri.tryParse(url)?.host ?? url).toLowerCase();
      byHost.putIfAbsent(host, () => <String>[]).add(url);
    }
    final result = <String>[];
    for (final host in orderedHosts) {
      final key = host.toLowerCase();
      final bucket = byHost.remove(key);
      if (bucket != null) {
        result.addAll(bucket);
      }
    }
    for (final bucket in byHost.values) {
      result.addAll(bucket);
    }
    return result;
  }

  Future<T> singleFlight<T>(String key, Future<T> Function() operation) {
    final existing = _inflight[key];
    if (existing != null) {
      return existing.then((value) => value as T);
    }

    final future = () async {
      try {
        return await operation();
      } finally {
        _inflight.remove(key);
      }
    }();
    _inflight[key] = future;
    return future;
  }
}

/// Outcome returned by a single candidate attempt inside [runWithEndpointFailover].
sealed class FailoverAttempt<T> {
  const FailoverAttempt();

  factory FailoverAttempt.success(T value) = _FailoverSuccess<T>;
  factory FailoverAttempt.businessError(T value) = _FailoverBusinessError<T>;
  factory FailoverAttempt.transportFailure(
    EndpointFailureClass failure, {
    T? fallbackValue,
  }) = _FailoverTransportFailure<T>;
}

final class _FailoverSuccess<T> extends FailoverAttempt<T> {
  const _FailoverSuccess(this.value);
  final T value;
}

final class _FailoverBusinessError<T> extends FailoverAttempt<T> {
  const _FailoverBusinessError(this.value);
  final T value;
}

final class _FailoverTransportFailure<T> extends FailoverAttempt<T> {
  const _FailoverTransportFailure(this.failure, {this.fallbackValue});
  final EndpointFailureClass failure;
  final T? fallbackValue;
}

/// Generic failover loop usable by any multi-host source (JM, PicACG, Htmanga,
/// EH, nHentai, Hitomi, custom rule sources).
Future<T> runWithEndpointFailover<T>({
  required HostHealthTracker health,
  required List<String> candidates,
  required Future<FailoverAttempt<T>> Function(String candidate) attempt,
  required T Function() onAllFailed,
  DomainDnsResolver? dnsResolver,
  void Function(String candidate)? onSuccess,
  void Function(String candidate, EndpointFailureClass failure)? onFailure,
}) async {
  final ordered = health.order(candidates);
  T? lastFallback;
  for (final candidate in ordered) {
    final result = await attempt(candidate);
    switch (result) {
      case _FailoverSuccess<T>(:final value):
        health.recordSuccess(candidate);
        onSuccess?.call(candidate);
        return value;
      case _FailoverBusinessError<T>(:final value):
        health.recordBusinessResponse(candidate, isBusinessError: true);
        return value;
      case _FailoverTransportFailure<T>(:final failure, :final fallbackValue):
        health.recordFailure(candidate, failure);
        if (dnsResolver != null) {
          final host = HostHealthTracker.normalizeHostKey(candidate);
          dnsResolver.activateBypass(host);
          final preferred = dnsResolver.peekPreferredIp(host);
          if (preferred != null && failure == EndpointFailureClass.network) {
            dnsResolver.markIpFailed(host, preferred);
          }
          dnsResolver.warmUpInBackground(host);
        }
        onFailure?.call(candidate, failure);
        if (fallbackValue != null) lastFallback = fallbackValue;
    }
  }
  return lastFallback ?? onAllFailed();
}
