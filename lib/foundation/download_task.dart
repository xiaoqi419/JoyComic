/// Persistent chapter download model and guarded state machine.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Stable identity of one downloadable chapter.
class DownloadIdentity {
  final String sourceKey;
  final String comicId;
  final String chapterId;

  const DownloadIdentity(this.sourceKey, this.comicId, this.chapterId);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is DownloadIdentity &&
          sourceKey == other.sourceKey &&
          comicId == other.comicId &&
          chapterId == other.chapterId;

  @override
  int get hashCode => Object.hash(sourceKey, comicId, chapterId);

  @override
  String toString() => '$sourceKey/$comicId/$chapterId';
}

/// Runtime and persisted state of a chapter download.
enum DownloadStatus { pending, downloading, paused, completed, failed }

/// One chapter-level download task.
class DownloadTask {
  final int? id;
  final String comicId;
  final String sourceKey;
  final String chapterId;
  final String title;
  final String coverUrl;
  final String chapterTitle;
  List<String> pageUrls;
  int completedCount;
  String? directory;
  String? legacyFilePath;
  String? errorMessage;
  DownloadStatus status;
  final DateTime createdAt;
  DateTime updatedAt;

  DownloadTask({
    this.id,
    required this.comicId,
    required this.sourceKey,
    required this.chapterId,
    this.title = '',
    this.coverUrl = '',
    this.chapterTitle = '',
    List<String>? pageUrls,
    this.completedCount = 0,
    this.directory,
    this.legacyFilePath,
    this.errorMessage,
    this.status = DownloadStatus.pending,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) : pageUrls = List<String>.unmodifiable(pageUrls ?? const <String>[]),
       createdAt = createdAt ?? DateTime.now(),
       updatedAt = updatedAt ?? createdAt ?? DateTime.now();

  DownloadIdentity get identity =>
      DownloadIdentity(sourceKey, comicId, chapterId);

  double get progress {
    if (pageUrls.isEmpty) return status == DownloadStatus.completed ? 1 : 0;
    return (completedCount / pageUrls.length).clamp(0.0, 1.0);
  }

  /// Compatibility aliases for older widgets/call sites.
  String get cover => coverUrl;
  String get fileName => chapterTitle;
  String? get filePath => directory;
  String get url => pageUrls.isEmpty ? '' : pageUrls.first;

  bool canTransitionTo(DownloadStatus next) {
    return switch (status) {
      DownloadStatus.pending => next == DownloadStatus.downloading,
      DownloadStatus.downloading =>
        next == DownloadStatus.paused ||
            next == DownloadStatus.completed ||
            next == DownloadStatus.failed,
      DownloadStatus.paused ||
      DownloadStatus.failed => next == DownloadStatus.downloading,
      DownloadStatus.completed => false,
    };
  }

  /// Applies a legal state transition or rejects it without mutating the task.
  void transitionTo(DownloadStatus next) {
    if (!canTransitionTo(next)) {
      throw StateError(
        'Illegal download transition: ${status.name} -> ${next.name}',
      );
    }
    status = next;
    updatedAt = DateTime.now();
  }

  /// Deterministic filename keeps URL order stable across restarts.
  static String pageFileName(int index, String url) {
    final path = Uri.tryParse(url)?.path ?? url;
    var extension = p.extension(path).toLowerCase();
    if (!const <String>{
      '.jpg',
      '.jpeg',
      '.png',
      '.webp',
      '.gif',
    }.contains(extension)) {
      extension = '.jpg';
    }
    return '${(index + 1).toString().padLeft(6, '0')}$extension';
  }

  List<String> get localPagePaths {
    final root = directory;
    if (root == null || root.isEmpty) return const <String>[];
    return <String>[
      for (var index = 0; index < pageUrls.length; index++)
        p.join(root, pageFileName(index, pageUrls[index])),
    ];
  }

  factory DownloadTask.fromRow(Map<String, Object?> row) {
    final rawUrls = row['page_urls'];
    List<String> urls = const <String>[];
    if (rawUrls is String && rawUrls.isNotEmpty) {
      try {
        urls = (jsonDecode(rawUrls) as List<dynamic>).cast<String>();
      } catch (_) {
        urls = const <String>[];
      }
    }
    return DownloadTask(
      id: row['id'] as int?,
      comicId: (row['comic_id'] as String?) ?? '',
      sourceKey: (row['source_key'] as String?) ?? '',
      chapterId: (row['chapter_id'] as String?) ?? '',
      title: (row['title'] as String?) ?? '',
      coverUrl: (row['cover_url'] as String?) ?? '',
      chapterTitle: (row['chapter_title'] as String?) ?? '',
      pageUrls: urls,
      completedCount: (row['completed_count'] as int?) ?? 0,
      directory: row['directory'] as String?,
      legacyFilePath: row['legacy_file_path'] as String?,
      errorMessage: row['error_message'] as String?,
      status: DownloadStatus.values.firstWhere(
        (value) => value.name == row['status'],
        orElse: () => DownloadStatus.pending,
      ),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (row['created_at'] as int?) ?? 0,
      ),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        (row['updated_at'] as int?) ?? 0,
      ),
    );
  }

  Map<String, Object?> toRow() => <String, Object?>{
    if (id != null) 'id': id,
    'comic_id': comicId,
    'source_key': sourceKey,
    'chapter_id': chapterId,
    'title': title,
    'cover_url': coverUrl,
    'chapter_title': chapterTitle,
    'page_urls': jsonEncode(pageUrls),
    'completed_count': completedCount,
    'directory': directory ?? '',
    'legacy_file_path': legacyFilePath,
    'error_message': errorMessage,
    'status': status.name,
    'created_at': createdAt.millisecondsSinceEpoch,
    'updated_at': updatedAt.millisecondsSinceEpoch,
  };
}

