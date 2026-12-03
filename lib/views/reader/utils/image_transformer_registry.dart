/// Pluggable registry for source-specific image byte transformers.
library;

import 'reader_image_provider.dart';

/// Factory building a byte transformer from structured `config['transform']`.
typedef ImageTransformerFactory = ReaderImageBytesTransformer? Function(
  Map<String, dynamic> params, {
  String? traceId,
});

ReaderImageBytesTransformer? _buildJmTransformer(
  Map<String, dynamic> params, {
  String? traceId,
}) {
  final episodeId = params['episodeId']?.toString() ?? '';
  final imageName = params['imageName']?.toString() ?? '';
  if (episodeId.isEmpty || imageName.isEmpty) {
    return null;
  }
  return jmReaderTransformer(
    episodeId: episodeId,
    imageName: imageName,
    traceId: traceId,
  );
}

/// Maps `config['transform']['type']` to a registered [ImageTransformerFactory].
///
/// Built-in transformers are registered by default so descriptor resolution
/// works without requiring full app source initialization, while additional
/// comic sources can register their own decoders dynamically.
class ImageTransformerRegistry {
  ImageTransformerRegistry._();

  static final Map<String, ImageTransformerFactory> _builtInFactories =
      <String, ImageTransformerFactory>{'jm': _buildJmTransformer};

  static final Map<String, ImageTransformerFactory> _factories =
      Map<String, ImageTransformerFactory>.of(_builtInFactories);

  /// Register or override a byte transformer factory for [type].
  static void register(String type, ImageTransformerFactory factory) {
    final normalized = type.trim();
    if (normalized.isEmpty) return;
    _factories[normalized] = factory;
  }

  /// Remove any registered factory for [type].
  static void unregister(String type) {
    _factories.remove(type.trim());
  }

  /// Whether a factory is currently registered for [type].
  static bool isRegistered(String type) => _factories.containsKey(type.trim());

  /// Restore the default built-in transformer set (primarily for tests).
  static void resetToBuiltIns() {
    _factories
      ..clear()
      ..addAll(_builtInFactories);
  }

  /// Resolve a byte transformer from `config['transform']`, if registered.
  static ReaderImageBytesTransformer? resolve(
    Object? transformConfig, {
    String? traceId,
  }) {
    if (transformConfig is! Map) return null;
    final type = transformConfig['type']?.toString().trim() ?? '';
    if (type.isEmpty) return null;

    final factory = _factories[type];
    if (factory == null) return null;

    final params = <String, dynamic>{};
    for (final entry in transformConfig.entries) {
      if (entry.key != null) {
        params[entry.key.toString()] = entry.value;
      }
    }
    return factory(params, traceId: traceId);
  }
}
