/// 通用封面图组件与跨源封面 ImageProvider 解析。
///
/// 统一封装封面加载的占位、错误态、微阴影、细边框、圆角、磁盘缓存
/// ([DiskImageCache])、多镜象 fallback、与防污染 DoH/TLS 路由。
/// 兼容扁平请求头 Map 与源适配器返回的结构化 `{'url', 'headers', 'fallbackUrls', 'cacheKey'}`。
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:joycomic/theme/app_theme_context.dart';

import '../../../comic_source/domain_discovery.dart';
import '../../../network/jm/jm_image.dart';
import '../../../network/picacg/picacg_media.dart';
import '../../../theme/app_radius.dart';
import '../../../theme/app_shadows.dart';
import '../../reader/utils/reader_image_provider.dart';

const Set<String> _nonHeaderConfigKeys = <String>{
  'url',
  'cacheKey',
  'fallbackUrls',
  'method',
  'transform',
};

/// Unwraps either a flat header map or a structured loading config map into
/// a clean `Map<String, String>` suitable for HTTP requests.
Map<String, String>? extractCoverHttpHeaders(Map<String, dynamic>? input) {
  if (input == null || input.isEmpty) return null;
  final nested = input['headers'];
  if (nested is Map) {
    final extracted = <String, String>{};
    for (final entry in nested.entries) {
      final k = entry.key?.toString().trim() ?? '';
      final v = entry.value;
      if (k.isNotEmpty && v != null && v is! Map && v is! List) {
        extracted[k] = v.toString();
      }
    }
    return extracted.isEmpty ? null : extracted;
  }
  final flat = <String, String>{};
  for (final entry in input.entries) {
    final k = entry.key.trim();
    final v = entry.value;
    if (k.isEmpty || _nonHeaderConfigKeys.contains(k)) continue;
    if (v != null && v is! Map && v is! List) {
      flat[k] = v.toString();
    }
  }
  return flat.isEmpty ? null : flat;
}

/// Resolves a unified, disk-cached, multi-CDN [ImageProvider] for any comic or
/// category cover URL across JM, PicACG, Htmanga, EH, nHentai, and Hitomi.
ImageProvider resolveCoverImageProvider({
  required String url,
  Map<String, dynamic>? configOrHeaders,
}) {
  final rawUrl = url.trim();
  final configUrl = configOrHeaders?['url'] is String
      ? (configOrHeaders!['url'] as String).trim()
      : '';
  final effectiveUrl = configUrl.isNotEmpty ? configUrl : rawUrl;
  final httpHeaders = extractCoverHttpHeaders(configOrHeaders);
  final explicitCacheKey = configOrHeaders?['cacheKey'] is String
      ? (configOrHeaders!['cacheKey'] as String).trim()
      : '';
  final explicitFallbacks = configOrHeaders?['fallbackUrls'] is List
      ? (configOrHeaders!['fallbackUrls'] as List)
            .map((e) => e?.toString().trim() ?? '')
            .where((e) => e.isNotEmpty)
            .toList(growable: false)
      : const <String>[];

  if (isJmImageUrl(effectiveUrl)) {
    final resolved = resolveJmCoverUrls(effectiveUrl);
    final fallbacks = <String>[
      for (final u in <String>[...resolved.fallbackUrls, ...explicitFallbacks])
        if (u != resolved.primaryUrl) u,
    ];
    return readerImageProvider(
      url: resolved.primaryUrl,
      cacheKey: explicitCacheKey.isNotEmpty
          ? explicitCacheKey
          : jmCoverCacheKey(effectiveUrl),
      fallbackUrls: fallbacks,
      headers: httpHeaders,
    );
  }

  if (isPicacgMediaUrl(effectiveUrl)) {
    final normalized = normalizePicacgMediaUrl(effectiveUrl);
    final fallbacks = <String>[
      ...picacgMediaFallbackUrls(
        effectiveUrl,
        excludeUrl: normalized,
        health: SourceDomainRegistry.instance.imageHealth('picacg'),
      ),
      for (final u in explicitFallbacks)
        if (u != normalized) u,
    ];
    final effectiveHeaders = (httpHeaders == null || httpHeaders.isEmpty)
        ? picacgImageHeaders()
        : httpHeaders;
    return readerImageProvider(
      url: normalized,
      cacheKey: explicitCacheKey.isNotEmpty
          ? explicitCacheKey
          : picacgCoverCacheKey(effectiveUrl),
      fallbackUrls: fallbacks,
      headers: effectiveHeaders,
    );
  }

  final fallbackCacheKey = explicitCacheKey.isNotEmpty
      ? explicitCacheKey
      : 'cover|$effectiveUrl';
  return readerImageProvider(
    url: effectiveUrl,
    cacheKey: fallbackCacheKey,
    fallbackUrls: explicitFallbacks,
    headers: httpHeaders,
  );
}

