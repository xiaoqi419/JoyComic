/// Mine page backed by enabled sources and persisted local statistics.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:joycomic/theme/app_theme_context.dart';

import '../../comic_source/comic_source.dart';
import '../../database/favorites_helper.dart';
import '../../database/read_record_helper.dart';
import '../../foundation/app_data.dart';
import '../../foundation/app_package_info.dart';
import '../../foundation/download_manager.dart';
import '../../foundation/download_task.dart';
import '../../foundation/log.dart';
import '../../foundation/source_session_notifier.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_safe_area.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';
import '../../theme/widgets/tactile_press.dart';
import '../common/source_account_profile.dart';

typedef MineStatsLoader = MineStats Function();

class MinePage extends StatefulWidget {
  const MinePage({
    super.key,
    this.statsLoader,
    this.packageInfoLoader = loadAppPackageInfo,
  });

  final MineStatsLoader? statsLoader;
  final AppPackageInfoLoader packageInfoLoader;

  @override
  State<MinePage> createState() => _MinePageState();
}

class _MinePageState extends State<MinePage> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  MineStats _stats = const MineStats();
  late Future<AppPackageInfo> _packageInfo;

  @override
  void initState() {
    super.initState();
    _stats = _readStats();
    _packageInfo = widget.packageInfoLoader();
    FavoriteNotifier.instance.addListener(_refreshStats);
    ReadRecordNotifier.instance.addListener(_refreshStats);
    DownloadManager.instance.addListener(_refreshStats);
    SourceSessionNotifier.instance.addListener(_refreshSession);
  }

  @override
  void didUpdateWidget(covariant MinePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.packageInfoLoader != widget.packageInfoLoader) {
      _packageInfo = widget.packageInfoLoader();
    }
  }

  @override
  void dispose() {
    FavoriteNotifier.instance.removeListener(_refreshStats);
    ReadRecordNotifier.instance.removeListener(_refreshStats);
    DownloadManager.instance.removeListener(_refreshStats);
    SourceSessionNotifier.instance.removeListener(_refreshSession);
    super.dispose();
  }

  void _refreshSession() {
    if (!mounted) return;
    setState(() {});
  }

  MineStats _readStats() {
    final loader = widget.statsLoader;
    if (loader != null) return loader();
    try {
      return MineStats(
        favorites: FavoritesHelper().count(),
        history: ReadRecordHelper().count(),
        downloads: DownloadManager.instance.tasks
            .where((task) => task.status == DownloadStatus.completed)
            .length,
      );
    } catch (error, stackTrace) {
      Log.e(
        'Failed to load Mine statistics',
        error: error,
        stackTrace: stackTrace,
      );
      return const MineStats();
    }
  }

  void _refreshStats() {
    if (!mounted) return;
    setState(() => _stats = _readStats());
  }

  Future<void> _open(String route) async {
    await context.push(route);
    _refreshStats();
  }

  Future<void> _handleAutoCheckIn() async {
    final already = AppData.instance.checkedInToday;
    if (!already) {
      await AppData.instance.markCheckedInToday();
      if (mounted) setState(() {});
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(already ? '今日已完成签到' : '已完成今日自动签到'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final accountSources = ComicSource.sources
        .where((source) => source.account != null)
        .toList(growable: false);
    final checkedInToday = AppData.instance.checkedInToday;
    return Scaffold(
      backgroundColor: context.pageBackground,
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.md,
                0,
                AppSpacing.md,
                AppSpacing.sm,
              ),
              child: Text('我的', style: AppTypography.largeTitle(context)),
            ),
            if (accountSources.isEmpty)
              _NoSourceCard(onTap: () => _open('/settings/sources'))
            else
              _UnifiedAccountBar(
                sources: accountSources,
                onTap: () => _open('/accounts'),
              ),
            const SizedBox(height: AppSpacing.xs),
            _StatsRow(
              stats: _stats,
              onFavoritesTap: () => _open('/favorites'),
              onHistoryTap: () => _open('/history'),
              onDownloadsTap: () => _open('/download'),
            ),
            const SizedBox(height: AppSpacing.lg),
            _MenuGroup(
              title: '个人',
              items: [
                _MenuItem(
                  icon: Icons.history_rounded,
                  label: '阅读历史',
                  onTap: () => _open('/history'),
                ),
                _MenuItem(
                  icon: Icons.download_rounded,
                  label: '离线下载',
                  onTap: () => _open('/download'),
                ),
                _MenuItem(
                  icon: Icons.favorite_rounded,
                  label: '我的收藏',
                  onTap: () => _open('/favorites'),
                ),
                _MenuItem(
                  icon: Icons.collections_bookmark_outlined,
                  label: '单图收藏',
                  onTap: () => _open('/image-favorites'),
                ),
                _MenuItem(
                  icon: Icons.check_circle_outline_rounded,
                  label: '自动签到',
                  value: checkedInToday ? '今日已签' : '去签到',
                  highlightValue: checkedInToday,
                  onTap: _handleAutoCheckIn,
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            _MenuGroup(
              title: '功能',
              items: [
                _MenuItem(
                  icon: Icons.live_tv_rounded,
                  label: '影视中心',
                  onTap: () => _open('/video'),
                ),
                _MenuItem(
                  icon: Icons.speed_rounded,
                  label: '源管理与测速',
                  onTap: () => _open('/settings/sources'),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            _MenuGroup(
              title: '更多',
              items: [
                _MenuItem(
                  icon: Icons.tune_rounded,
                  label: '应用设置',
                  onTap: () => _open('/settings'),
                ),
                _MenuItem(
                  icon: Icons.info_outline_rounded,
                  label: '关于',
                  onTap: () => _open('/about'),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xl),
            Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Center(
                child: FutureBuilder<AppPackageInfo>(
                  future: _packageInfo,
                  builder: (context, snapshot) {
                    final info = snapshot.data ?? AppPackageInfo.fallback;
                    final label =
                        snapshot.connectionState == ConnectionState.done
                        ? 'Joy Comic ${info.version}'
                        : '正在读取版本…';
                    return Text(
                      label,
                      style: TextStyle(
                        fontSize: 11,
                        color: context.tertiaryTextColor,
                      ),
                    );
                  },
                ),
              ),
            ),
            SizedBox(height: floatingTabBarBottomInset(context)),
          ],
        ),
      ),
    );
  }
}

class MineStats {
  const MineStats({this.favorites = 0, this.history = 0, this.downloads = 0});

  final int favorites;
  final int history;
  final int downloads;
}

class _NoSourceCard extends StatelessWidget {
  const _NoSourceCard({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => _AccountContainer(
    onTap: onTap,
    avatar: Icon(
      Icons.person_add_alt_1,
      color: context.colorScheme.primary,
      size: 28,
    ),
    title: '选择漫画源登录',
    subtitle: '启用漫画源后同步账号、收藏与阅读进度',
  );
}

class _UnifiedAccountBar extends StatelessWidget {
  const _UnifiedAccountBar({required this.sources, required this.onTap});

  final List<ComicSource> sources;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final profiles = [
      for (final source in sources)
        (source: source, profile: SourceAccountProfile.fromSource(source)),
    ];
    final signedIn = profiles.where((entry) => entry.profile.isLoggedIn).toList();
    final primaryEntry = signedIn.isNotEmpty ? signedIn.first : null;
    final avatarConfig = primaryEntry?.profile.avatarUrl == null
        ? null
        : primaryEntry!.source.getThumbnailLoadingConfig?.call(
            primaryEntry.profile.avatarUrl!,
          );
    final avatarUrl = avatarConfig?['url'] is String
        ? avatarConfig!['url'] as String
        : primaryEntry?.profile.avatarUrl;
    final avatarHeaders = _sourceImageHeaders(avatarConfig);
    final subtitle = signedIn.isEmpty
        ? '已登录 0/${sources.length} 源 · 点击登录账号'
        : '已登录 ${signedIn.length}/${sources.length} 源 · ${signedIn.map((e) => e.profile.displayName).join(' / ')}';

    return _AccountContainer(
      key: const Key('mine-unified-account-bar'),
      onTap: onTap,
      avatar: _Avatar(url: avatarUrl, headers: avatarHeaders),
      title: '账号与登录管理',
      subtitle: subtitle,
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({this.url, this.headers});
  final String? url;
  final Map<String, String>? headers;

  @override
  Widget build(BuildContext context) {
    if (url == null) {
      return Icon(Icons.person, color: context.colorScheme.primary, size: 28);
    }
    return ClipOval(
      child: Image.network(
        url!,
        headers: headers,
        width: 56,
        height: 56,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) =>
            Icon(Icons.person, color: context.colorScheme.primary, size: 28),
        loadingBuilder: (context, child, progress) => progress == null
            ? child
            : const Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
      ),
    );
  }
}

class _AccountContainer extends StatelessWidget {
  const _AccountContainer({
    super.key,
    required this.onTap,
    required this.avatar,
    required this.title,
    required this.subtitle,
  });
  final VoidCallback onTap;
  final Widget avatar;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
    child: TactilePress(
      child: Material(
        color: context.surfaceColor,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.brCard,
          side: BorderSide(color: context.hairlineBorderColor),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.md),
            child: Row(
              children: [
                Container(
                  width: 58,
                  height: 58,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: context.colorScheme.primaryContainer,
                    border: Border.all(
                      color: context.hairlineBorderColor,
                      width: 1.5,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: avatar,
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.section(
                          context,
                        ).copyWith(fontSize: 17.5),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.subtitle(
                          context,
                        ).copyWith(fontSize: 12.5),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  color: context.tertiaryTextColor,
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _StatsRow extends StatelessWidget {
  const _StatsRow({
    required this.stats,
    required this.onFavoritesTap,
    required this.onHistoryTap,
    required this.onDownloadsTap,
  });

  final MineStats stats;
  final VoidCallback onFavoritesTap;
  final VoidCallback onHistoryTap;
  final VoidCallback onDownloadsTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
    child: Material(
      color: context.surfaceColor,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadius.brCard,
        side: BorderSide(color: context.hairlineBorderColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        children: [
          _StatCell(
            textKey: const Key('mine-stat-favorites'),
            count: stats.favorites,
            label: '收藏',
            onTap: onFavoritesTap,
          ),
          Container(width: 1, height: 28, color: context.dividerColor),
          _StatCell(
            textKey: const Key('mine-stat-history'),
            count: stats.history,
            label: '历史',
            onTap: onHistoryTap,
          ),
          Container(width: 1, height: 28, color: context.dividerColor),
          _StatCell(
            textKey: const Key('mine-stat-downloads'),
            count: stats.downloads,
            label: '下载',
            onTap: onDownloadsTap,
          ),
        ],
      ),
    ),
  );
}

class _StatCell extends StatelessWidget {
  const _StatCell({
    required this.textKey,
    required this.count,
    required this.label,
    required this.onTap,
  });
  final Key textKey;
  final int count;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Expanded(
    child: InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
        child: Column(
          children: [
            Text(
              '$count',
              key: textKey,
              style: AppTypography.statValue(context),
            ),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                color: context.tertiaryTextColor,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _MenuGroup extends StatelessWidget {
  const _MenuGroup({required this.title, required this.items});
  final String title;
  final List<_MenuItem> items;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md + 4),
        child: Text(title, style: AppTypography.eyebrow(context)),
      ),
      const SizedBox(height: AppSpacing.xs),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        child: Material(
          color: context.surfaceColor,
          shape: RoundedRectangleBorder(
            borderRadius: AppRadius.brCard,
            side: BorderSide(color: context.hairlineBorderColor),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < items.length; i++) ...[
                items[i],
                if (i != items.length - 1)
                  Divider(height: 1, indent: 60, color: context.dividerColor),
              ],
            ],
          ),
        ),
      ),
    ],
  );
}

class _MenuItem extends StatelessWidget {
  const _MenuItem({
    required this.icon,
    required this.label,
    required this.onTap,
    this.value,
    this.highlightValue = false,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final String? value;
  final bool highlightValue;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: context.colorScheme.primaryContainer,
              borderRadius: AppRadius.brSm,
            ),
            child: Icon(icon, size: 18, color: context.colorScheme.primary),
          ),
          const SizedBox(width: AppSpacing.sm + 2),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: context.primaryTextColor,
              ),
            ),
          ),
          if (value != null) ...[
            Text(
              value!,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: highlightValue ? FontWeight.w600 : FontWeight.w400,
                color: highlightValue
                    ? context.successColor
                    : context.tertiaryTextColor,
              ),
            ),
            const SizedBox(width: AppSpacing.xxs),
          ],
          Icon(
            Icons.chevron_right_rounded,
            size: 20,
            color: context.tertiaryTextColor,
          ),
        ],
      ),
    ),
  );
}

Map<String, String>? _sourceImageHeaders(Map<String, dynamic>? config) {
  if (config == null) return null;
  final value = config['headers'] is Map ? config['headers'] : config;
  if (value is! Map) return null;
  final headers = <String, String>{};
  for (final entry in value.entries) {
    if (entry.key is String && entry.value != null) {
      if (entry.key == 'url' ||
          entry.key == 'cacheKey' ||
          entry.key == 'method') {
        continue;
      }
      headers[entry.key as String] = entry.value.toString();
    }
  }
  return headers.isEmpty ? null : headers;
}
