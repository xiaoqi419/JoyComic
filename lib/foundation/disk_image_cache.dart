/// Persistent disk cache for decoded/descrambled reader and cover image bytes.
///
/// Stored under `<getApplicationCacheDirectory()>/joycomic_img_cache` so it is
/// naturally included in [CacheManager] size calculations and auto-cleanup.
library;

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
    } catch (_) {
      // Cache writes are best-effort; never interrupt image display on I/O errors.
    }
  }
}
