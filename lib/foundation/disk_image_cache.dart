/// Persistent disk cache for decoded/descrambled reader and cover image bytes.
///
/// Stored under `<getApplicationCacheDirectory()>/joycomic_img_cache` so it is
/// naturally included in [CacheManager] size calculations and auto-cleanup.
library;

import 'dart:async' show unawaited;
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class DiskImageCache {
  DiskImageCache._() : _overrideDir = null;

  DiskImageCache.forTesting(Directory directory) : _overrideDir = directory;

  static final DiskImageCache instance = DiskImageCache._();

  final Directory? _overrideDir;
  Directory? _cacheDir;
  bool _unavailable = false;
  Future<Directory?>? _resolving;

  @visibleForTesting
  void setDirectoryForTesting(Directory? directory) {
    _cacheDir = directory;
    _unavailable = false;
    _resolving = null;
  }

  Future<Directory?> _resolveDir() async {
    if (_overrideDir != null) return _overrideDir;
    if (_cacheDir != null) return _cacheDir;
    if (_unavailable) return null;
    return _resolving ??= () async {
      try {
        final base = await getApplicationCacheDirectory().timeout(
          const Duration(milliseconds: 250),
        );
        final dir = Directory(p.join(base.path, 'joycomic_img_cache'));
        if (!await dir.exists()) {
          await dir.create(recursive: true);
        }
        _cacheDir = dir;
        return dir;
      } catch (_) {
        _unavailable = true;
        return null;
      } finally {
        _resolving = null;
      }
    }();
  }

  File _fileForKey(Directory dir, String cacheKey) {
    final digest = sha256.convert(utf8.encode(cacheKey)).toString();
    return File(p.join(dir.path, '$digest.img'));
  }

  Future<Uint8List?> read(String cacheKey) async {
    final clean = cacheKey.trim();
    if (clean.isEmpty) return null;
    try {
      final dir = await _resolveDir();
      if (dir == null) return null;
      final file = _fileForKey(dir, clean);
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) return null;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  static const int defaultMaxBytes = 512 * 1024 * 1024;
  static const int defaultPruneWriteInterval = 24;
  static const Duration _staleTempAge = Duration(minutes: 10);

  int maxBytes = defaultMaxBytes;
  int pruneWriteInterval = defaultPruneWriteInterval;
  int _writesSincePrune = 0;
  Future<int>? _pruneInFlight;

  /// Best-effort deletion; returns whether a cached file was removed.
  Future<bool> delete(String cacheKey) async {
    final clean = cacheKey.trim();
    if (clean.isEmpty) return false;
    try {
      final dir = await _resolveDir();
      if (dir == null) return false;
      final file = _fileForKey(dir, clean);
      if (!await file.exists()) return false;
      await file.delete();
      return true;
    } catch (_) {
      // Cache deletes are best-effort; never fail retries on filesystem errors.
      return false;
    }
  }

  Future<void> write(String cacheKey, Uint8List bytes) async {
    final clean = cacheKey.trim();
    if (clean.isEmpty || bytes.isEmpty) return;
    try {
      final dir = await _resolveDir();
      if (dir == null) return;
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final target = _fileForKey(dir, clean);
      final tmp = File('${target.path}.tmp.${DateTime.now().microsecondsSinceEpoch}');
      await tmp.writeAsBytes(bytes, flush: false);
      if (await target.exists()) {
        await target.delete();
      }
      await tmp.rename(target.path);
      _writesSincePrune += 1;
      if (_writesSincePrune >= pruneWriteInterval) {
        _writesSincePrune = 0;
        unawaited(pruneIfNeeded());
      }
    } catch (_) {
      // Cache writes are best-effort; never interrupt image display on I/O errors.
    }
  }

  /// Evicts oldest cached files so total disk usage stays within [maxBytes].
  /// Also removes orphaned `.tmp.` files older than 10 minutes.
  Future<int> pruneIfNeeded({int? maxBytes}) {
    final active = _pruneInFlight;
    if (active != null) return active;
    final limit = maxBytes ?? this.maxBytes;
    final future = _pruneInternal(limitBytes: limit);
    _pruneInFlight = future;
    future.whenComplete(() {
      if (identical(_pruneInFlight, future)) {
        _pruneInFlight = null;
      }
    });
    return future;
  }

  Future<int> _pruneInternal({required int limitBytes}) async {
    if (limitBytes < 0) return 0;
    try {
      final dir = await _resolveDir();
      if (dir == null || !await dir.exists()) return 0;

      final now = DateTime.now();
      final entries = <({File file, int size, DateTime modified})>[];
      var totalBytes = 0;

      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final stat = await entity.stat();
        final path = entity.path;
        if (path.contains('.tmp.')) {
          if (now.difference(stat.modified) > _staleTempAge) {
            try {
              await entity.delete();
            } catch (_) {}
          }
          continue;
        }
        entries.add((file: entity, size: stat.size, modified: stat.modified));
        totalBytes += stat.size;
      }

      if (totalBytes <= limitBytes) return 0;

      entries.sort((a, b) => a.modified.compareTo(b.modified));
      var evictedBytes = 0;
      for (final entry in entries) {
        if (totalBytes <= limitBytes) break;
        try {
          await entry.file.delete();
          totalBytes -= entry.size;
          evictedBytes += entry.size;
        } catch (_) {}
      }
      return evictedBytes;
    } catch (_) {
      return 0;
    }
  }
}
