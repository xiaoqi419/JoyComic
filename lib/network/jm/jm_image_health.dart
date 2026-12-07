/// Process-local JM image-host health and request coalescing.
///
/// Backed by the generic [HostHealthTracker] with a 10-minute cooldown cap
/// tuned for dead/rate-limited image CDNs.
library;

import '../domain_health.dart';

enum ImageFailure { timeout, network, invalidResponse, transform }

class ImageHostHealth {
  DateTime? lastSuccessAt;
  DateTime? coolUntil;
  int consecutiveFailures = 0;
  ImageFailure? lastFailure;
}

final class JmImageHealth {
  JmImageHealth({
    DateTime Function()? clock,
    this.baseCooldown = const Duration(seconds: 10),
  }) : _tracker = HostHealthTracker(
         clock: clock,
         baseCooldown: baseCooldown,
         maxCooldown: const Duration(minutes: 10),
       );

  final Duration baseCooldown;
  final HostHealthTracker _tracker;

  HostHealthTracker get tracker => _tracker;

  EndpointFailureClass _mapFailure(ImageFailure failure) => switch (failure) {
    ImageFailure.timeout => EndpointFailureClass.timeout,
    ImageFailure.network => EndpointFailureClass.network,
    ImageFailure.invalidResponse => EndpointFailureClass.empty,
    ImageFailure.transform => EndpointFailureClass.transform,
  };

  void recordSuccess(String host) => _tracker.recordSuccess(host);

  void recordFailure(String host, ImageFailure failure) =>
      _tracker.recordFailure(host, _mapFailure(failure));

  bool isCoolingDown(String host) => _tracker.isCoolingDown(host);

  List<String> order(Iterable<String> hosts) => _tracker.order(hosts);

  List<String> orderUrls(Iterable<String> urls) => _tracker.orderUrls(urls);

  Future<T> singleFlight<T>(String key, Future<T> Function() operation) =>
      _tracker.singleFlight(key, operation);
}

final jmImageHealth = JmImageHealth(baseCooldown: const Duration(minutes: 2));