class ComicCover extends StatelessWidget {
  const ComicCover({
    super.key,
    required this.url,
    required this.width,
    this.aspectRatio = _kPortrait,
    this.radius = AppRadius.cover,
    this.elevation = true,
    this.border = true,
    this.fit = BoxFit.cover,
    this.headers,
    this.placeholder,
  });

  /// 竖版海报比例 3:4。
  static const double _kPortrait = 3 / 4;

  final String? url;
  final double width;
  final double aspectRatio;
  final double radius;
  final bool elevation;
  final bool border;
  final BoxFit fit;
  final Map<String, dynamic>? headers;
  final Widget? placeholder;

  bool get _isLocal => url != null && !url!.startsWith('http');

  @override
  Widget build(BuildContext context) {
    final height = width / aspectRatio;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final decodeWidthPx = (width * dpr).round().clamp(120, 720);

    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.all(Radius.circular(radius)),
        boxShadow: elevation ? AppShadows.coverElevation : null,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.all(Radius.circular(radius)),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: context.elevatedSurfaceColor,
            border: border
                ? Border.all(color: context.hairlineBorderColor, width: 0.75)
                : null,
          ),
          child: _image(height, decodeWidthPx),
        ),
      ),
    );
  }

  Widget _image(double height, int decodeWidthPx) {
    if (url == null || url!.isEmpty) {
      return placeholder ?? _Skeleton(height: height);
    }
    if (_isLocal) {
      return Image.file(
        File(url!),
        fit: fit,
        cacheWidth: decodeWidthPx,
        width: double.infinity,
        height: double.infinity,
        errorBuilder: (_, __, ___) => _Fallback(height),
      );
    }

    final provider = resolveCoverImageProvider(
      url: url!,
      configOrHeaders: headers,
    );
    return Image(
      image: ResizeImage.resizeIfNeeded(decodeWidthPx, null, provider),
      fit: fit,
      gaplessPlayback: true,
      width: double.infinity,
      height: double.infinity,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        if (wasSynchronouslyLoaded) return child;
        if (frame == null) {
          return Stack(
            fit: StackFit.expand,
            children: <Widget>[
              placeholder ?? _Skeleton(height: height),
              AnimatedOpacity(
                opacity: 0.0,
                duration: const Duration(milliseconds: 120),
                curve: Curves.easeOut,
                child: child,
              ),
            ],
          );
        }
        return child;
      },
      errorBuilder: (_, __, ___) => placeholder ?? _Fallback(height),
    );
  }
}

/// 加载占位底板（加载中展示中性纸面色块，不显示损坏图标）。
class _Skeleton extends StatelessWidget {
  const _Skeleton({required this.height});
  final double height;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      height: height,
      color: context.elevatedSurfaceColor,
    );
  }
}

class _Fallback extends StatelessWidget {
  const _Fallback(this.height);
  final double height;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      height: height,
      color: context.elevatedSurfaceColor,
      child: Center(
        child: Icon(
          Icons.broken_image_outlined,
          size: 24,
          color: context.tertiaryTextColor,
        ),
      ),
    );
  }
}
