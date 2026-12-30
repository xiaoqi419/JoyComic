/// 全局底部 Tab 框架。
///
/// 4 个主 Tab：首页 / 分类 / 收藏 / 我的，状态通过 [IndexedStack] 独立保留。
/// 底部采用 iOS 26 分离式液态玻璃胶囊（左侧 4 Tab + 右侧独立搜索圆钮）：
/// - iOS 平台通过 `cupertino_native_better` 的 [CNTabBar] 渲染真原生液态玻璃底栏；
/// - 非 iOS 及 Widget Test 环境渲染视觉一致的纯 Flutter 悬浮玻璃胶囊回退栏。
library;

import 'package:cupertino_native_better/cupertino_native_better.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../foundation/app_update_checker.dart';
import '../theme/app_motion.dart';
import '../theme/app_radius.dart';
import '../theme/app_spacing.dart';
import '../theme/app_theme_context.dart';
import '../theme/app_typography.dart';
import '../theme/widgets/glass_surface.dart';
import 'category/category_page.dart';
import 'favorites/favorites_page.dart';
import 'home/home_page.dart';
import 'mine/mine_page.dart';

class MainScaffold extends StatefulWidget {
  const MainScaffold({super.key});

  @override
  State<MainScaffold> createState() => _MainScaffoldState();
}

class _MainScaffoldState extends State<MainScaffold> {
  static bool _startupUpdateChecked = false;
  int _index = 0;
  final Set<int> _activatedTabs = <int>{0};
  DateTime? _lastBackPressedAt;

  @override
  void initState() {
    super.initState();
    _scheduleStartupUpdateCheck();
  }

