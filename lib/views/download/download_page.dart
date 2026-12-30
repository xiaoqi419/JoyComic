/// Chapter download management and offline reading entry.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:joycomic/theme/app_theme_context.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../../comic_source/comic_source.dart';
import '../../foundation/download_manager.dart';
import '../../foundation/download_task.dart';
import '../../foundation/pdf_exporter.dart';
import '../../foundation/share_helper.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_safe_area.dart';
import '../../theme/app_spacing.dart';
import '../common/widgets/comic_cover.dart';
import '../common/widgets/empty_state.dart';
import '../reader/state/comic_state.dart';

class DownloadPage extends StatefulWidget {
  const DownloadPage({super.key});

  @override
  State<DownloadPage> createState() => _DownloadPageState();
}

class _DownloadPageState extends State<DownloadPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tab = TabController(length: 2, vsync: this);

  @override
  void dispose() {
    _tab.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: DownloadManager.instance,
      builder: (context, _) {
        final tasks = DownloadManager.instance.tasks;
        final active = tasks
            .where((task) => task.status != DownloadStatus.completed)
            .toList();
        final completed = tasks
            .where((task) => task.status == DownloadStatus.completed)
            .toList();
        return Scaffold(
          backgroundColor: context.pageBackground,
          appBar: AppBar(
            title: const Text('下载'),
            backgroundColor: context.pageBackground,
            bottom: TabBar(
              controller: _tab,
              indicatorColor: context.colorScheme.primary,
              labelColor: context.primaryTextColor,
              unselectedLabelColor: context.tertiaryTextColor,
              tabs: <Widget>[
                Tab(text: '任务 (${active.length})'),
                Tab(text: '已下载 (${completed.length})'),
              ],
            ),
          ),
          body: TabBarView(
            controller: _tab,
            children: <Widget>[
              _GroupedTaskList(tasks: active, completed: false),
              _GroupedTaskList(tasks: completed, completed: true),
            ],
          ),
        );
      },
    );
  }
}

class _GroupedTaskList extends StatelessWidget {
  const _GroupedTaskList({required this.tasks, required this.completed});

  final List<DownloadTask> tasks;
  final bool completed;

  @override
  Widget build(BuildContext context) {
    if (tasks.isEmpty) {
      return EmptyState(
        icon: completed
            ? Icons.download_done_rounded
            : Icons.downloading_rounded,
        title: completed ? '暂无已下载章节' : '暂无下载任务',
        subtitle: completed
            ? '在漫画详情页缓存章节后，可在这里离线阅读'
            : '开始下载的章节会实时显示在这里',
      );
    }
    final groups = <(String, String), List<DownloadTask>>{};
    for (final task in tasks) {
      groups
          .putIfAbsent((task.sourceKey, task.comicId), () => <DownloadTask>[])
          .add(task);
    }
    return ListView(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.md,
        bottomContentInset(context),
      ),
      children: <Widget>[
        for (final group in groups.values) _ComicDownloadGroup(tasks: group),
      ],
    );
  }
}

class _ComicDownloadGroup extends StatelessWidget {
  const _ComicDownloadGroup({required this.tasks});

  final List<DownloadTask> tasks;

  @override
  Widget build(BuildContext context) {
    final first = tasks.first;
    final source = ComicSource.find(first.sourceKey);
    final sourceName = source?.name ?? first.sourceKey;
    final headers = first.coverUrl.startsWith('http')
        ? source?.getThumbnailLoadingConfig?.call(first.coverUrl)
        : null;
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: context.surfaceColor,
        borderRadius: AppRadius.brCard,
        border: Border.all(color: context.hairlineBorderColor),
      ),
      child: ExpansionTile(
        initiallyExpanded: true,
        shape: const Border(),
        collapsedShape: const Border(),
        leading: ComicCover(
          url: first.coverUrl,
          width: 42,
          radius: AppRadius.sm,
          elevation: false,
          headers: headers,
        ),
        title: Text(
          first.title.isEmpty ? first.comicId : first.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: context.primaryTextColor,
            fontWeight: FontWeight.w600,
          ),
        ),
        subtitle: Text(
          '${tasks.length} 个章节 · $sourceName',
          style: TextStyle(
            color: context.tertiaryTextColor,
            fontSize: 12,
            fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
          ),
        ),
        children: <Widget>[for (final task in tasks) _TaskTile(task: task)],
      ),
    );
  }
}

class _TaskTile extends StatefulWidget {
  const _TaskTile({required this.task});

  final DownloadTask task;

  @override
  State<_TaskTile> createState() => _TaskTileState();
}

class _TaskTileState extends State<_TaskTile> {
  bool _exportingPdf = false;

