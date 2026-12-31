/// 统一账号与登录中心。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../comic_source/comic_source.dart';
import '../../foundation/source_session_notifier.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_safe_area.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_theme_context.dart';
import '../../theme/app_typography.dart';
import '../../theme/widgets/tactile_press.dart';
import '../common/source_account_profile.dart';
import '../common/source_account_sheet.dart';
import '../common/widgets/empty_state.dart';

class AccountsPage extends StatefulWidget {
  const AccountsPage({super.key});

  @override
  State<AccountsPage> createState() => _AccountsPageState();
}

class _AccountsPageState extends State<AccountsPage> {
  @override
  void initState() {
    super.initState();
    SourceSessionNotifier.instance.addListener(_onSessionChanged);
  }

  @override
  void dispose() {
    SourceSessionNotifier.instance.removeListener(_onSessionChanged);
    super.dispose();
  }

  void _onSessionChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _openSourceAuth(ComicSource source, SourceAccountProfile profile) async {
    if (!profile.isLoggedIn) {
      final route = source.key == 'nhentai'
          ? '/nhentai/verify'
          : '/login?source=${Uri.encodeQueryComponent(source.key)}';
      await context.push(route);
      if (mounted) setState(() {});
      return;
    }
    final changed = await showSourceAccountSheet(context, source);
    if (changed && mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final sources = ComicSource.sources;
    return Scaffold(
      backgroundColor: context.pageBackground,
      appBar: AppBar(
        title: const Text('账号与登录中心'),
        backgroundColor: context.pageBackground,
      ),
      body: sources.isEmpty
          ? EmptyState(
              title: '暂无已启用漫画源',
              subtitle: '启用漫画源后即可在此统一管理登录凭证',
              actionLabel: '前往源管理',
              onAction: () => context.push('/settings/sources'),
            )
          : ListView.separated(
              padding: EdgeInsets.fromLTRB(
                AppSpacing.md,
                AppSpacing.sm,
                AppSpacing.md,
                bottomContentInset(context),
              ),
              itemCount: sources.length,
              separatorBuilder: (_, __) => const SizedBox(height: AppSpacing.xs),
              itemBuilder: (context, index) {
                final source = sources[index];
                final supportsAuth = source.account != null;
                final profile = SourceAccountProfile.fromSource(source);
                return _AccountSourceTile(
                  source: source,
                  supportsAuth: supportsAuth,
                  profile: profile,
                  onTap: supportsAuth
                      ? () => _openSourceAuth(source, profile)
                      : null,
                );
              },
            ),
    );
  }
}

class _AccountSourceTile extends StatelessWidget {
  const _AccountSourceTile({
    required this.source,
    required this.supportsAuth,
    required this.profile,
    required this.onTap,
  });

  final ComicSource source;
  final bool supportsAuth;
  final SourceAccountProfile profile;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final badgeText = !supportsAuth
        ? '免登录'
        : profile.isLoggedIn
        ? '已登录'
        : '未登录';
    final badgeBg = !supportsAuth || profile.isLoggedIn
        ? context.successColor.withValues(alpha: 0.14)
        : context.semanticColors.surfaceMuted;
    final badgeFg = !supportsAuth || profile.isLoggedIn
        ? context.successColor
        : context.secondaryTextColor;
    final subtitleText = !supportsAuth
        ? '免登录直连'
        : profile.isLoggedIn
        ? profile.settingsStatus
        : '点击登录同步收藏与云端进度';

    return TactilePress(
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.sm,
        ),
        decoration: BoxDecoration(
          color: context.surfaceColor,
          borderRadius: AppRadius.brCard,
          border: Border.all(color: context.hairlineBorderColor),
        ),
        child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: context.colorScheme.primaryContainer,
              borderRadius: AppRadius.brMd,
            ),
            child: Icon(
              supportsAuth
                  ? Icons.account_circle_outlined
                  : Icons.public_rounded,
              color: context.colorScheme.primary,
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        source.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.section(context).copyWith(
                          fontSize: 15,
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: badgeBg,
                        borderRadius: AppRadius.pill(24),
                      ),
                      child: Text(
                        badgeText,
                        style: AppTypography.meta(context).copyWith(
                          color: badgeFg,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  subtitleText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.meta(context).copyWith(
                    color: context.secondaryTextColor,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          if (!supportsAuth)
            Text(
              '就绪',
              style: AppTypography.meta(context).copyWith(
                color: context.successColor,
                fontWeight: FontWeight.w600,
              ),
            )
          else if (profile.isLoggedIn)
            OutlinedButton(
              onPressed: onTap == null
                  ? null
                  : () {
                      HapticFeedback.selectionClick();
                      onTap!();
                    },
              child: const Text('管理'),
            )
          else
            FilledButton(
              onPressed: onTap == null
                  ? null
                  : () {
                      HapticFeedback.selectionClick();
                      onTap!();
                    },
              child: const Text('去登录'),
            ),
        ],
      ),
      ),
    );
  }
}
