/// Reader bottom floating liquid glass control card.
library;

import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:joycomic/theme/app_theme_context.dart';

import '../../../theme/app_gradients.dart';
import '../../../theme/app_radius.dart';
import '../../../theme/app_spacing.dart';
import '../providers/reader_provider.dart' hide ReaderImage;
import '../state/read_mode.dart';
import '../utils/reader_utils.dart';

class ReaderBottom extends StatefulWidget {
  const ReaderBottom({super.key});

  @override
  State<ReaderBottom> createState() => _ReaderBottomState();
}

class _ReaderBottomState extends State<ReaderBottom> {
  @override
  Widget build(BuildContext context) {
    final showToolbar = context.selector((p) => p.showToolbar);
    final pageNo = context.selector((p) => p.pageNo);
    final pageCount = context.selector((p) => p.pageCount);
    final readMode = context.selector((p) => p.readMode);
    final isPageTurning = context.selector((p) => p.isPageTurning);
    final isFirstChapter = context.selector((p) => p.isFirstChapter);
    final isLastChapter = context.selector((p) => p.isLastChapter);
    final foreground = context.semanticColors.readerControlForeground;
    final scrim = context.semanticColors.readerScrimStrong;
    final accent = Theme.of(context).colorScheme.primary;

    return AnimatedPositioned(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      bottom: showToolbar ? 0 : -260,
      left: 0,
      right: 0,
      child: IgnorePointer(
        ignoring: !showToolbar,
        child: Container(
        key: const Key('reader-bottom-scrim'),
        padding: EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.lg,
          AppSpacing.md,
          context.bottom + 12,
        ),
        decoration: BoxDecoration(
          gradient: AppGradients.readerScrimBottom(context.semanticColors),
        ),
        child: ClipRRect(
          borderRadius: AppRadius.brLg,
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
            child: Container(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
              decoration: BoxDecoration(
                color: scrim.withValues(alpha: 0.74),
                borderRadius: AppRadius.brLg,
                border: Border.all(
                  color: foreground.withValues(alpha: 0.16),
                  width: 0.6,
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      _ChapterStepPill(
                        label: '上一话',
                        enabled: !isFirstChapter,
                        foreground: foreground,
                        onTap: () => context.reader.goPrevious(),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: 3,
                            thumbShape: const RoundSliderThumbShape(
                              enabledThumbRadius: 6,
                            ),
                            overlayShape: const RoundSliderOverlayShape(
                              overlayRadius: 12,
                            ),
                          ),
                          child: Slider(
                            value: pageNo.toDouble(),
                            min: 0,
                            max: (pageCount - 1)
                                .clamp(0, double.infinity)
                                .toDouble(),
                            divisions: pageCount > 1 ? pageCount - 1 : null,
                            activeColor: accent,
                            inactiveColor: foreground.withValues(alpha: 0.25),
                            onChanged: (value) =>
                                context.reader.onSliderChanged(value.round()),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        '${pageNo + 1}/$pageCount',
                        style: TextStyle(
                          color: foreground.withValues(alpha: 0.8),
                          fontSize: 11.5,
                          fontFeatures: const <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      _ChapterStepPill(
                        label: '下一话',
                        enabled: !isLastChapter,
                        foreground: foreground,
                        onTap: () => context.reader.goNext(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(3),
                        decoration: BoxDecoration(
                          color: foreground.withValues(alpha: 0.1),
                          borderRadius: AppRadius.pill(28),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _ModeQuickPill(
                              label: '条漫',
                              selected: readMode.isVertical,
                              accent: accent,
                              foreground: foreground,
                              onTap: () {
                                HapticFeedback.selectionClick();
                                context.reader.readMode = ReadMode.vertical;
                              },
                            ),
                            _ModeQuickPill(
                              label: readMode == ReadMode.leftToRight
                                  ? '左翻'
                                  : '日漫',
                              selected:
                                  readMode == ReadMode.rightToLeft ||
                                  readMode == ReadMode.leftToRight,
                              accent: accent,
                              foreground: foreground,
                              onTap: () {
                                HapticFeedback.selectionClick();
                                context.reader.readMode =
                                    readMode == ReadMode.rightToLeft
                                    ? ReadMode.leftToRight
                                    : ReadMode.rightToLeft;
                              },
                            ),
                            _ModeQuickPill(
                              label: '双页',
                              selected: readMode.isDoublePage,
                              accent: accent,
                              foreground: foreground,
                              onTap: () {
                                HapticFeedback.selectionClick();
                                context.reader.readMode =
                                    ReadMode.doubleLeftToRight;
                              },
                            ),
                          ],
                        ),
                      ),
                      const Spacer(),
                      _ActionButton(
                        icon: Icons.tune_rounded,
                        tooltip: '阅读模式',
                        onTap: () => _showReadModePicker(context, readMode),
                      ),
                      _ActionButton(
                        icon: isPageTurning
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        tooltip: isPageTurning ? '停止自动翻页' : '自动翻页',
                        onTap: () => isPageTurning
                            ? context.reader.stopPageTurn()
                            : context.reader.startPageTurn(),
                      ),
                      _ActionButton(
                        icon: Icons.menu_rounded,
                        tooltip: '章节列表',
                        onTap: () => Scaffold.of(context).openDrawer(),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
        ),
      ),
    );
  }

  void _showReadModePicker(BuildContext context, ReadMode current) {
    showModalBottomSheet(
      context: context,
      backgroundColor: context.surfaceColor,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: ReadMode.values.map((mode) {
            return ListTile(
              leading: Icon(
                mode.isVertical
                    ? Icons.vertical_align_bottom
                    : mode.isDoublePage
                    ? Icons.view_column
                    : Icons.chevron_right,
              ),
              title: Text(mode.displayName),
              trailing: mode == current
                  ? Icon(
                      Icons.check_rounded,
                      color: Theme.of(sheetContext).colorScheme.primary,
                    )
                  : null,
              onTap: () {
                HapticFeedback.selectionClick();
                context.reader.readMode = mode;
                Navigator.pop(sheetContext);
              },
            );
          }).toList(),
        ),
      ),
    );
  }
}

class _ChapterStepPill extends StatelessWidget {
  const _ChapterStepPill({
    required this.label,
    required this.enabled,
    required this.foreground,
    required this.onTap,
  });

  final String label;
  final bool enabled;
  final Color foreground;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: enabled
          ? () {
              HapticFeedback.selectionClick();
              onTap();
            }
          : null,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        constraints: const BoxConstraints(minHeight: 36),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: foreground.withValues(alpha: enabled ? 0.12 : 0.05),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: foreground.withValues(alpha: enabled ? 0.92 : 0.35),
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

class _ModeQuickPill extends StatelessWidget {
  const _ModeQuickPill({
    required this.label,
    required this.selected,
    required this.accent,
    required this.foreground,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final Color accent;
  final Color foreground;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        constraints: const BoxConstraints(minHeight: 34),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? accent : foreground.withValues(alpha: 0),
          borderRadius: AppRadius.pill(28),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: foreground,
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      visualDensity: VisualDensity.compact,
      icon: Icon(
        icon,
        color: context.semanticColors.readerControlForeground,
        size: 20,
      ),
      tooltip: tooltip,
      onPressed: () {
        HapticFeedback.selectionClick();
        onTap();
      },
    );
  }
}
