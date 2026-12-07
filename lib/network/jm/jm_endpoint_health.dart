/// Process-local JM API host health, cooldown, and single-flight helpers.
///
/// Backed by the generic [HostHealthTracker] so JM shares cooldown, ordering,
/// and request-coalescing behavior with all other comic sources.
library;

import '../domain_health.dart';

/// Transport / infrastructure failure classes that cool a host.
enum FailureClass { timeout, network, empty, serverError }

/// Mutable per-host counters used only for ordering and cooldown.
class HostHealth {
  DateTime? lastSuccessAt;
  DateTime? coolUntil;
  int consecutiveFailures = 0;
  FailureClass? lastFailure;
}

/// Runtime API host health tracker.
///
/// - Successes prioritize a host in [order].
/// - Timeout / network / empty / 5xx failures apply exponential cooldown
///   (base -> 2x -> ... capped at 60s).
/// - 401 and business-level errors never cool a host.
/// - [singleFlight] shares one in-flight [Future] per key.
class JmEndpointHealth {
  JmEndpointHealth({
    DateTime Function()? clock,
    this.baseCooldown = const Duration(seconds: 10),
    HostHealthTracker? tracker,
  }) : _tracker =
           tracker ??
           HostHealthTracker(
             clock: clock,
             baseCooldown: baseCooldown,
             maxCooldown: const Duration(seconds: 60),
           );

  final Duration baseCooldown;
  final HostHealthTracker _tracker;

  HostHealthTracker get tracker => _tracker;

  EndpointFailureClass _mapFailure(FailureClass failure) => switch (failure) {
    FailureClass.timeout => EndpointFailureClass.timeout,
    FailureClass.network => EndpointFailureClass.network,
    FailureClass.empty => EndpointFailureClass.empty,
    FailureClass.serverError => EndpointFailureClass.serverError,
  };

  void recordSuccess(String host) => _tracker.recordSuccess(host);

  void recordFailure(String host, FailureClass failure) =>
      _tracker.recordFailure(host, _mapFailure(failure));

  void recordBusinessResponse(
    String host, {
    int? statusCode,
    bool isBusinessError = false,
  }) => _tracker.recordBusinessResponse(
    host,
    statusCode: statusCode,
    isBusinessError: isBusinessError,
  );

  bool isCoolingDown(String host) => _tracker.isCoolingDown(host);

  bool hasKnownSuccess(String host) => _tracker.hasKnownSuccess(host);

  bool hasAnyKnownSuccess(Iterable<String> hosts) =>
      _tracker.hasAnyKnownSuccess(hosts);

  List<String> order(List<String> candidates) => _tracker.order(candidates);

  Future<T> singleFlight<T>(String key, Future<T> Function() operation) =>
      _tracker.singleFlight(key, operation);
}