/// Backwards-compatible name used by the original download page.
typedef DownloadItem = DownloadTask;

bool _hasSupportedImageMagic(List<int> headerBytes) {
  // JPEG
  if (headerBytes.length >= 2 &&
      headerBytes[0] == 0xFF &&
      headerBytes[1] == 0xD8) {
    return true;
  }
  // PNG
  if (headerBytes.length >= 8 &&
      headerBytes[0] == 0x89 &&
      headerBytes[1] == 0x50 &&
      headerBytes[2] == 0x4E &&
      headerBytes[3] == 0x47 &&
      headerBytes[4] == 0x0D &&
      headerBytes[5] == 0x0A &&
      headerBytes[6] == 0x1A &&
      headerBytes[7] == 0x0A) {
    return true;
  }
  // GIF87a / GIF89a
  if (headerBytes.length >= 6 &&
      headerBytes[0] == 0x47 &&
      headerBytes[1] == 0x49 &&
      headerBytes[2] == 0x46 &&
      headerBytes[3] == 0x38 &&
      (headerBytes[4] == 0x37 || headerBytes[4] == 0x39) &&
      headerBytes[5] == 0x61) {
    return true;
  }
  // WebP (RIFF....WEBP)
  if (headerBytes.length >= 12 &&
      headerBytes[0] == 0x52 &&
      headerBytes[1] == 0x49 &&
      headerBytes[2] == 0x46 &&
      headerBytes[3] == 0x46 &&
      headerBytes[8] == 0x57 &&
      headerBytes[9] == 0x45 &&
      headerBytes[10] == 0x42 &&
      headerBytes[11] == 0x50) {
    return true;
  }
  // BMP (`BM`)
  if (headerBytes.length >= 2 &&
      headerBytes[0] == 0x42 &&
      headerBytes[1] == 0x4D) {
    return true;
  }
  // AVIF / HEIF (`....ftyp` + avif/avis/mif1/heic/heix)
  if (headerBytes.length >= 12 &&
      headerBytes[4] == 0x66 &&
      headerBytes[5] == 0x74 &&
      headerBytes[6] == 0x79 &&
      headerBytes[7] == 0x70 &&
      ((headerBytes[8] == 0x61 &&
              headerBytes[9] == 0x76 &&
              headerBytes[10] == 0x69) ||
          (headerBytes[8] == 0x6D &&
              headerBytes[9] == 0x69 &&
              headerBytes[10] == 0x66 &&
              headerBytes[11] == 0x31) ||
          (headerBytes[8] == 0x68 &&
              headerBytes[9] == 0x65 &&
              headerBytes[10] == 0x69))) {
    return true;
  }
  return false;
}

bool _looksLikePrintableText(String text) {
  if (text.trim().isEmpty) return true;
  for (final rune in text.runes) {
    if (rune == 0x09 || rune == 0x0A || rune == 0x0D) continue;
    if (rune < 0x20 || rune == 0x7F) return false;
  }
  return true;
}

