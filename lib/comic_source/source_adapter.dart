/// Pluggable comic source adapter contracts and metadata descriptors.
library;

import 'comic_source.dart';
import 'source_speed_test.dart';

/// Implementation strategy behind a registered comic source.
enum SourceAdapterKind {
  /// Compiled Dart adapter for sources with custom crypto, failover, or decoders.
  native,

  /// Declarative JSON rule adapter interpreted by the unified rule engine.
  rule,
}

/// Feature flags exposed by an adapter so UI and core layers stay source-agnostic.
class SourceCapabilities {
  const SourceCapabilities({
    this.supportsHome = false,
    this.supportsCategories = false,
    this.supportsSearch = false,
    this.supportsComments = false,
    this.supportsFavorites = false,
    this.requiresLogin = false,
    this.hasImageTransform = false,
  });

  final bool supportsHome;
  final bool supportsCategories;
  final bool supportsSearch;
  final bool supportsComments;
  final bool supportsFavorites;
  final bool requiresLogin;
  final bool hasImageTransform;
}

/// Static metadata describing a registered comic source adapter.
class SourceDescriptor {
  const SourceDescriptor({
    required this.key,
    required this.name,
    required this.version,
    required this.kind,
    this.description = '',
    this.capabilities = const SourceCapabilities(),
    this.removable = false,
  });

  final String key;
  final String name;
  final String version;
  final SourceAdapterKind kind;
  final String description;
  final SourceCapabilities capabilities;
  final bool removable;
}

/// Adapter plugin contract connecting a source implementation to the core engine.
abstract class ComicSourceAdapter {
  const ComicSourceAdapter();

  SourceDescriptor get descriptor;

  ComicSource buildSource();

  /// Optional runtime discovery hook (e.g., encrypted bootstrap feeds or smart
  /// DNS APIs) called before [SourceSpeedTester] probes [endpointCandidates].
  Future<void> discoverEndpoints() => Future<void>.value();

  /// Candidate API and image endpoints evaluated by [SourceSpeedTester].
  List<SourceEndpointCandidate> get endpointCandidates =>
      const <SourceEndpointCandidate>[];

  /// Apply the lowest-latency API/image URLs selected by [SourceSpeedTester].
  void applyFastestEndpoints(
    ComicSource source, {
    String? apiUrl,
    String? imageUrl,
  }) {}

  /// Register source-specific image byte decoders with [ImageTransformerRegistry].
  void registerTransformers() {}
}