  void _scheduleStartupUpdateCheck() {
    if (_startupUpdateChecked) return;
    // 仅在真实应用运行时触发，避免在 Widget Test 中发起真实网络请求。
    if (WidgetsBinding.instance.runtimeType != WidgetsFlutterBinding) return;
    _startupUpdateChecked = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final result = await AppUpdateChecker.checkForUpdate();
      if (!mounted || !result.hasUpdate) return;
      await showUpdateDialog(context, result);
    });
  }

  late final List<_TabSpec> _tabs = [
    const _TabSpec(
      label: '首页',
      icon: Icons.home_outlined,
      activeIcon: Icons.home_rounded,
      sfSymbol: 'house',
      activeSfSymbol: 'house.fill',
      page: HomePage(),
    ),
    const _TabSpec(
      label: '分类',
      icon: Icons.grid_view_outlined,
      activeIcon: Icons.grid_view_rounded,
      sfSymbol: 'square.grid.2x2',
      activeSfSymbol: 'square.grid.2x2.fill',
      page: CategoryPage(),
    ),
    const _TabSpec(
      label: '收藏',
      icon: Icons.favorite_border_rounded,
      activeIcon: Icons.favorite_rounded,
      sfSymbol: 'heart',
      activeSfSymbol: 'heart.fill',
      page: FavoritesPage(),
    ),
    const _TabSpec(
      label: '我的',
      icon: Icons.person_outline_rounded,
      activeIcon: Icons.person_rounded,
      sfSymbol: 'person',
      activeSfSymbol: 'person.fill',
      page: MinePage(),
    ),
  ];

  void _openSearch() {
    HapticFeedback.selectionClick();
    context.push('/search');
  }

  void _handleRootPop(bool didPop, Object? result) {
    if (didPop) return;
    if (_index != 0) {
      HapticFeedback.selectionClick();
      setState(() => _index = 0);
      return;
    }
    final now = DateTime.now();
    if (_lastBackPressedAt != null &&
        now.difference(_lastBackPressedAt!) < const Duration(seconds: 2)) {
      SystemNavigator.pop();
      return;
    }
    _lastBackPressedAt = now;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('再按一次返回退出应用'),
          duration: Duration(seconds: 2),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: _handleRootPop,
      child: Scaffold(
        extendBody: true,
        body: Stack(
          children: [
            Positioned.fill(
              child: IndexedStack(
                index: _index,
                children: [
                  for (var i = 0; i < _tabs.length; i++)
                    _activatedTabs.contains(i)
                        ? _tabs[i].page
                        : const SizedBox.shrink(),
                ],
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: SafeArea(
                top: false,
                child: _AdaptiveLiquidTabBar(
                  tabs: _tabs,
                  index: _index,
                  onTap: (i) {
                    if (i != _index) HapticFeedback.selectionClick();
                    setState(() {
                      _index = i;
                      _activatedTabs.add(i);
                    });
                  },
                  onSearchTap: _openSearch,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TabSpec {
  const _TabSpec({
    required this.label,
    required this.icon,
    required this.activeIcon,
    required this.sfSymbol,
    required this.activeSfSymbol,
    required this.page,
  });

  final String label;
  final IconData icon;
  final IconData activeIcon;
  final String sfSymbol;
  final String activeSfSymbol;
  final Widget page;
}

class _AdaptiveLiquidTabBar extends StatelessWidget {
  const _AdaptiveLiquidTabBar({
    required this.tabs,
    required this.index,
    required this.onTap,
    required this.onSearchTap,
  });

  final List<_TabSpec> tabs;
  final int index;
  final ValueChanged<int> onTap;
  final VoidCallback onSearchTap;

  bool get _useNativeIOSBar =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  @override
  Widget build(BuildContext context) {
    if (_useNativeIOSBar) {
      return CNTabBar(
        currentIndex: index,
        onTap: onTap,
        split: true,
        rightCount: 1,
        iconSize: 20.0,
        labelFontSize: 10.0,
        tint: context.colorScheme.primary,
        items: [
          for (final tab in tabs)
            CNTabBarItem(
              label: tab.label,
              icon: CNSymbol(tab.sfSymbol),
              activeIcon: CNSymbol(tab.activeSfSymbol),
            ),
          CNTabBarItem(
            icon: const CNSymbol('magnifyingglass'),
            semanticLabel: '搜索漫画',
            onPressed: onSearchTap,
          ),
        ],
      );
    }

    return _FloatingGlassSplitTabBar(
      tabs: tabs,
      index: index,
      onTap: onTap,
      onSearchTap: onSearchTap,
    );
  }
}

class _FloatingGlassSplitTabBar extends StatelessWidget {
  const _FloatingGlassSplitTabBar({
    required this.tabs,
    required this.index,
    required this.onTap,
    required this.onSearchTap,
  });

  static const double _barHeight = 62;

  final List<_TabSpec> tabs;
  final int index;
  final ValueChanged<int> onTap;
  final VoidCallback onSearchTap;

  @override
  Widget build(BuildContext context) {
    final pillRadius = AppRadius.pill(_barHeight);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        0,
        AppSpacing.md,
        AppSpacing.sm,
      ),
      child: Row(
        children: [
          Expanded(
            child: SizedBox(
              height: _barHeight,
              child: GlassSurface(
                key: const Key('main-floating-tab-pill'),
                borderRadius: pillRadius,
                padding: const EdgeInsets.symmetric(
                  horizontal: 6,
                  vertical: 5,
                ),
                child: Row(
                  children: [
                    for (var i = 0; i < tabs.length; i++)
                      Expanded(
                        child: _NavItem(
                          tab: tabs[i],
                          active: i == index,
                          onTap: () => onTap(i),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          SizedBox.square(
            dimension: _barHeight,
            child: GlassSurface(
              key: const Key('main-split-search-button'),
              borderRadius: pillRadius,
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: onSearchTap,
                  borderRadius: pillRadius,
                  child: Tooltip(
                    message: '搜索漫画',
                    child: Center(
                      child: Icon(
                        Icons.search,
                        size: 24,
                        color: context.primaryTextColor,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.tab,
    required this.active,
    required this.onTap,
  });

  final _TabSpec tab;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = active
        ? context.colorScheme.primary
        : context.tertiaryTextColor;
    final capsuleRadius = AppRadius.pill(52);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: capsuleRadius,
        child: AnimatedContainer(
          duration: AppMotion.quick,
          curve: AppMotion.easeOut,
          decoration: BoxDecoration(
            color: active
                ? context.colorScheme.primaryContainer.withValues(alpha: 0.72)
                : Colors.transparent,
            borderRadius: capsuleRadius,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(active ? tab.activeIcon : tab.icon, size: 20, color: color),
              const SizedBox(height: 5),
              Text(
                tab.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: kFontFamily,
                  fontSize: 10.5,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