List<int> _trimIncompleteTrailingUtf8(List<int> bytes) {
  if (bytes.isEmpty) return bytes;
  var idx = bytes.length - 1;
  var contCount = 0;
  while (idx >= 0 && contCount < 3 && (bytes[idx] & 0xC0) == 0x80) {
    contCount++;
    idx--;
  }
  if (idx >= 0 && bytes[idx] >= 0xC0) {
    final lead = bytes[idx];
    final expectedLen = lead >= 0xF0
        ? 4
        : lead >= 0xE0
        ? 3
        : 2;
    if (bytes.length - idx < expectedLen) {
      return bytes.sublist(0, idx);
    }
  }
  return bytes;
}

bool _hasLeadingAsciiErrorMarker(List<int> bytes) {
  final asciiUnits = <int>[];
  for (final b in bytes) {
    if (b >= 0x80 || (b < 0x20 && b != 0x09 && b != 0x0A && b != 0x0D)) {
      break;
    }
    asciiUnits.add(b);
  }
  if (asciiUnits.isEmpty) return false;
  final prefix = String.fromCharCodes(asciiUnits).trimLeft().toLowerCase();
  return prefix.startsWith('<!doctype') ||
      prefix.startsWith('<html') ||
      prefix.startsWith('<?xml') ||
      prefix.startsWith('<head') ||
      prefix.startsWith('<body') ||
      prefix.startsWith('<script') ||
      prefix.startsWith('<svg') ||
      prefix.startsWith('{') ||
      prefix.startsWith('[');
}

/// Returns whether leading file bytes look like an HTML/XML/JSON or plain-text
/// error response rather than an encoded image payload (handling UTF-8 and
/// UTF-16 BOM prefixes as well as UTF-8 multi-byte characters split across the
/// leading header read boundary).
bool looksLikeOfflineMarkupError(List<int> headerBytes) {
  if (headerBytes.isEmpty) return true;
  if (_hasSupportedImageMagic(headerBytes)) return false;

  final String text;
  try {
    if (headerBytes.length >= 3 &&
        headerBytes[0] == 0xEF &&
        headerBytes[1] == 0xBB &&
        headerBytes[2] == 0xBF) {
      text = utf8.decode(
        _trimIncompleteTrailingUtf8(headerBytes.sublist(3)),
        allowMalformed: false,
      );
    } else if (headerBytes.length >= 4 &&
        headerBytes[0] == 0xFF &&
        headerBytes[1] == 0xFE) {
      final units = <int>[];
      for (var i = 2; i + 1 < headerBytes.length; i += 2) {
        units.add(headerBytes[i] | (headerBytes[i + 1] << 8));
      }
      text = String.fromCharCodes(units);
    } else if (headerBytes.length >= 4 &&
        headerBytes[0] == 0xFE &&
        headerBytes[1] == 0xFF) {
      final units = <int>[];
      for (var i = 2; i + 1 < headerBytes.length; i += 2) {
        units.add((headerBytes[i] << 8) | headerBytes[i + 1]);
      }
      text = String.fromCharCodes(units);
    } else {
      text = utf8.decode(
        _trimIncompleteTrailingUtf8(headerBytes),
        allowMalformed: false,
      );
    }
  } on FormatException {
    return _hasLeadingAsciiErrorMarker(
      headerBytes.length >= 3 &&
              headerBytes[0] == 0xEF &&
              headerBytes[1] == 0xBB &&
              headerBytes[2] == 0xBF
          ? headerBytes.sublist(3)
          : headerBytes,
    );
  }
  final prefix = text.trimLeft().toLowerCase();
  if (prefix.startsWith('<!doctype') ||
      prefix.startsWith('<html') ||
      prefix.startsWith('<?xml') ||
      prefix.startsWith('<head') ||
      prefix.startsWith('<body') ||
      prefix.startsWith('<script') ||
      prefix.startsWith('<svg') ||
      prefix.startsWith('{') ||
      prefix.startsWith('[')) {
    return true;
  }
  return _looksLikePrintableText(text);
}

bool _containsSubsequence(List<int> haystack, List<int> needle) {
  if (needle.isEmpty || haystack.length < needle.length) return false;
  for (var i = 0; i <= haystack.length - needle.length; i++) {
    var matched = true;
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        matched = false;
        break;
      }
    }
    if (matched) return true;
  }
  return false;
}

bool _endsWithGifTrailer(List<int> tailBytes) {
  for (var i = tailBytes.length - 1; i >= 0; i--) {
    final b = tailBytes[i];
    if (b == 0) continue;
    return b == 0x3B;
  }
  return false;
}

