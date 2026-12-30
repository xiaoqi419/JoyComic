/// 本地阅读历史页。
library;

import 'package:easy_refresh/easy_refresh.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:joycomic/theme/app_theme_context.dart';
import 'package:go_router/go_router.dart';

import '../../comic_source/comic_source.dart';
import '../../database/read_record_helper.dart';
import '../../foundation/download_manager.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_safe_area.dart';
import '../../theme/widgets/tactile_press.dart';
import '../common/utils/source_login_guard.dart';
import '../common/widgets/comic_cover.dart';
import '../common/widgets/empty_state.dart';
import '../detail/detail_navigation.dart';
import '../reader/state/comic_state.dart';

class HistoryPageController extends ChangeNotifier {
  HistoryPageController(this.helper);

  final ReadRecordHelper helper;
  List<ReadRecord> _records = const [];
  List<ReadRecord> get records => List.unmodifiable(_records);

  void load() {
    _records = helper.list();
    notifyListeners();
  }

  void delete(ReadRecord record) {
    helper.delete(record.source, record.comic);
    load();
  }

  void clear() {
    helper.clear();
    load();
  }
}

class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key, this.readRecordHelper});

  final ReadRecordHelper? readRecordHelper;

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  late final HistoryPageController _controller = HistoryPageController(
    widget.readRecordHelper ?? ReadRecordHelper(),
  )..load();

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    _controller.removeListener(_onChanged);
    _controller.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _confirmClear() async {
    if (_controller.records.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('确认清空'),
        content: const Text('将删除全部本地阅读历史，此操作无法撤销。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (confirmed == true) _controller.clear();
  }

  Future<void> _continueReading(ReadRecord record) async {
    final state = resolveReadRecordState(
      record,
      findDownload: DownloadManager.instance.findTask,
    );
    await context.push('/reader', extra: state);
    if (mounted) _controller.load();
  }

  Future<void> _openDetail(ReadRecord record) async {
    final source = ComicSource.find(record.source);
    if (source != null && source.requiresLoginForBrowsing && !source.isLogin) {
      final allowed = await ensureSourceLoggedIn(context, record.source);
      if (!allowed) return;
    }
    if (!mounted) return;
    context.push(
      detailComicRoute(sourceKey: record.source, comicId: record.comic),
    );
  }

  void _deleteWithUndo(ReadRecord record) {
    HapticFeedback.selectionClick();
    _controller.delete(record);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('已删除「${record.title.isEmpty ? record.comic : record.title}」'),
          action: SnackBarAction(
            label: '撤销',
            onPressed: () {
              _controller.helper.upsert(record);
              _controller.load();
            },
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final records = _controller.records;
    return Scaffold(
      backgroundColor: context.pageBackground,
      appBar: AppBar(
        title: Text(
          '阅读历史 ${records.length}',
          style: const TextStyle(
            fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
          ),
        ),
        backgroundColor: context.pageBackground,
        actions: [
          IconButton(
            tooltip: '清空历史',
            onPressed: records.isEmpty ? null : _confirmClear,
            icon: const Icon(Icons.delete_sweep_outlined),
          ),
        ],
      ),
      body: records.isEmpty
          ? const EmptyState(
              icon: Icons.history_rounded,
              title: '暂无阅读历史',
              subtitle: '开始阅读后，进度会自动保存在这里',
            )
          : EasyRefresh(
              header: const CupertinoHeader(),
              onRefresh: () async => _controller.load(),
              child: ListView.separated(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(
                  AppSpacing.md,
                  AppSpacing.sm,
                  AppSpacing.md,
                  bottomContentInset(context),
                ),
                itemCount: records.length,
                separatorBuilder: (_, _) =>
                    const SizedBox(height: AppSpacing.sm),
                itemBuilder: (context, index) {
                  final record = records[index];
                  return _HistoryCard(
                    record: record,
                    onContinue: () => _continueReading(record),
                    onDetail: () => _openDetail(record),
                    onDelete: () => _deleteWithUndo(record),
                  );
                },
              ),
            ),
    );
  }
}

class _HistoryCard extends StatelessWidget {
  const _HistoryCard({
    required this.record,
    required this.onContinue,
    required this.onDetail,
    required this.onDelete,
  });

  final ReadRecord record;
  final VoidCallback onContinue;
  final VoidCallback onDetail;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final source = ComicSource.find(record.source);
    final sourceName = source?.name ?? record.source;
    final headers = record.cover.isEmpty
        ? null
        : source?.getThumbnailLoadingConfig?.call(record.cover);
    final currentPage = record.pageNo + 1;
    final pageText = record.pageCount > 0
        ? '$currentPage / ${record.pageCount} 页'
        : '第 $currentPage 页';
    final chapter = record.chapterTitle.isNotEmpty
        ? record.chapterTitle
        : record.chapterId.isNotEmpty
        ? record.chapterId
        : '全本';

    final double? progress = record.pageCount > 0
        ? (currentPage / record.pageCount).clamp(0.0, 1.0)
        : null;

    return Slidable(
      key: ValueKey('${record.source}:${record.comic}'),
      endActionPane: ActionPane(
        motion: const DrawerMotion(),
        extentRatio: 0.44,
        children: [
          SlidableAction(
            onPressed: (_) => onDetail(),
            backgroundColor: context.colorScheme.secondaryContainer,
            foregroundColor: context.colorScheme.onSecondaryContainer,
            icon: Icons.info_outline_rounded,
            label: '详情',
            borderRadius: const BorderRadius.horizontal(
              left: Radius.circular(AppRadius.card),
            ),
          ),
          SlidableAction(
            onPressed: (_) => onDelete(),
            backgroundColor: context.colorScheme.error,
            foregroundColor: context.colorScheme.onError,
            icon: Icons.delete_outline_rounded,
            label: '删除',
            borderRadius: const BorderRadius.horizontal(
              right: Radius.circular(AppRadius.card),
            ),
          ),
        ],
      ),
      child: TactilePress(
        child: Material(
          color: context.surfaceColor,
          shape: RoundedRectangleBorder(
            borderRadius: AppRadius.brCard,
            side: BorderSide(color: context.hairlineBorderColor),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onContinue,
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.sm),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  ComicCover(
                    url: record.cover,
                    width: 68,
                    radius: AppRadius.md,
                    headers: headers,
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          record.title.isEmpty ? record.comic : record.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            height: 1.25,
                            color: context.primaryTextColor,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '$sourceName · $chapter',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: context.secondaryTextColor,
                          ),
                        ),
                        const SizedBox(height: 6),
                        if (progress != null) ...[
                          ClipRRect(
                            borderRadius: AppRadius.pill(4),
                            child: LinearProgressIndicator(
                              value: progress,
                              minHeight: 3,
                              backgroundColor: context.elevatedSurfaceColor,
                              color: context.colorScheme.primary,
                            ),
                          ),
                          const SizedBox(height: 5),
                        ],
                        Text(
                          '$pageText · ${_formatUpdatedAt(record.updatedAt)}',
                          style: TextStyle(
                            color: context.tertiaryTextColor,
                            fontSize: 11.5,
                            fontFeatures: const <FontFeature>[
                              FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xxs),
                  IconButton(
                    tooltip: '查看详情',
                    onPressed: onDetail,
                    icon: Icon(
                      Icons.info_outline_rounded,
                      size: 20,
                      color: context.tertiaryTextColor,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String _formatUpdatedAt(int milliseconds) {
  if (milliseconds <= 0) return '未知时间';
  final time = DateTime.fromMillisecondsSinceEpoch(milliseconds);
  final now = DateTime.now();
  final difference = now.difference(time);
  if (!difference.isNegative && difference.inMinutes < 1) return '刚刚';
  if (!difference.isNegative && difference.inHours < 1) {
    return '${difference.inMinutes} 分钟前';
  }
  if (!difference.isNegative && difference.inDays < 1) {
    return '${difference.inHours} 小时前';
  }
  if (!difference.isNegative && difference.inDays < 7) {
    return '${difference.inDays} 天前';
  }
  String two(int value) => value.toString().padLeft(2, '0');
  return '${time.year}-${two(time.month)}-${two(time.day)} '
      '${two(time.hour)}:${two(time.minute)}';
}
