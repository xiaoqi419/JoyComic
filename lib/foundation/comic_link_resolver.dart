/// Resolves comic URLs or source-prefixed / numeric IDs across all 6 built-in sources.
library;

class ResolvedComicLink {
  const ResolvedComicLink({
    required this.sourceKey,
    required this.comicId,
    required this.displayLabel,
  });

  final String sourceKey;
  final String comicId;
  final String displayLabel;
}

final RegExp _ehUrlReg = RegExp(
  r'https?://e[x-]?hentai\.org/g/(\d+)/([0-9a-fA-F]+)',
  caseSensitive: false,
);
final RegExp _ehIdReg = RegExp(r'^(\d+)/([0-9a-fA-F]{6,})$');

final RegExp _nhUrlReg = RegExp(
  r'https?://nhentai\.net/g/(\d+)',
  caseSensitive: false,
);
final RegExp _nhIdReg = RegExp(
  r'^(?:nh|nhentai)\s*#?(\d+)$',
  caseSensitive: false,
);

final RegExp _hitomiUrlReg = RegExp(
  r'https?://hitomi\.la/[^\s]*-(\d+)\.html',
  caseSensitive: false,
);
final RegExp _hitomiIdReg = RegExp(
  r'^(?:hitomi:|hi)\s*#?(\d+)$',
  caseSensitive: false,
);

final RegExp _htmangaUrlReg = RegExp(
  r'https?://[^/\s]*wnacg[^/\s]*/photos-index-(?:aid|page)-(\d+)',
  caseSensitive: false,
);
final RegExp _htmangaIdReg = RegExp(
  r'^(?:wnacg:|ht)\s*#?(\d+)$',
  caseSensitive: false,
);

final RegExp _jmUrlReg = RegExp(
  r'https?://[^/\s]*(?:18comic|jmcomic)[^/\s]*/album/(\d+)',
  caseSensitive: false,
);
final RegExp _jmIdReg = RegExp(r'^jm\s*#?(\d+)$', caseSensitive: false);
final RegExp _bareDigitsReg = RegExp(r'^(\d+)$');

const Set<String> _numericIdSources = <String>{
  'jm',
  'nhentai',
  'hitomi',
  'htmanga',
};

/// Parses a URL, source-prefixed code (e.g. `JM1494761`, `nh512345`,
/// `301122/abcdef1234`), or bare numeric ID into `(sourceKey, comicId)`.
ResolvedComicLink? resolveComicLinkOrId(
  String rawInput, {
  String? preferredSourceKey,
}) {
  final text = rawInput.trim();
  if (text.isEmpty) return null;

  final ehUrl = _ehUrlReg.firstMatch(text);
  if (ehUrl != null) {
    final id = '${ehUrl.group(1)!}/${ehUrl.group(2)!}';
    return ResolvedComicLink(
      sourceKey: 'eh',
      comicId: id,
      displayLabel: 'E-Hentai $id',
    );
  }
  final ehId = _ehIdReg.firstMatch(text);
  if (ehId != null) {
    final id = '${ehId.group(1)!}/${ehId.group(2)!}';
    return ResolvedComicLink(
      sourceKey: 'eh',
      comicId: id,
      displayLabel: 'E-Hentai $id',
    );
  }

  final nhUrl = _nhUrlReg.firstMatch(text);
  if (nhUrl != null) {
    final id = nhUrl.group(1)!;
    return ResolvedComicLink(
      sourceKey: 'nhentai',
      comicId: id,
      displayLabel: 'nHentai #$id',
    );
  }
  final nhId = _nhIdReg.firstMatch(text);
  if (nhId != null) {
    final id = nhId.group(1)!;
    return ResolvedComicLink(
      sourceKey: 'nhentai',
      comicId: id,
      displayLabel: 'nHentai #$id',
    );
  }

  final hitomiUrl = _hitomiUrlReg.firstMatch(text);
  if (hitomiUrl != null) {
    final id = hitomiUrl.group(1)!;
    return ResolvedComicLink(
      sourceKey: 'hitomi',
      comicId: id,
      displayLabel: 'Hitomi #$id',
    );
  }
  final hitomiId = _hitomiIdReg.firstMatch(text);
  if (hitomiId != null) {
    final id = hitomiId.group(1)!;
    return ResolvedComicLink(
      sourceKey: 'hitomi',
      comicId: id,
      displayLabel: 'Hitomi #$id',
    );
  }

  final htUrl = _htmangaUrlReg.firstMatch(text);
  if (htUrl != null) {
    final id = htUrl.group(1)!;
    return ResolvedComicLink(
      sourceKey: 'htmanga',
      comicId: id,
      displayLabel: '绅士漫画 #$id',
    );
  }
  final htId = _htmangaIdReg.firstMatch(text);
  if (htId != null) {
    final id = htId.group(1)!;
    return ResolvedComicLink(
      sourceKey: 'htmanga',
      comicId: id,
      displayLabel: '绅士漫画 #$id',
    );
  }

  final jmUrl = _jmUrlReg.firstMatch(text);
  if (jmUrl != null) {
    final id = jmUrl.group(1)!;
    return ResolvedComicLink(
      sourceKey: 'jm',
      comicId: id,
      displayLabel: 'JM$id',
    );
  }
  final jmId = _jmIdReg.firstMatch(text);
  if (jmId != null) {
    final id = jmId.group(1)!;
    return ResolvedComicLink(
      sourceKey: 'jm',
      comicId: id,
      displayLabel: 'JM$id',
    );
  }

  final bare = _bareDigitsReg.firstMatch(text);
  if (bare != null) {
    final digits = bare.group(1)!;
    final hasExplicitSource =
        preferredSourceKey != null &&
        _numericIdSources.contains(preferredSourceKey);
    if (!hasExplicitSource && (digits.length < 4 || digits.length > 10)) {
      return null;
    }
    final targetSource = hasExplicitSource ? preferredSourceKey : 'jm';
    return ResolvedComicLink(
      sourceKey: targetSource,
      comicId: digits,
      displayLabel: targetSource == 'jm' ? 'JM$digits' : '$targetSource #$digits',
    );
  }

  return null;
}
