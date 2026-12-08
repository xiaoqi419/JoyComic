/// Line and episode selector UI for multi-source/multi-episode playback.
library;

import 'package:flutter/material.dart';

import '../../../network/video/video_source_models.dart';
import '../../../theme/app_radius.dart';
import '../../../theme/app_spacing.dart';
import '../../../theme/app_theme_context.dart';

class VideoEpisodePanel extends StatelessWidget {
  const VideoEpisodePanel({
    super.key,
    required this.lines,
    required this.selectedLineIndex,
    required this.selectedEpisodeIndex,
    required this.onSelectLine,
    required this.onSelectEpisode,
  });

  final List<VideoPlayLine> lines;
  final int selectedLineIndex;
  final int selectedEpisodeIndex;
  final ValueChanged<int> onSelectLine;
  final ValueChanged<int> onSelectEpisode;

  @override
  Widget build(BuildContext context) {
    if (lines.isEmpty) return const SizedBox.shrink();
    final safeLine = selectedLineIndex.clamp(0, lines.length - 1);
    final episodes = lines[safeLine].episodes;
    if (lines.length <= 1 && episodes.length <= 1) {
      return const SizedBox.shrink();
    }

    final foreground = context.semanticColors.readerControlForeground;
    final scheme = context.colorScheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.md,
        AppSpacing.xs,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (lines.length > 1) ...<Widget>[
            Row(
              children: <Widget>[
                Text(
                  '播放线路',
                  style: TextStyle(
                    color: foreground.withValues(alpha: 0.78),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: SizedBox(
                    height: 32,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: lines.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 6),
                      itemBuilder: (_, index) {
                        final selected = index == safeLine;
                        return ChoiceChip(
                          key: ValueKey<String>('video-line-$index'),
                          label: Text(lines[index].name),
                          selected: selected,
                          selectedColor: scheme.primary,
                          backgroundColor: Colors.white.withValues(alpha: 0.08),
                          side: BorderSide(
                            color: selected
                                ? scheme.primary
                                : Colors.white.withValues(alpha: 0.16),
                          ),
                          labelStyle: TextStyle(
                            fontSize: 12,
                            color: selected ? scheme.onPrimary : foreground,
                          ),
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) => onSelectLine(index),
                        );
                      },
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          if (episodes.length > 1) ...<Widget>[
            Row(
              children: <Widget>[
                Text(
                  '选集（共 ${episodes.length} 集）',
                  style: TextStyle(
                    color: foreground.withValues(alpha: 0.78),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                if (episodes.length > 6)
                  TextButton(
                    style: TextButton.styleFrom(
                      minimumSize: Size.zero,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () => _showAllEpisodesSheet(
                      context,
                      episodes: episodes,
                      selectedEpisodeIndex: selectedEpisodeIndex,
                      onSelectEpisode: onSelectEpisode,
                    ),
                    child: Text(
                      '全部剧集 >',
                      style: TextStyle(color: scheme.primary, fontSize: 12),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            SizedBox(
              height: 38,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: episodes.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (_, index) {
                  final ep = episodes[index];
                  final selected = index == selectedEpisodeIndex;
                  return InkWell(
                    key: ValueKey<String>('video-ep-$index'),
                    borderRadius: AppRadius.brSm,
                    onTap: () => onSelectEpisode(index),
                    child: Container(
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: selected
                            ? scheme.primary.withValues(alpha: 0.22)
                            : Colors.white.withValues(alpha: 0.08),
                        borderRadius: AppRadius.brSm,
                        border: Border.all(
                          color: selected
                              ? scheme.primary
                              : Colors.white.withValues(alpha: 0.16),
                        ),
                      ),
                      child: Text(
                        ep.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w500,
                          color: selected ? scheme.primary : foreground,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }

  static void _showAllEpisodesSheet(
    BuildContext context, {
    required List<VideoPlayEpisode> episodes,
    required int selectedEpisodeIndex,
    required ValueChanged<int> onSelectEpisode,
  }) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.surfaceColor,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            0,
            AppSpacing.md,
            AppSpacing.md,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                '全部剧集（${episodes.length}）',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: context.primaryTextColor,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Flexible(
                child: GridView.builder(
                  shrinkWrap: true,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                    childAspectRatio: 2.5,
                  ),
                  itemCount: episodes.length,
                  itemBuilder: (_, index) {
                    final selected = index == selectedEpisodeIndex;
                    return OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        backgroundColor: selected
                            ? context.colorScheme.primary.withValues(alpha: 0.14)
                            : null,
                        side: BorderSide(
                          color: selected
                              ? context.colorScheme.primary
                              : context.hairlineBorderColor,
                        ),
                      ),
                      onPressed: () {
                        Navigator.of(sheetContext).pop();
                        onSelectEpisode(index);
                      },
                      child: Text(
                        episodes[index].name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
