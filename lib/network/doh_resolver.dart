/// Generic DoH, built-in IP fallback, polluted-IP filtering, and
/// differential domain-block detection shared across all comic sources.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import '../foundation/log.dart';

/// Origin source tier for a resolved IP address.
enum DnsIpSource { hint, doh, system, builtin }

/// Result of resolving clean IPs for a single hostname.
class DnsResolutionResult {
  const DnsResolutionResult({
    required this.host,
    required this.ips,
    required this.sourcesByIp,
    this.pollutedIps = const <String>{},
  });

  final String host;
  final List<String> ips;
  final Map<String, DnsIpSource> sourcesByIp;
  final Set<String> pollutedIps;

  String? get primaryIp => ips.isEmpty ? null : ips.first;
}

/// DoH endpoint specification (all queried via standard DNS-JSON).
class DohProviderSpec {
  const DohProviderSpec({
    required this.name,
    required this.endpoint,
    this.directIp,
  });

  final String name;
  final String endpoint;
  final String? directIp;
}

const List<DohProviderSpec> defaultDohProviders = <DohProviderSpec>[
  DohProviderSpec(
    name: '1.1.1.1',
    endpoint: 'https://1.1.1.1/dns-query',
    directIp: '1.1.1.1',
  ),
  DohProviderSpec(
    name: 'cloudflare-dns',
    endpoint: 'https://cloudflare-dns.com/dns-query',
    directIp: '104.16.249.249',
  ),
  DohProviderSpec(
    name: 'dns.google',
    endpoint: 'https://dns.google/resolve',
    directIp: '8.8.8.8',
  ),
];

/// Built-in fallback IPv4 hints to survive local DNS poisoning.
const Map<String, List<String>> defaultBuiltinIpv4Hints = <String, List<String>>{
  'picacomic.com': <String>['172.66.173.71', '104.20.42.9'],
  'picaapi.picacomic.com': <String>['172.66.173.71', '104.20.42.9'],
  'picaapi.go2778.com': <String>['104.21.42.75', '172.67.159.59'],
  'sl2608p.top': <String>['104.21.45.238', '172.67.220.187'],
  'cloudflare-ech.com': <String>['104.18.10.118', '104.18.11.118'],
};

/// Built-in fallback IPv6 hints used only when [allowIpv6] is enabled.
const Map<String, List<String>> defaultBuiltinIpv6Hints = <String, List<String>>{
  'sl2608p.top': <String>[
    '2606:4700:3032::6815:2dee',
    '2606:4700:3031::ac43:dcbb',
  ],
  'cloudflare-ech.com': <String>[
    '2606:4700::6812:a76',
    '2606:4700::6812:b76',
  ],
  'picaapi.go2778.com': <String>[
    '2606:4700:3034::ac43:9f3b',
    '2606:4700:3030::6815:2a4b',
  ],
};

typedef SystemDnsLookup = Future<List<InternetAddress>> Function(String host);
typedef DohJsonFetcher = Future<List<String>> Function(
  DohProviderSpec provider,
  String host, {
  String recordType,
});

/// Generic anti-pollution DNS resolver with priority:
/// `hint` -> `doh` -> `system` -> `builtin`, deduplicated and filtered against
/// known `pollutedIps` and recently failed IPs.
class DomainDnsResolver {
  DomainDnsResolver({
    this.providers = defaultDohProviders,
    Map<String, List<String>>? builtinIpv4,
    Map<String, List<String>>? builtinIpv6,
    SystemDnsLookup? systemLookup,
    DohJsonFetcher? dohFetcher,
    DateTime Function()? clock,
    this.cacheTtl = const Duration(minutes: 10),
    this.failedIpCooldown = const Duration(minutes: 3),
    this.allowIpv6 = false,
  })  : _builtinIpv4 = <String, List<String>>{
          for (final entry in defaultBuiltinIpv4Hints.entries)
            entry.key.toLowerCase(): List<String>.of(entry.value),
          if (builtinIpv4 != null)
            for (final entry in builtinIpv4.entries)
              entry.key.toLowerCase(): List<String>.of(entry.value),
        },
        _builtinIpv6 = <String, List<String>>{
          for (final entry in defaultBuiltinIpv6Hints.entries)
            entry.key.toLowerCase(): List<String>.of(entry.value),
          if (builtinIpv6 != null)
            for (final entry in builtinIpv6.entries)
              entry.key.toLowerCase(): List<String>.of(entry.value),
        },
        _systemLookup = systemLookup ?? InternetAddress.lookup,
        _clock = clock ?? DateTime.now {
    _dohFetcher = dohFetcher ?? _defaultDohFetch;
  }