bool _looksLikeTruncatedImageContainer(
  int fileLength,
  List<int> headerBytes,
  List<int> tailBytes,
) {
  // JPEG SOI (`FF D8`) must end cleanly with an EOI marker (`FF D9`).
  if (headerBytes.length >= 2 &&
      headerBytes[0] == 0xFF &&
      headerBytes[1] == 0xD8) {
    if (fileLength < 12) return true;
    return !_containsSubsequence(tailBytes, const <int>[0xFF, 0xD9]);
  }
  // PNG signature must end with an IEND chunk (`49 45 4E 44`).
  if (headerBytes.length >= 8 &&
      headerBytes[0] == 0x89 &&
      headerBytes[1] == 0x50 &&
      headerBytes[2] == 0x4E &&
      headerBytes[3] == 0x47 &&
      headerBytes[4] == 0x0D &&
      headerBytes[5] == 0x0A &&
      headerBytes[6] == 0x1A &&
      headerBytes[7] == 0x0A) {
    if (fileLength < 24) return true;
    return !_containsSubsequence(tailBytes, const <int>[0x49, 0x45, 0x4E, 0x44]);
  }
  // GIF87a / GIF89a must be at least header+screen+image+trailer and end with `;` (0x3B).
  if (headerBytes.length >= 6 &&
      headerBytes[0] == 0x47 &&
      headerBytes[1] == 0x49 &&
      headerBytes[2] == 0x46 &&
      headerBytes[3] == 0x38 &&
      (headerBytes[4] == 0x37 || headerBytes[4] == 0x39) &&
      headerBytes[5] == 0x61) {
    if (fileLength < 14) return true;
    return !_endsWithGifTrailer(tailBytes);
  }
  // WebP (`RIFF....WEBP`) must contain at least its declared RIFF payload size.
  if (headerBytes.length >= 12 &&
      headerBytes[0] == 0x52 &&
      headerBytes[1] == 0x49 &&
      headerBytes[2] == 0x46 &&
      headerBytes[3] == 0x46 &&
      headerBytes[8] == 0x57 &&
      headerBytes[9] == 0x45 &&
      headerBytes[10] == 0x42 &&
      headerBytes[11] == 0x50) {
    if (fileLength < 16) return true;
    final riffPayloadSize =
        headerBytes[4] |
        (headerBytes[5] << 8) |
        (headerBytes[6] << 16) |
        (headerBytes[7] << 24);
    if (riffPayloadSize + 8 > fileLength) return true;
  }
  return false;
}

/// Synchronously checks whether [file] exists, is non-empty, does not begin
/// with HTML/XML markup, and is not an obviously truncated image container.
bool isUsableOfflinePageFileSync(File file) {
  try {
    if (!file.existsSync()) return false;
    final length = file.lengthSync();
    if (length <= 0) return false;
    final headerLength = length < 64 ? length : 64;
    final tailStart = length > 64 ? length - 64 : 0;
    final tailLength = length - tailStart;
    final raf = file.openSync();
    try {
      final headerBytes = raf.readSync(headerLength);
      if (looksLikeOfflineMarkupError(headerBytes)) return false;
      final List<int> tailBytes;
      if (tailStart == 0 && tailLength <= headerBytes.length) {
        tailBytes = headerBytes;
      } else {
        raf.setPositionSync(tailStart);
        tailBytes = raf.readSync(tailLength);
      }
      return !_looksLikeTruncatedImageContainer(length, headerBytes, tailBytes);
    } finally {
      raf.closeSync();
    }
  } on FileSystemException {
    return false;
  }
}

/// Asynchronously checks whether [file] exists, is non-empty, does not begin
/// with HTML/XML markup, and is not an obviously truncated image container.
Future<bool> isUsableOfflinePageFile(File file) async {
  try {
    if (!await file.exists()) return false;
    final length = await file.length();
    if (length <= 0) return false;
    final headerLength = length < 64 ? length : 64;
    final headerBytes = <int>[];
    await for (final chunk in file.openRead(0, headerLength)) {
      headerBytes.addAll(chunk);
      if (headerBytes.length >= headerLength) break;
    }
    if (looksLikeOfflineMarkupError(headerBytes)) return false;
    final tailStart = length > 64 ? length - 64 : 0;
    final List<int> tailBytes;
    if (tailStart == 0) {
      tailBytes = headerBytes;
    } else {
      final tailCollected = <int>[];
      await for (final chunk in file.openRead(tailStart, length)) {
        tailCollected.addAll(chunk);
      }
      tailBytes = tailCollected;
    }
    return !_looksLikeTruncatedImageContainer(length, headerBytes, tailBytes);
  } on FileSystemException {
    return false;
  }
}
