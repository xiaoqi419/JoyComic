/// 单图收藏页面（「照片收藏夹」）。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../comic_source/comic_source.dart';
import '../../database/image_favorites_helper.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_safe_area.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_theme_context.dart';
import '../../theme/app_typography.dart';
import '../../theme/widgets/tactile_press.dart';
import '../common/widgets/comic_cover.dart';
import '../common/widgets/empty_state.dart';

class ImageFavoritesPage extends StatefulWidget {
  const ImageFavoritesPage({super.key, this.helper});

  final ImageFavoritesHelper? helper;

  @override
  State<ImageFavoritesPage> createState() => _ImageFavoritesPageState();
}

class _ImageFavoritesPageState extends State<ImageFavoritesPage> {
  late final ImageFavoritesHelper _helper =
      widget.helper ?? ImageFavoritesHelper();
  List<ImageFavoriteRecord> _records = const <ImageFavoriteRecord>[];
  late int _lastRevision;

  @override
  void initState() {
    super.initState();
    _lastRevision = ImageFavoriteNotifier.instance.revision;
    ImageFavoriteNotifier.instance.addListener(_onChanged);
    _reload();
  }

  @override
  void dispose() {
    ImageFavoriteNotifier.instance.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (ImageFavoriteNotifier.instance.revision == _lastRevision) return;
    _lastRevision = ImageFavoriteNotifier.instance.revision;
    _reload();
  }

  void _reload() {
    if (!mounted) return;
    setState(() {
      try {
        _records = _helper.getAll();
      } catch (_) {
        _records = const <ImageFavoriteRecord>[];
      }
    });
  }

  void _remove(ImageFavoriteRecord item) {
    HapticFeedback.selectionClick();
    if (item.id > 0) {
      _helper.removeById(item.id);
    } else {
      _helper.remove(
        sourceKey: item.sourceKey,
        comicId: item.comicId,
        epId: item.epId,
        pageIndex: item.pageIndex,
      );
    }
    _reload();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('已移除第 ${item.pageIndex + 1} 页单图收藏'),
          action: SnackBarAction(
            label: '撤销',
            onPressed: () {
              _helper.add(
                sourceKey: item.sourceKey,
                comicId: item.comicId,
                comicTitle: item.comicTitle,
                epId: item.epId,
                pageIndex: item.pageIndex,
                imageUrl: item.imageUrl,
              );
              _reload();
            },
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.pageBackground,
      appBar: AppBar(
        title: const Text('单图收藏'),
        backgroundColor: context.pageBackground,
      ),
      body: _records.isEmpty
          ? const EmptyState(
              icon: Icons.collections_outlined,
              title: '暂无单图收藏',
              subtitle: '在阅读器顶栏点击书签按钮即可收藏喜欢的单页画作',
            )
          : GridView.builder(
              padding: EdgeInsets.fromLTRB(
                AppSpacing.md,
                AppSpacing.sm,
                AppSpacing.md,
                bottomContentInset(context),
              ),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: AppSpacing.sm,
                crossAxisSpacing: AppSpacing.sm,
                childAspectRatio: 0.72,
              ),
              itemCount: _records.length,
              itemBuilder: (context, index) {
                final item = _records[index];
                final source = ComicSource.find(item.sourceKey);
                final cfg = source?.getImageLoadingConfig?.call(
                  item.imageUrl,
                  item.comicId,
                  item.epId,
                );
                return TactilePress(
                  child: Container(
                    decoration: BoxDecoration(
                      color: context.surfaceColor,
                      borderRadius: AppRadius.brCard,
                      border: Border.all(color: context.hairlineBorderColor),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                    onTap: () => context.push(
                      '/detail/${item.sourceKey}/${Uri.encodeComponent(item.comicId)}',
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              LayoutBuilder(
                                builder: (context, constraints) => ComicCover(
                                  url: item.imageUrl,
                                  width: constraints.maxWidth,
                                  aspectRatio:
                                      constraints.maxWidth /
                                      constraints.maxHeight.clamp(1.0, 2000.0),
                                  headers: cfg,
                                  radius: 0,
                                  elevation: false,
                                  border: false,
                                ),
                              ),
                              Positioned(
                                top: 6,
                                right: 6,
                                child: Material(
                                  color: context.semanticColors.imageScrimSoft,
                                  shape: const CircleBorder(),
                                  child: IconButton(
                                    tooltip: '移除单图收藏',
                                    visualDensity: VisualDensity.compact,
                                    iconSize: 18,
                                    color: context.colorScheme.onPrimary,
                                    icon: const Icon(Icons.delete_outline_rounded),
                                    onPressed: () => _remove(item),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(AppSpacing.xs),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.comicTitle.isEmpty
                                    ? item.comicId
                                    : item.comicTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTypography.section(
                                  context,
                                ).copyWith(fontSize: 13),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '第 ${item.pageIndex + 1} 页 · ${source?.name ?? item.sourceKey}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTypography.meta(context).copyWith(
                                  color: context.secondaryTextColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  ),
                );
              },
            ),
    );
  }
}