  static final DomainDnsResolver instance = DomainDnsResolver();

  final List<DohProviderSpec> providers;
  final Map<String, List<String>> _builtinIpv4;
  final Map<String, List<String>> _builtinIpv6;
  final SystemDnsLookup _systemLookup;
  late final DohJsonFetcher _dohFetcher;
  final DateTime Function() _clock;
  final Duration cacheTtl;
  final Duration failedIpCooldown;
  final bool allowIpv6;

  final Map<String, List<String>> _hintIps = <String, List<String>>{};
  final Map<String, Set<String>> _pollutedIps = <String, Set<String>>{};
  final Map<String, _CachedDohEntry> _dohCache = <String, _CachedDohEntry>{};
  final Map<String, Future<DnsResolutionResult>> _inflightResolve =
      <String, Future<DnsResolutionResult>>{};
  final Map<String, DateTime> _failedIps = <String, DateTime>{};
  final Set<String> _bypassHosts = <String>{};

  late final Dio _dohDio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 3),
      receiveTimeout: const Duration(seconds: 3),
      sendTimeout: const Duration(seconds: 3),
      responseType: ResponseType.plain,
      validateStatus: (status) => status != null && status >= 200 && status < 300,
    ),
  );

  String _norm(String host) => host.trim().toLowerCase();

  bool _isIpv6Literal(String ip) => ip.contains(':');

  /// Register or merge built-in fallback IPs for any domain at runtime.
  void registerBuiltinIps(
    String host, {
    List<String> ipv4 = const <String>[],
    List<String> ipv6 = const <String>[],
  }) {
    final key = _norm(host);
    if (key.isEmpty) return;
    if (ipv4.isNotEmpty) {
      final bucket = _builtinIpv4.putIfAbsent(key, () => <String>[]);
      for (final ip in ipv4) {
        final clean = ip.trim();
        if (clean.isNotEmpty && !bucket.contains(clean)) bucket.add(clean);
      }
    }
    if (ipv6.isNotEmpty) {
      final bucket = _builtinIpv6.putIfAbsent(key, () => <String>[]);
      for (final ip in ipv6) {
        final clean = ip.trim();
        if (clean.isNotEmpty && !bucket.contains(clean)) bucket.add(clean);
      }
    }
  }

  /// Inject externally discovered hint IPs and known polluted IPs for [host].
  void setHints(
    String host, {
    Iterable<String> ips = const <String>[],
    Iterable<String> pollutedIps = const <String>[],
  }) {
    final key = _norm(host);
    if (key.isEmpty) return;
    final clean = <String>[];
    for (final ip in ips) {
      final trimmed = ip.trim();
      if (trimmed.isNotEmpty && !clean.contains(trimmed)) {
        clean.add(trimmed);
      }
    }
    if (clean.isNotEmpty) {
      _hintIps[key] = clean;
    }
    if (pollutedIps.isNotEmpty) {
      final bucket = _pollutedIps.putIfAbsent(key, () => <String>{});
      for (final ip in pollutedIps) {
        final trimmed = ip.trim();
        if (trimmed.isNotEmpty) bucket.add(trimmed);
      }
    }
  }

  /// Ingests PicACG-compatible `/dns/resolve` payloads (`data.lines[host]`).
  ///
  /// Filters `pollutedIps` from `ips` before registering clean hints so any
  /// source exposing smart DNS lines automatically populates the resolver.
  int ingestSmartDnsPayload(Map<String, dynamic> payload) {
    final root = payload['data'] is Map
        ? Map<String, dynamic>.from(payload['data'] as Map)
        : payload;
    final lines = root['lines'];
    if (lines is! Map) return 0;

    var updated = 0;
    for (final entry in lines.entries) {
      final host = _norm(entry.key.toString());
      if (host.isEmpty || entry.value is! Map) continue;
      final line = Map<String, dynamic>.from(entry.value as Map);
      final rawIps = line['ips'] is List
          ? (line['ips'] as List).map((e) => e.toString().trim()).toList()
          : const <String>[];
      final rawPolluted = line['pollutedIps'] is List
          ? (line['pollutedIps'] as List)
              .map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toSet()
          : const <String>{};
      final cleanIps = filterCleanIps(rawIps, rawPolluted);
      setHints(host, ips: cleanIps, pollutedIps: rawPolluted);
      if (cleanIps.isNotEmpty || rawPolluted.isNotEmpty) {
        updated++;
      }
    }
    return updated;
  }

  /// Enables DoH/built-in direct-IP bypass for [host] after a transport failure.
  void activateBypass(String host) {
    final key = _norm(host);
    if (key.isNotEmpty && InternetAddress.tryParse(key) == null) {
      _bypassHosts.add(key);
    }
  }

  /// Whether direct-IP bypass should override OS/proxy DNS for [host].
  bool shouldBypassSystemDns(String host) {
    final key = _norm(host);
    if (key.isEmpty || InternetAddress.tryParse(key) != null) return false;
    return _bypassHosts.contains(key) || (_hintIps[key]?.isNotEmpty ?? false);
  }

  /// Mark an IP temporarily bad after connection/TLS failure so subsequent
  /// attempts rotate cleanly to other candidates and enable DoH bypass.
  void markIpFailed(String host, String ip) {
    final key = '${_norm(host)}|${ip.trim()}';
    activateBypass(host);
    if (ip.trim().isEmpty) return;
    _failedIps[key] = _clock().add(failedIpCooldown);
  }

  bool _isIpTemporarilyFailed(String host, String ip) {
    final key = '${_norm(host)}|${ip.trim()}';
    final until = _failedIps[key];
    if (until == null) return false;
    if (until.isAfter(_clock())) return true;
    _failedIps.remove(key);
    return false;
  }

  /// Pure clean-IP filter matching `SmartDnsLine.getCleanIps()`.
  List<String> filterCleanIps(
    Iterable<String> ips,
    Set<String> pollutedIps, {
    bool? allowIpv6Override,
  }) {
    final v6 = allowIpv6Override ?? allowIpv6;
    final out = <String>[];
    for (final raw in ips) {
      final ip = raw.trim();
      if (ip.isEmpty) continue;
      if (!v6 && _isIpv6Literal(ip)) continue;
      if (pollutedIps.contains(ip)) continue;
      if (!out.contains(ip)) out.add(ip);
    }
    return out;
  }

  /// Non-blocking synchronous lookup for fast connection overrides: returns the
  /// highest-priority cached hint, DoH, or built-in IP if already available.
  String? peekPreferredIp(String host) {
    final key = _norm(host);
    if (key.isEmpty || InternetAddress.tryParse(key) != null) return null;
    final polluted = _pollutedIps[key] ?? const <String>{};
    final now = _clock();

    Iterable<String> filter(Iterable<String> list) => filterCleanIps(
          list,
          polluted,
        ).where((ip) => !_isIpTemporarilyFailed(key, ip));

    final hints = filter(_hintIps[key] ?? const <String>[]);
    if (hints.isNotEmpty) return hints.first;

    final doh = _dohCache[key];
    if (doh != null && doh.expiresAt.isAfter(now)) {
      final cleanDoh = filter(doh.ips);
      if (cleanDoh.isNotEmpty) return cleanDoh.first;
    }

    final builtins = filter(<String>[
      ...(_builtinIpv4[key] ?? const <String>[]),
      if (allowIpv6) ...(_builtinIpv6[key] ?? const <String>[]),
    ]);
    if (builtins.isNotEmpty) return builtins.first;
    return null;
  }

  /// Full async resolution across `hint -> doh -> system -> builtin`, coalesced
  /// per hostname to prevent thundering herds during startup or failover.
  Future<DnsResolutionResult> resolve(
    String host, {
    bool includeSystem = true,
    bool forceRefreshDoh = false,
  }) {
    final key = _norm(host);
    if (key.isEmpty) {
      return Future<DnsResolutionResult>.value(
        const DnsResolutionResult(
          host: '',
          ips: <String>[],
          sourcesByIp: <String, DnsIpSource>{},
        ),
      );
    }
    if (!forceRefreshDoh) {
      final inflight = _inflightResolve[key];
      if (inflight != null) return inflight;
    }

    final future = () async {
      try {
        final polluted = _pollutedIps[key] ?? const <String>{};
        final ordered = <String>[];
        final sources = <String, DnsIpSource>{};

        void addAll(Iterable<String> candidates, DnsIpSource source) {
          for (final ip in filterCleanIps(candidates, polluted)) {
            if (_isIpTemporarilyFailed(key, ip)) continue;
            if (!sources.containsKey(ip)) {
              sources[ip] = source;
              ordered.add(ip);
            }
          }
        }

        // 1. HINT
        addAll(_hintIps[key] ?? const <String>[], DnsIpSource.hint);

        // 2. DoH (parallel 3-provider query with TTL cache)
        final dohIps = await _resolveViaDoh(
          key,
          forceRefresh: forceRefreshDoh,
        );
        addAll(dohIps, DnsIpSource.doh);

        // 3. SYSTEM DNS
        if (includeSystem) {
          try {
            final addresses = await _systemLookup(key).timeout(
              const Duration(seconds: 2),
              onTimeout: () => const <InternetAddress>[],
            );
            addAll(
              addresses.map((a) => a.address),
              DnsIpSource.system,
            );
          } catch (_) {
            // System DNS failure falls through cleanly to built-in hints.
          }
        }

        // 4. BUILTIN
        addAll(<String>[
          ...(_builtinIpv4[key] ?? const <String>[]),
          if (allowIpv6) ...(_builtinIpv6[key] ?? const <String>[]),
        ], DnsIpSource.builtin);

        return DnsResolutionResult(
          host: key,
          ips: List<String>.unmodifiable(ordered),
          sourcesByIp: Map<String, DnsIpSource>.unmodifiable(sources),
          pollutedIps: Set<String>.unmodifiable(polluted),
        );
      } finally {
        _inflightResolve.remove(key);
      }
    }();

    _inflightResolve[key] = future;
    return future;
  }

  /// Triggers background DoH resolution when no fresh cache entry exists so
  /// future requests have clean IPs ready without blocking the caller.
  void warmUpInBackground(String host) {
    final key = _norm(host);
    if (key.isEmpty || InternetAddress.tryParse(key) != null) return;
    final cached = _dohCache[key];
    if (cached != null && cached.expiresAt.isAfter(_clock())) return;
    unawaited(() async {
      try {
        await resolve(key);
      } catch (_) {
        // Warm-up failure is non-fatal.
      }
    }());
  }

  /// Runs [operation], and if a connection/timeout/TLS failure happens (often
  /// caused by ISP DNS poisoning), activates DoH/built-in clean-IP bypass for
  /// [uri.host], resolves a clean IP, and retries once.
  Future<T> runWithDohRetry<T>(
    Uri uri,
    Future<T> Function() operation, {
    bool enabled = true,
  }) async {
    try {
      return await operation();
    } on DioException catch (error) {
      if (!enabled || uri.host.isEmpty) rethrow;
      final retryable =
          error.type == DioExceptionType.connectionError ||
          error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.receiveTimeout ||
          error.type == DioExceptionType.sendTimeout ||
          error.type == DioExceptionType.unknown;
      if (!retryable) rethrow;
      final prev = peekPreferredIp(uri.host);
      if (prev != null && isBypassActiveForTest(uri.host)) {
        markIpFailed(uri.host, prev);
      } else {
        activateBypass(uri.host);
      }
      await resolve(uri.host, includeSystem: false, forceRefreshDoh: true);
      return operation();
    }
  }

  bool isBypassActiveForTest(String host) =>
      _bypassHosts.contains(_norm(host));

  Future<List<String>> _resolveViaDoh(
    String host, {
    required bool forceRefresh,
  }) async {
    final now = _clock();
    final cached = _dohCache[host];
    if (!forceRefresh && cached != null && cached.expiresAt.isAfter(now)) {
      return cached.ips;
    }

    final tasks = <Future<List<String>>>[
      for (final provider in providers) ...[
        _dohFetcher(provider, host, recordType: 'A')
            .catchError((_) => const <String>[]),
        if (allowIpv6)
          _dohFetcher(provider, host, recordType: 'AAAA')
              .catchError((_) => const <String>[]),
      ],
    ];
    final results = await Future.wait<List<String>>(tasks);
    final merged = <String>[];
    for (final list in results) {
      for (final ip in list) {
        final clean = ip.trim();
        if (clean.isNotEmpty &&
            InternetAddress.tryParse(clean) != null &&
            !merged.contains(clean)) {
          merged.add(clean);
        }
      }
    }
    if (merged.isNotEmpty) {
      _dohCache[host] = _CachedDohEntry(merged, now.add(cacheTtl));
    }
    return merged;
  }

  Future<List<String>> _defaultDohFetch(
    DohProviderSpec provider,
    String host, {
    String recordType = 'A',
  }) async {
    final uri = Uri.parse(provider.endpoint).replace(
      queryParameters: <String, String>{
        'name': host,
        'type': recordType,
      },
    );
    final response = await _dohDio.getUri<String>(
      uri,
      options: Options(
        headers: const <String, String>{
          'Accept': 'application/dns-json',
        },
      ),
    );
    final body = response.data;
    if (body == null || body.isEmpty) return const <String>[];
    final decoded = jsonDecode(body);
    if (decoded is! Map) return const <String>[];
    final answers = decoded['Answer'];
    if (answers is! List) return const <String>[];
    final out = <String>[];
    for (final answer in answers) {
      if (answer is! Map) continue;
      final type = answer['type'];
      // DNS RR types: 1 = A (IPv4), 28 = AAAA (IPv6).
      if (type != 1 && type != 28) continue;
      final data = answer['data']?.toString().trim() ?? '';
      if (InternetAddress.tryParse(data) != null) {
        out.add(data);
      }
    }
    return out;
  }
}

