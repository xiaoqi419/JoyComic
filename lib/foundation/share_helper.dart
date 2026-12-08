/// Cross-platform system share helpers and comic share link builders.
library;

import 'package:flutter/material.dart';

/// Computes a compact, in-bounds `sharePositionOrigin` for iPadOS / iOS sheets.
///
/// UIKit rejects or misplaces popovers when `sharePositionOrigin` covers the
/// full screen (such as a `Scaffold` render box) or falls outside the viewport.
Rect? safeSharePositionOrigin(BuildContext? context) {
  if (context == null || !context.mounted) return null;
  final screenSize = MediaQuery.maybeSizeOf(context);
  final box = context.findRenderObject();
  final rawOrigin = (box is RenderBox && box.hasSize && !box.size.isEmpty)
      ? (box.localToGlobal(Offset.zero) & box.size)
      : null;

  if (screenSize == null || screenSize.isEmpty) return rawOrigin;

  final screenRect = Rect.fromLTWH(0, 0, screenSize.width, screenSize.height);
  final fallbackAnchor = Rect.fromCenter(
    center: Offset(screenSize.width / 2, screenSize.height / 2),
    width: 1,
    height: 1,
  );
  if (rawOrigin == null) return fallbackAnchor;

  if (rawOrigin.width >= screenSize.width * 0.9 &&
      rawOrigin.height >= screenSize.height * 0.9) {
    return fallbackAnchor;
  }

  final clamped = rawOrigin.intersect(screenRect);
  if (clamped.isEmpty || clamped.width <= 0 || clamped.height <= 0) {
    return fallbackAnchor;
  }
  return clamped;
}

/// Builds a canonical web link for sources with stable gallery URLs.
String? buildComicShareUrl(String sourceKey, String comicId) {
  final id = comicId.trim();
  if (id.isEmpty) return null;
  return switch (sourceKey.trim()) {
    'nhentai' => 'https://nhentai.net/g/$id/',
    'eh' => 'https://e-hentai.org/g/$id/',
    'hitomi' => 'https://hitomi.la/galleries/$id.html',
    'htmanga' => 'https://www.wnacg.com/photos-index-aid-$id.html',
    _ => null,
  };
}

/// Formats comic share text with readable source name, ID/code, and web link.
String buildComicShareText({
  required String sourceKey,
  required String sourceName,
  required String comicId,
  required String title,
  required String author,
}) {
  final displaySource = sourceName.trim().isEmpty
      ? sourceKey.trim()
      : sourceName.trim();
  final cleanId = comicId.trim();
  final idLabel = switch (sourceKey.trim()) {
    'jm' => 'JM$cleanId',
    'nhentai' => 'NH$cleanId',
    _ => cleanId,
  };
  final authorLabel = author.trim().isEmpty ? '未知作者' : author.trim();
  final url = buildComicShareUrl(sourceKey, cleanId);
  return <String>[
    title.trim(),
    '作者：$authorLabel',
    '来源：$displaySource',
    'ID：$idLabel',
    if (url != null) '链接：$url',
  ].join('\n');
}
