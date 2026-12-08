/// 阅读器领域的“漫画阅读态” DTO。
library;

import 'dart:io';

import '../../../comic_source/detail_models.dart';
import '../../../database/read_record_helper.dart';
import '../../../foundation/download_task.dart';

/// 阅读器源类型：网络实时取图 vs 本地已下载图。
enum ReaderType { network, local }

/// 阅读器领域的单个章节。
class ReaderChapter {
  final String id;
  final int order;
  final String name;

  const ReaderChapter({
    required this.id,
    required this.order,
    required this.name,
  });

  static List<ReaderChapter> fromComicChapters(List<ComicChapter> chapters) {
    if (chapters.isEmpty) return const <ReaderChapter>[];
    return List<ReaderChapter>.unmodifiable([
      for (final chapter in chapters)
        ReaderChapter(
          id: chapter.id,
          order: chapter.order,
          name: chapter.title.trim().isEmpty
              ? '第${chapter.order}话'
              : chapter.title,
        ),
    ]);
  }

  static List<ReaderChapter> fromChapterMap(Map<String, String>? chapters) {
    if (chapters == null || chapters.isEmpty) return const [];
    final list = <ReaderChapter>[];
    var order = 1;
    chapters.forEach((id, name) {
      list.add(
        ReaderChapter(
          id: id,
          order: order,
          name: name.isEmpty ? '第$order话' : name,
        ),
      );
      order++;
    });
    return list;
  }

  static ReaderChapter singleChapter() =>
      const ReaderChapter(id: '', order: 1, name: '全本');
}

/// 进阅读器前的初始快照以及写入阅读历史所需的完整漫画元数据。
typedef OfflineDownloadIntegrity = ({
  int missingCount,
  int emptyCount,
  bool isComplete,
});

/// Inspects every expected offline page file on disk to detect missing or zero-byte pages.
OfflineDownloadIntegrity inspectOfflineDownloadFiles(DownloadTask task) {
  if (task.status != DownloadStatus.completed ||
      task.localPagePaths.isEmpty ||
      task.localPagePaths.length != task.pageUrls.length) {
    final diff = task.pageUrls.length - task.localPagePaths.length;
    return (
      missingCount: diff > 0 ? diff : 0,
      emptyCount: 0,
      isComplete: false,
    );
  }
  var missing = 0;
  var empty = 0;
  for (final path in task.localPagePaths) {
    final file = File(path);
    if (!file.existsSync()) {
      missing++;
    } else if (!isUsableOfflinePageFileSync(file)) {
      empty++;
    }
  }
  return (
    missingCount: missing,
    emptyCount: empty,
    isComplete: missing == 0 && empty == 0,
  );
}

/// Resolves [record] to an offline snapshot when a complete local chapter download exists.
ComicState resolveReadRecordState(
  ReadRecord record, {
  DownloadTask? Function(String sourceKey, String comicId, String chapterId)?
      findDownload,
}) {
  if (findDownload != null && record.chapterId.trim().isNotEmpty) {
    final task = findDownload(record.source, record.comic, record.chapterId);
    if (task != null && inspectOfflineDownloadFiles(task).isComplete) {
      return ComicState.fromDownload(
        task,
        initialPageNo: record.pageNo,
        author: record.author,
      );
    }
  }
  return ComicState.fromReadRecord(record);
}

class ComicState {
  final String id;
  final String title;
  final String coverUrl;
  final String author;
  final List<ReaderChapter> chapters;
  final ReaderChapter chapter;
  final int pageNo;
  final ReaderType type;
  final String sourceKey;
  final List<String> localPagePaths;

  const ComicState({
    required this.id,
    required this.title,
    this.coverUrl = '',
    this.author = '',
    required this.chapters,
    required this.chapter,
    required this.pageNo,
    required this.sourceKey,
    this.type = ReaderType.network,
    this.localPagePaths = const <String>[],
  });

  /// Builds a one-chapter offline reader snapshot from a completed task.
  factory ComicState.fromDownload(
    DownloadTask task, {
    int initialPageNo = 0,
    String author = '',
  }) {
    if (task.status != DownloadStatus.completed ||
        task.localPagePaths.isEmpty ||
        task.localPagePaths.length != task.pageUrls.length) {
      throw StateError('Only a completed download can be opened offline');
    }
    final integrity = inspectOfflineDownloadFiles(task);
    if (!integrity.isComplete) {
      throw StateError(
        '本地离线文件缺失或已损坏（缺 ${integrity.missingCount} 页 / 空 ${integrity.emptyCount} 页），请重新下载',
      );
    }
    final chapter = ReaderChapter(
      id: task.chapterId,
      order: 1,
      name: task.chapterTitle.isEmpty ? '当前章节' : task.chapterTitle,
    );
    final safePage = initialPageNo.clamp(0, task.localPagePaths.length - 1);
    return ComicState(
      id: task.comicId,
      title: task.title,
      coverUrl: task.coverUrl,
      author: author,
      chapters: <ReaderChapter>[chapter],
      chapter: chapter,
      pageNo: safePage,
      sourceKey: task.sourceKey,
      type: ReaderType.local,
      localPagePaths: List<String>.unmodifiable(task.localPagePaths),
    );
  }

  /// 从本地历史恢复阅读器。历史只持久化当前章节，因此恢复列表包含该章节。
  factory ComicState.fromReadRecord(ReadRecord record) {
    final chapter = record.chapterId.isEmpty
        ? ReaderChapter.singleChapter()
        : ReaderChapter(
            id: record.chapterId,
            order: 1,
            name: record.chapterTitle.isEmpty ? '当前章节' : record.chapterTitle,
          );
    return ComicState(
      id: record.comic,
      title: record.title,
      coverUrl: record.cover,
      author: record.author,
      chapters: <ReaderChapter>[chapter],
      chapter: chapter,
      pageNo: record.pageNo < 0 ? 0 : record.pageNo,
      sourceKey: record.source,
    );
  }
}