class _CachedDohEntry {
  const _CachedDohEntry(this.ips, this.expiresAt);
  final List<String> ips;
  final DateTime expiresAt;
}

/// Outcome of probing a target domain alongside an independent control URL.
enum BlockCheckStatus { reachable, domainBlocked, networkDown }

class BlockCheckResult {
  const BlockCheckResult({
    required this.status,
    this.targetLatencyMs,
    this.controlLatencyMs,
    this.targetError,
    this.controlError,
  });

  final BlockCheckStatus status;
  final int? targetLatencyMs;
  final int? controlLatencyMs;
  final String? targetError;
  final String? controlError;
}

typedef SimpleUrlProbe = Future<({bool ok, int? latencyMs, String? error})>
    Function(String url);

/// Differential domain-block detector: compares a target endpoint against a
/// control domain so offline networks aren't falsely flagged as SNI/DNS blocks.
class DifferentialBlockChecker {
  DifferentialBlockChecker({
    SimpleUrlProbe? probe,
    this.controlUrls = const <String>[
      'https://1.1.1.1/cdn-cgi/trace',
      'https://cloudflare-dns.com/cdn-cgi/trace',
    ],
  }) : _probe = probe ?? _defaultProbe;

  final SimpleUrlProbe _probe;
  final List<String> controlUrls;

