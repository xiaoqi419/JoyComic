/// Offline chapter-to-PDF exporter (pure Dart).
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'download_task.dart';

const Set<String> _imageExtensions = <String>{
  '.jpg',
  '.jpeg',
  '.png',
  '.webp',
  '.gif',
};

/// Exports an ordered list of local image files into a single PDF at [outputFile].
Future<File> exportImagesToPdf({
  required List<File> imageFiles,
  required File outputFile,
  String? title,
}) async {
  if (imageFiles.isEmpty) {
    throw StateError('没有可导出的离线图片文件');
  }

  final document = pw.Document(title: title);
  var addedPages = 0;

  for (final file in imageFiles) {
    if (!await file.exists()) continue;
    final rawBytes = await file.readAsBytes();
    if (rawBytes.isEmpty) continue;

    final decoded = img.decodeImage(rawBytes);
    if (decoded == null || decoded.width <= 0 || decoded.height <= 0) continue;

    final ext = p.extension(file.path).toLowerCase();
    final Uint8List pdfImageBytes;
    if (ext == '.jpg' || ext == '.jpeg' || ext == '.png') {
      pdfImageBytes = rawBytes;
    } else {
      // PDF MemoryImage requires JPEG/PNG; transcode WebP/GIF lossy/frame-0 safely.
      pdfImageBytes = Uint8List.fromList(img.encodeJpg(decoded, quality: 90));
    }

    final pageFormat = PdfPageFormat(
      decoded.width.toDouble(),
      decoded.height.toDouble(),
      marginAll: 0,
    );
    final memImage = pw.MemoryImage(pdfImageBytes);
    document.addPage(
      pw.Page(
        pageFormat: pageFormat,
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.FullPage(
          ignoreMargins: true,
          child: pw.Image(memImage, fit: pw.BoxFit.contain),
        ),
      ),
    );
    addedPages++;
  }

  if (addedPages == 0) {
    throw StateError('未解码到任何有效的漫画页面图片');
  }

  if (!await outputFile.parent.exists()) {
    await outputFile.parent.create(recursive: true);
  }
  await outputFile.writeAsBytes(await document.save());
  return outputFile;
}

String _sanitizeFileName(String raw) {
  final cleaned = raw.trim().replaceAll(RegExp(r'[\\/:*?"<>|\r\n]+'), '_');
  return cleaned.isEmpty ? 'joycomic_export' : cleaned;
}

/// Resolves downloaded page images from [task] in order and writes a `.pdf` file.
Future<File> exportDownloadTaskToPdf(
  DownloadTask task, {
  Directory? outputDirectory,
}) async {
  final dirPath = task.directory;
  if (dirPath == null || dirPath.isEmpty) {
    throw StateError('该下载任务缺少本地目录');
  }
  final dir = Directory(dirPath);
  if (!await dir.exists()) {
    throw StateError('本地下载目录不存在');
  }

  final files = <File>[];
  final seen = <String>{};
  for (var i = 0; i < task.pageUrls.length; i++) {
    final candidate = File(
      p.join(dirPath, DownloadTask.pageFileName(i, task.pageUrls[i])),
    );
    if (await candidate.exists() && seen.add(p.normalize(candidate.path))) {
      files.add(candidate);
    }
  }

  if (files.isEmpty) {
    final entries = await dir.list(followLinks: false).toList();
    entries.sort((a, b) => a.path.compareTo(b.path));
    for (final entity in entries) {
      if (entity is! File) continue;
      final ext = p.extension(entity.path).toLowerCase();
      if (_imageExtensions.contains(ext) &&
          seen.add(p.normalize(entity.path))) {
        files.add(entity);
      }
    }
  }

  final targetDir = outputDirectory ?? await getTemporaryDirectory();
  final comicName = _sanitizeFileName(
    task.title.isEmpty ? task.comicId : task.title,
  );
  final chapterName = _sanitizeFileName(
    task.chapterTitle.isEmpty ? task.chapterId : task.chapterTitle,
  );
  final outFile = File(p.join(targetDir.path, '${comicName}_$chapterName.pdf'));
  return exportImagesToPdf(
    imageFiles: files,
    outputFile: outFile,
    title: '$comicName - $chapterName',
  );
}