  @override
  Widget build(BuildContext context) {
    final task = widget.task;
    final completed = task.status == DownloadStatus.completed;
    final integrity = completed ? inspectOfflineDownloadFiles(task) : null;
    final offlineReady = completed && (integrity?.isComplete ?? false);
    final hasFileError = completed && !offlineReady;
    return Slidable(
      key: ValueKey('download-task-${task.id ?? task.chapterId}'),
      endActionPane: ActionPane(
        motion: const DrawerMotion(),
        extentRatio: 0.25,
        children: [
          SlidableAction(
            onPressed: (_) => _showDeleteChoices(context),
            backgroundColor: context.colorScheme.error,
            foregroundColor: context.colorScheme.onError,
            icon: Icons.delete_outline_rounded,
            label: '删除',
          ),
        ],
      ),
      child: ListTile(
      onTap: completed ? () => _openOffline(context) : null,
      title: Text(
        task.chapterTitle.isEmpty ? task.chapterId : task.chapterTitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(color: context.primaryTextColor, fontSize: 14),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const SizedBox(height: 5),
          LinearProgressIndicator(
            value: task.progress,
            minHeight: 3,
            backgroundColor: context.elevatedSurfaceColor,
            color: hasFileError
                ? context.colorScheme.error
                : (offlineReady
                      ? context.successColor
                      : context.colorScheme.primary),
          ),
          const SizedBox(height: 4),
          Text(
            _statusText(task, integrity),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: (task.status == DownloadStatus.failed || hasFileError)
                  ? context.colorScheme.error
                  : context.tertiaryTextColor,
              fontSize: 11,
            ),
          ),
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (task.status == DownloadStatus.downloading)
            IconButton(
              tooltip: '暂停',
              onPressed: () {
                HapticFeedback.selectionClick();
                DownloadManager.instance.pause(task.id!);
              },
              icon: const Icon(Icons.pause_rounded),
            )
          else if (task.status == DownloadStatus.paused)
            IconButton(
              tooltip: '继续',
              onPressed: () {
                HapticFeedback.selectionClick();
                DownloadManager.instance.resume(task.id!);
              },
              icon: const Icon(Icons.play_arrow_rounded),
            )
          else if (task.status == DownloadStatus.failed)
            IconButton(
              tooltip: '重试',
              onPressed: () {
                HapticFeedback.selectionClick();
                DownloadManager.instance.retry(task.id!);
              },
              icon: Icon(
                Icons.refresh_rounded,
                color: context.colorScheme.error,
              ),
            )
          else if (hasFileError)
            IconButton(
              key: ValueKey('repair-download-${task.id ?? task.chapterId}'),
              tooltip: '补下缺页',
              onPressed: () {
                HapticFeedback.selectionClick();
                DownloadManager.instance.repair(task.id!);
              },
              icon: Icon(
                Icons.refresh_rounded,
                color: context.colorScheme.error,
              ),
            )
          else if (offlineReady)
            IconButton(
              key: ValueKey('export-pdf-${task.id ?? task.chapterId}'),
              tooltip: '导出并分享 PDF',
              onPressed: _exportingPdf
                  ? null
                  : () {
                      HapticFeedback.selectionClick();
                      _exportPdf(context);
                    },
              icon: _exportingPdf
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.picture_as_pdf_outlined, size: 20),
            ),
          IconButton(
            tooltip: '删除',
            onPressed: () => _showDeleteChoices(context),
            icon: Icon(
              Icons.more_vert_rounded,
              color: context.tertiaryTextColor,
            ),
          ),
        ],
      ),
    ),
    );
  }

  void _openOffline(BuildContext context) {
    try {
      context.push('/reader', extra: ComicState.fromDownload(widget.task));
    } on StateError catch (error) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.message.toString())));
    }
  }

  Future<void> _exportPdf(BuildContext context) async {
    if (_exportingPdf) return;
    final origin = safeSharePositionOrigin(context);
    setState(() => _exportingPdf = true);
    try {
      final pdfFile = await exportDownloadTaskToPdf(widget.task);
      final fileName = p.basename(pdfFile.path);
      await Share.shareXFiles(
        [XFile(pdfFile.path, mimeType: 'application/pdf', name: fileName)],
        subject: fileName,
        sharePositionOrigin: origin,
        fileNameOverrides: [fileName],
      );
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('导出 PDF 失败：$error')),
      );
    } finally {
      if (mounted) {
        setState(() => _exportingPdf = false);
      }
    }
  }

  Future<void> _showDeleteChoices(BuildContext context) async {
    final task = widget.task;
    final deleteFiles = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: context.surfaceColor,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Wrap(
          children: <Widget>[
            ListTile(
              leading: const Icon(Icons.playlist_remove_rounded),
              title: const Text('仅删除任务记录'),
              subtitle: const Text('保留已下载或临时文件'),
              onTap: () => Navigator.pop(context, false),
            ),
            ListTile(
              leading: Icon(
                Icons.delete_forever_rounded,
                color: context.colorScheme.error,
              ),
              title: const Text('删除任务和文件'),
              subtitle: const Text('本地章节文件将一并删除'),
              onTap: () => Navigator.pop(context, true),
            ),
          ],
        ),
      ),
    );
    if (deleteFiles == null) return;
    if (deleteFiles) {
      await DownloadManager.instance.deleteFiles(task.id!);
    } else {
      await DownloadManager.instance.deleteTask(task.id!);
    }
  }

  static String _statusText(
    DownloadTask task, [
    OfflineDownloadIntegrity? integrity,
  ]) {
    final count = '${task.completedCount}/${task.pageUrls.length} 页';
    if (task.status == DownloadStatus.completed &&
        integrity != null &&
        !integrity.isComplete) {
      return '离线缺页（缺 ${integrity.missingCount} / 损 ${integrity.emptyCount} 页）· 点击补下';
    }
    return switch (task.status) {
      DownloadStatus.pending => '等待中',
      DownloadStatus.downloading => '下载中 · $count',
      DownloadStatus.paused => '已暂停 · $count',
      DownloadStatus.completed => '已完成 · $count · 点击离线阅读',
      DownloadStatus.failed => '失败 · $count · ${task.errorMessage ?? '未知错误'}',
    };
  }
}