  static final Dio _probeDio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 3),
      receiveTimeout: const Duration(seconds: 3),
      sendTimeout: const Duration(seconds: 3),
      validateStatus: (status) => status != null && status < 500,
    ),
  );

  static Future<({bool ok, int? latencyMs, String? error})> _defaultProbe(
    String url,
  ) async {
    final sw = Stopwatch()..start();
    try {
      final response = await _probeDio.head<void>(url);
      sw.stop();
      final ok = response.statusCode != null && response.statusCode! < 500;
      return (
        ok: ok,
        latencyMs: ok ? sw.elapsedMilliseconds : null,
        error: ok ? null : 'HTTP ${response.statusCode}',
      );
    } on DioException catch (e) {
      if (e.response?.statusCode == 405) {
        try {
          final response = await _probeDio.get<void>(
            url,
            options: Options(responseType: ResponseType.stream),
          );
          sw.stop();
          final ok = response.statusCode != null && response.statusCode! < 500;
          return (
            ok: ok,
            latencyMs: ok ? sw.elapsedMilliseconds : null,
            error: ok ? null : 'HTTP ${response.statusCode}',
          );
        } catch (inner) {
          sw.stop();
          return (ok: false, latencyMs: null, error: inner.toString());
        }
      }
      sw.stop();
      return (ok: false, latencyMs: null, error: e.message ?? e.type.name);
    } catch (e) {
      sw.stop();
      return (ok: false, latencyMs: null, error: e.toString());
    }
  }

  Future<BlockCheckResult> check(String targetUrl) async {
    final targetFuture = _probe(targetUrl);
    final controlFuture = _probeFirstReachableControl();
    final target = await targetFuture;
    if (target.ok) {
      return BlockCheckResult(
        status: BlockCheckStatus.reachable,
        targetLatencyMs: target.latencyMs,
      );
    }
    final control = await controlFuture;
    if (control.ok) {
      return BlockCheckResult(
        status: BlockCheckStatus.domainBlocked,
        controlLatencyMs: control.latencyMs,
        targetError: target.error,
      );
    }
    Log.w(
      'Network sanity check failed for $targetUrl',
      error: 'target=${target.error} control=${control.error}',
    );
    return BlockCheckResult(
      status: BlockCheckStatus.networkDown,
      targetError: target.error,
      controlError: control.error,
    );
  }

  Future<({bool ok, int? latencyMs, String? error})>
  _probeFirstReachableControl() async {
    ({bool ok, int? latencyMs, String? error}) last = (
      ok: false,
      latencyMs: null,
      error: 'no-control',
    );
    for (final url in controlUrls) {
      final result = await _probe(url);
      if (result.ok) return result;
      last = result;
    }
    return last;
  }
}

