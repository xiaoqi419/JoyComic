/// 设置页。
///
/// 分组：
/// 1. 源管理：启用源列表 + 登录态 + 测速选源入口
/// 2. 阅读设置：默认阅读模式 / 预加载数 / 翻页方式 → push /settings/reader
/// 3. 外观：跟随系统 / 浅色 / 深色主题
/// 4. 数据与存储：本地下载目录 / WebDAV 同步 / 清除缓存
/// 5. 关于：版本 / 开源 / 免责声明
///
/// 功能集成说明：
/// - 源管理数据来自 `ComicSource.sources` + `AppData.enabledSources`。
/// - WebDAV、缓存与诊断入口均连接到真实页面或操作。
/// - 主题模式由 AppData 持久化并即时通知应用。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:joycomic/theme/app_theme_context.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart' as launcher;

import '../../comic_source/comic_source.dart';
import '../../foundation/app_data.dart';
import '../../foundation/app_package_info.dart';
import '../../foundation/app_update_checker.dart';
import '../../foundation/cache_manager.dart';
import '../../foundation/download_manager.dart';
import '../../foundation/reader_config.dart';
import '../../foundation/webdav_config_store.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_safe_area.dart';
import '../../theme/app_typography.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    this.cacheManager,
    this.webDavConfigStore,
    this.packageInfoLoader = loadAppPackageInfo,
    this.updateChecker = AppUpdateChecker.checkForUpdate,
    this.launchUrl = _launchExternal,
  });

  final CacheManager? cacheManager;
  final WebDavConfigStore? webDavConfigStore;
  final AppPackageInfoLoader packageInfoLoader;
  final AppUpdateCheckFn updateChecker;
  final ExternalUrlLauncher launchUrl;

  static Future<bool> _launchExternal(Uri uri) =>
      launcher.launchUrl(uri, mode: launcher.LaunchMode.externalApplication);

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late Future<CacheManager> _cacheManager;
  late Future<WebDavConfigStore> _webDavConfigStore;
  late Future<AppPackageInfo> _packageInfo;
  CacheSize? _cacheSize;
  String _webDavStatus = '读取中…';
  bool _loadingCache = false;
  bool _checkingUpdate = false;

  @override
  void initState() {
    super.initState();
    _cacheManager = widget.cacheManager == null
        ? CacheManager.create(
            onClearCompletedDownloads: () =>
                DownloadManager.instance.clearCompletedSafely(),
          )
        : Future.value(widget.cacheManager!);
    _webDavConfigStore = widget.webDavConfigStore == null
        ? WebDavConfigStore.create()
        : Future<WebDavConfigStore>.value(widget.webDavConfigStore!);
    _packageInfo = widget.packageInfoLoader();
    _refreshCacheSize();
    _refreshWebDavStatus();
  }

  @override
  void didUpdateWidget(covariant SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.packageInfoLoader != widget.packageInfoLoader) {
      _packageInfo = widget.packageInfoLoader();
    }
  }

  Future<void> _refreshWebDavStatus() async {
    final store = await _webDavConfigStore;
    if (!mounted) return;
    setState(() => _webDavStatus = store.statusLabel);
  }

  Future<void> _openWebDavSettings() async {
    await context.push('/webdav');
    if (mounted) await _refreshWebDavStatus();
  }

  Future<void> _refreshCacheSize() async {
    try {
      final manager = await _cacheManager;
      final size = await manager.calculateSize();
      if (!mounted) return;
      setState(() => _cacheSize = size);
    } catch (error) {
      if (!mounted) return;
      setState(
        () => _cacheSize = const CacheSize(diskBytes: 0, imageCacheBytes: 0),
      );
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('读取缓存大小失败：$error')));
    }
  }

  Future<void> _clearCaches() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清除缓存？'),
        content: const Text(
          '只会删除网络图片缓存、临时文件、日志和未完成下载临时文件，不会删除数据库、账号、收藏、历史或已完成下载。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('清除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _loadingCache = true);
    try {
      final manager = await _cacheManager;
      await manager.clearSafeCaches();
      await _refreshCacheSize();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('缓存已清除')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('清除缓存失败：$error')));
    } finally {
      if (mounted) setState(() => _loadingCache = false);
    }
  }

  Future<void> _clearCompletedDownloads() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除已完成下载？'),
        content: const Text('这是危险操作，将删除所有已完成的离线章节及其下载记录，且无法恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除已完成下载'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _loadingCache = true);
    try {
      final manager = await _cacheManager;
      await manager.clearCompletedDownloads();
      await _refreshCacheSize();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已完成下载已删除')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('删除已完成下载失败：$error')));
    } finally {
      if (mounted) setState(() => _loadingCache = false);
    }
  }

  Future<void> _openReaderSettings() async {
    await context.push('/settings/reader');
    if (mounted) setState(() {});
  }

  Future<void> _openSourceManager() async {
    await context.push('/settings/sources');
    if (mounted) setState(() {});
  }

  Future<void> _checkForUpdate() async {
    if (_checkingUpdate) return;
    setState(() => _checkingUpdate = true);
    try {
      final result = await widget.updateChecker();
      if (!mounted) return;
      setState(() => _checkingUpdate = false);
      if (result.hasUpdate) {
        await showUpdateDialog(context, result, launchUrl: widget.launchUrl);
        return;
      }
      if (result.hasError) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('检查更新失败，可前往 GitHub 查看'),
            action: SnackBarAction(
              label: '打开 GitHub',
              onPressed: () =>
                  widget.launchUrl(Uri.parse(joyComicReleasesUrl)),
            ),
          ),
        );
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('当前已是最新版本 (${result.currentVersion})')),
      );
    } finally {
      if (mounted && _checkingUpdate) setState(() => _checkingUpdate = false);
    }
  }

  String _homeSourceLabel() {
    final key = AppData.instance.homeDefaultSource;
    if (key == 'all') return '全部源';
    final matched = ComicSource.find(key);
    if (matched != null) return matched.name;
    return switch (key) {
      'jm' => '禁漫',
      'picacg' => '哔咔',
      _ => key,
    };
  }

  Future<void> _pickHomeDefaultSource() async {
    final homeSources = ComicSource.sources
        .where((source) => source.loadHomeSections != null)
        .toList(growable: false);
    final options = <(String, String)>[
      if (homeSources.isEmpty) ...const [
        ('jm', '禁漫天堂（默认）'),
        ('picacg', '哔咔漫画'),
      ] else
        for (final source in homeSources) (source.key, source.name),
      ('all', '全部源（多源混排）'),
    ];
    final current = AppData.instance.homeDefaultSource;
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: context.surfaceColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                child: Text(
                  '首页默认源',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              for (final (key, label) in options)
                ListTile(
                  shape: const RoundedRectangleBorder(
                    borderRadius: AppRadius.brMd,
                  ),
                  title: Text(label),
                  trailing: current == key
                      ? Icon(
                          Icons.check_rounded,
                          color: sheetContext.colorScheme.primary,
                        )
                      : null,
                  onTap: () => Navigator.of(sheetContext).pop(key),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked == null) return;
    await AppData.instance.setHomeDefaultSource(picked);
    if (mounted) setState(() {});
  }

  String _cacheLimitLabel() {
    final mb = AppData.instance.cacheLimitMb;
    if (mb <= 0) return '不限';
    if (mb >= 1024 && mb % 1024 == 0) return '${mb ~/ 1024} GB';
    return '$mb MB';
  }

  Future<void> _pickCacheLimit() async {
    const options = <(int, String)>[
      (512, '512 MB'),
      (1024, '1 GB（推荐）'),
      (2048, '2 GB'),
      (0, '不限（手动清理）'),
    ];
    final current = AppData.instance.cacheLimitMb;
    final picked = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: context.surfaceColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: AppSpacing.sm),
                child: Text(
                  '缓存上限自动清理',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              for (final (mb, label) in options)
                ListTile(
                  shape: const RoundedRectangleBorder(
                    borderRadius: AppRadius.brMd,
                  ),
                  title: Text(label),
                  trailing: current == mb
                      ? Icon(
                          Icons.check_rounded,
                          color: sheetContext.colorScheme.primary,
                        )
                      : null,
                  onTap: () => Navigator.of(sheetContext).pop(mb),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked == null) return;
    await AppData.instance.setCacheLimitMb(picked);
    if (picked > 0) {
      final manager = await _cacheManager;
      await manager.enforceCacheLimit(maxBytes: picked * 1024 * 1024);
      await _refreshCacheSize();
    } else if (mounted) {
      setState(() {});
    }
  }

  Future<void> _configureAppLockPin() async {
    final alreadyEnabled = AppData.instance.hasAppLockPin;
    final ctrl = TextEditingController();
    String? errorMsg;
    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setLocal) => AlertDialog(
          title: Text(alreadyEnabled ? '管理应用锁密码' : '设置应用锁密码'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                alreadyEnabled
                    ? '输入当前密码以关闭应用锁，或输入新密码覆盖：'
                    : '请输入 4-8 位数字密码，启用后冷启动及切回后台将要求解锁：',
              ),
              const SizedBox(height: AppSpacing.sm),
              TextField(
                key: const Key('settings-pin-input'),
                controller: ctrl,
                obscureText: true,
                autofocus: true,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  hintText: alreadyEnabled ? '当前密码或新密码' : '输入 4-8 位密码',
                  errorText: errorMsg,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('取消'),
            ),
            if (alreadyEnabled)
              TextButton(
                onPressed: () {
                  if (!AppData.instance.verifyAppLockPin(ctrl.text.trim())) {
                    setLocal(() => errorMsg = '当前密码不正确');
                    return;
                  }
                  Navigator.pop(dialogContext, '__clear__');
                },
                child: const Text('关闭密码锁'),
              ),
            FilledButton(
              onPressed: () {
                final pin = ctrl.text.trim();
                if (pin.length < 4 || pin.length > 8) {
                  setLocal(() => errorMsg = '密码长度需在 4-8 位之间');
                  return;
                }
                Navigator.pop(dialogContext, pin);
              },
              child: Text(alreadyEnabled ? '更新密码' : '启用'),
            ),
          ],
        ),
      ),
    );
    ctrl.dispose();
    if (action == null || !mounted) return;
    if (action == '__clear__') {
      await AppData.instance.setAppLockPin(null);
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已关闭应用锁密码')),
        );
      }
    } else {
      await AppData.instance.setAppLockPin(action);
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('应用锁密码已生效')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabledSourceCount = ComicSource.sources.length;
    final jmSource = ComicSource.find('jm');
    final picaSource = ComicSource.find('picacg');
    return Scaffold(
      backgroundColor: context.pageBackground,
      appBar: AppBar(
        title: const Text('设置'),
        backgroundColor: context.pageBackground,
      ),
      body: SingleChildScrollView(
        padding: EdgeInsets.only(
          top: AppSpacing.sm,
          bottom: bottomContentInset(context),
        ),
        child: Column(
          children: [
            _SettingsGroup(
              title: '浏览',
              items: [
                _SettingsItem(
                  icon: Icons.home_outlined,
                  label: '首页默认源',
                  value: _homeSourceLabel(),
                  onTap: _pickHomeDefaultSource,
                ),
              ],
            ),
            _SettingsGroup(
              title: '漫画源',
              items: [
                _SettingsItem(
                  icon: Icons.source_outlined,
                  label: '源管理与测速',
                  value: '$enabledSourceCount 个',
                  onTap: _openSourceManager,
                ),
                if (jmSource != null)
                  const _SettingsItem(
                    icon: Icons.speed_rounded,
                    label: '禁漫线路与图床测速',
                    route: '/settings/source?source=jm',
                  ),
                if (picaSource != null)
                  const _SettingsItem(
                    icon: Icons.dns_outlined,
                    label: '哔咔接入域名',
                    route: '/settings/source?source=picacg',
                  ),
              ],
            ),
            _SettingsGroup(
              title: '阅读',
              items: [
                _SettingsItem(
                  icon: Icons.menu_book_rounded,
                  label: '阅读设置',
                  onTap: _openReaderSettings,
                ),
                _SettingsItem(
                  icon: Icons.swap_horiz_rounded,
                  label: '默认阅读模式',
                  value: ReaderConf.instance.readMode.displayName,
                  onTap: _openReaderSettings,
                ),
              ],
            ),
            const _SettingsGroup(title: '外观', items: [_ThemeModeItem()]),
            _SettingsGroup(
              title: '隐私与安全',
              items: [
                _SettingsSwitchItem(
                  icon: Icons.blur_on_rounded,
                  label: '切后台模糊遮罩',
                  value: AppData.instance.privacyBlurOnBackground,
                  onChanged: (next) async {
                    await AppData.instance.setPrivacyBlurOnBackground(next);
                    if (mounted) setState(() {});
                  },
                ),
                _SettingsItem(
                  icon: Icons.lock_outline_rounded,
                  label: '应用锁密码',
                  value: AppData.instance.hasAppLockPin ? '已开启' : '未设置',
                  onTap: _configureAppLockPin,
                ),
              ],
            ),
            _SettingsGroup(
              title: '存储与同步',
              items: [
                _SettingsItem(
                  icon: Icons.cloud_sync_outlined,
                  label: 'WebDAV 同步',
                  value: _webDavStatus,
                  onTap: _openWebDavSettings,
                ),
                _SettingsItem(
                  icon: Icons.auto_delete_outlined,
                  label: '缓存上限自动清理',
                  value: _cacheLimitLabel(),
                  onTap: _pickCacheLimit,
                ),
                _SettingsItem(
                  icon: Icons.cleaning_services_outlined,
                  label: '清除缓存',
                  value: _loadingCache
                      ? '处理中…'
                      : _cacheSize == null
                      ? '读取中…'
                      : formatCacheBytes(_cacheSize!.totalBytes),
                  onTap: _loadingCache ? null : _clearCaches,
                  loading: _loadingCache,
                ),
                _SettingsItem(
                  icon: Icons.delete_sweep_outlined,
                  label: '删除已完成下载',
                  value: '清空',
                  onTap: _loadingCache ? null : _clearCompletedDownloads,
                  iconColor: context.colorScheme.error,
                ),
              ],
            ),
            _SettingsGroup(
              title: '关于',
              items: [
                _SettingsSwitchItem(
                  icon: Icons.event_available_outlined,
                  label: '每日自动签到',
                  value: AppData.instance.autoCheckIn,
                  onChanged: (next) async {
                    await AppData.instance.setAutoCheckIn(next);
                    if (mounted) setState(() {});
                  },
                ),
                const _SettingsItem(
                  icon: Icons.article_outlined,
                  label: '诊断日志',
                  route: '/logs',
                ),
                FutureBuilder<AppPackageInfo>(
                  future: _packageInfo,
                  builder: (context, snapshot) {
                    final info = snapshot.data ?? AppPackageInfo.fallback;
                    return _SettingsItem(
                      icon: Icons.info_outline_rounded,
                      label: '检查更新',
                      value: snapshot.connectionState == ConnectionState.done
                          ? info.version
                          : '读取中…',
                      loading: _checkingUpdate,
                      onTap: _checkingUpdate ? null : _checkForUpdate,
                    );
                  },
                ),
                const _SettingsItem(
                  icon: Icons.code_rounded,
                  label: '开源说明',
                  route: '/about',
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingsGroup extends StatelessWidget {
  const _SettingsGroup({required this.title, required this.items});
  final String title;
  final List<Widget> items;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md + 4,
            AppSpacing.lg,
            AppSpacing.md,
            AppSpacing.xs,
          ),
          child: Text(title, style: AppTypography.eyebrow(context)),
        ),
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
}

class _SettingsItem extends StatelessWidget {
  const _SettingsItem({
    required this.icon,
    required this.label,
    this.value,
    this.route,
    this.onTap,
    this.loading = false,
    this.iconColor,
  });
  final IconData icon;
  final String label;
  final String? value;
  final String? route;
  final VoidCallback? onTap;
  final bool loading;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    final action = onTap ?? (route == null ? null : () => context.push(route!));
    final tint = iconColor ?? context.colorScheme.primary;
    final badgeBg = iconColor != null
        ? iconColor!.withValues(alpha: 0.12)
        : context.colorScheme.primaryContainer;
    return InkWell(
      onTap: action,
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
                color: badgeBg,
                borderRadius: AppRadius.brSm,
              ),
              child: Icon(icon, size: 18, color: tint),
            ),
            const SizedBox(width: AppSpacing.sm + 2),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: context.primaryTextColor,
                ),
              ),
            ),
            if (loading)
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else if (value != null)
              Text(
                value!,
                style: TextStyle(
                  fontSize: 13,
                  color: context.tertiaryTextColor,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
            const SizedBox(width: AppSpacing.xxs),
            if (action != null && !loading)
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
}

class _SettingsSwitchItem extends StatelessWidget {
  const _SettingsSwitchItem({
    required this.icon,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.xs,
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
          Switch(
            value: value,
            onChanged: (next) {
              HapticFeedback.selectionClick();
              onChanged(next);
            },
          ),
        ],
      ),
    );
  }
}

class _ThemeModeItem extends StatelessWidget {
  const _ThemeModeItem();

  static String _label(ThemeMode mode) => switch (mode) {
    ThemeMode.system => '跟随系统',
    ThemeMode.light => '浅色',
    ThemeMode.dark => '深色',
  };

  @override
  Widget build(BuildContext context) {
    final appData = AppData.instance;
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: appData.themeNotifier,
      builder: (context, mode, _) {
        return Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.sm + 2,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: context.colorScheme.primaryContainer,
                      borderRadius: AppRadius.brSm,
                    ),
                    child: Icon(
                      Icons.palette_outlined,
                      size: 18,
                      color: context.colorScheme.primary,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm + 2),
                  Expanded(
                    child: Text(
                      '主题模式',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        color: context.primaryTextColor,
                      ),
                    ),
                  ),
                  Text(
                    '当前：${_label(mode)}',
                    style: TextStyle(
                      fontSize: 13,
                      color: context.tertiaryTextColor,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<ThemeMode>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: ThemeMode.system, label: Text('跟随系统')),
                    ButtonSegment(value: ThemeMode.light, label: Text('浅色')),
                    ButtonSegment(value: ThemeMode.dark, label: Text('深色')),
                  ],
                  selected: {mode},
                  onSelectionChanged: (selection) async {
                    HapticFeedback.selectionClick();
                    await appData.setThemeMode(selection.single);
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