/// Attaches TLS-safe DoH / hint / built-in clean-IP socket routing to a [Dio]
/// instance while keeping real HTTPS TLS, SNI, certificate validation, and
/// HTTP proxies working properly.
///
/// Only uses direct IP bypass when a host has explicit server hints or after a
/// prior transport failure activated bypass — preserving Clash/VPN/fake-IP DNS
/// on healthy setups. Always wraps `https://` connections in [SecureSocket].
/// Safe with mocked unit-test adapters: only wraps [IOHttpClientAdapter].
void attachResilientDns(
  Dio dio, {
  DomainDnsResolver? resolver,
}) {
  final adapter = dio.httpClientAdapter;
  if (adapter is! IOHttpClientAdapter) return;
  final dns = resolver ?? DomainDnsResolver.instance;
  final prevCreate = adapter.createHttpClient;
  adapter.createHttpClient = () {
    final client = prevCreate?.call() ?? HttpClient();
    client.connectionFactory =
        (Uri uri, String? proxyHost, int? proxyPort) async {
      final isHttps = uri.scheme.toLowerCase() == 'https';
      final defaultPort = isHttps ? 443 : 80;
      final targetPort = uri.hasPort && uri.port > 0 ? uri.port : defaultPort;

      // Proxy connections (HTTP CONNECT / HTTP proxy) must use a plain TCP
      // socket to the proxy host so HttpClient handles CONNECT & TLS itself.
      if (proxyHost != null && proxyHost.isNotEmpty) {
        return Socket.startConnect(proxyHost, proxyPort ?? targetPort);
      }

      final host = uri.host;
      if (dns.shouldBypassSystemDns(host)) {
        final preferred = dns.peekPreferredIp(host);
        if (preferred != null) {
          final addr = InternetAddress.tryParse(preferred);
          if (addr != null) {
            try {
              if (isHttps) {
                final tcpTask = await Socket.startConnect(addr, targetPort);
                final secureFuture = tcpTask.socket.then<Socket>(
                  (rawSocket) => SecureSocket.secure(
                    rawSocket,
                    host: host,
                  ),
                );
                return ConnectionTask.fromSocket<Socket>(
                  secureFuture,
                  tcpTask.cancel,
                );
              }
              return Socket.startConnect(addr, targetPort);
            } catch (_) {
              dns.markIpFailed(host, preferred);
            }
          }
        }
      }

      if (isHttps) {
        return SecureSocket.startConnect(host, targetPort);
      }
      return Socket.startConnect(host, targetPort);
    };
    return client;
  };
}
