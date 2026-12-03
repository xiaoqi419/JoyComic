/// 打赏作者页面（请作者喝杯咖啡）。
library;

import 'package:cached_network_image_ce/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/app_radius.dart';
import '../../theme/app_safe_area.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_theme_context.dart';
import '../../theme/app_typography.dart';

const String wechatDonateQrUrl =
    'https://ywbmimg.yqzynkj.cn/c8c85c2cc401e2ac434039ffa9985278.jpg';
const String alipayDonateQrUrl =
    'https://ywbmimg.yqzynkj.cn/8b838e5475d4b93dff99c5c817cc970d.jpg';

class DonatePage extends StatefulWidget {
  const DonatePage({super.key});

  @override
  State<DonatePage> createState() => _DonatePageState();
}

class _DonatePageState extends State<DonatePage> {
  int _channelIndex = 0;
  int _reloadTick = 0;

  bool get _isWechat => _channelIndex == 0;
  String get _activeUrl => _isWechat ? wechatDonateQrUrl : alipayDonateQrUrl;
  String get _activeLabel => _isWechat ? '微信赞赏码' : '支付宝收款码';

  Future<void> _copyLink() async {
    await Clipboard.setData(ClipboardData(text: _activeUrl));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('已复制$_activeLabel链接')));
  }

  void _openZoomDialog() {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        backgroundColor: dialogContext.surfaceColor,
        shape: const RoundedRectangleBorder(borderRadius: AppRadius.brXl),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Text(
                    _activeLabel,
                    style: AppTypography.section(dialogContext),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(dialogContext).pop(),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              ClipRRect(
                borderRadius: AppRadius.brLg,
                child: InteractiveViewer(
                  minScale: 1,
                  maxScale: 4,
                  child: _DonateQrImage(
                    url: _activeUrl,
                    reloadTick: _reloadTick,
                    size: 300,
                    onRetry: () => setState(() => _reloadTick++),
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                '双指可放大查看或长按截图后扫码',
                style: AppTypography.meta(dialogContext),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return Scaffold(
      backgroundColor: context.pageBackground,
      appBar: AppBar(title: const Text('请作者喝杯咖啡')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.lg,
          AppSpacing.md,
          bottomContentInset(context),
        ),
        children: [
          Container(
            padding: const EdgeInsets.all(AppSpacing.lg),
            decoration: BoxDecoration(
              color: context.surfaceColor,
              borderRadius: AppRadius.brCard,
              border: Border.all(color: context.hairlineBorderColor),
            ),
            child: Column(
              children: [
                Container(
                  width: 60,
                  height: 60,
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer,
                    borderRadius: AppRadius.brXl,
                  ),
                  child: Icon(
                    Icons.coffee_rounded,
                    size: 32,
                    color: scheme.onPrimaryContainer,
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  '感谢支持 JoyComic',
                  style: Theme.of(
                    context,
                  ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  '如果你喜欢这款纯原生阅读器，欢迎请作者喝杯咖啡。所有赞赏将用于持续适配源接口与优化阅读体验。',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: context.secondaryTextColor,
                    height: 1.55,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          SegmentedButton<int>(
            segments: const [
              ButtonSegment<int>(
                value: 0,
                icon: Icon(Icons.qr_code_2_rounded),
                label: Text('微信赞赏'),
              ),
              ButtonSegment<int>(
                value: 1,
                icon: Icon(Icons.account_balance_wallet_outlined),
                label: Text('支付宝赞赏'),
              ),
            ],
            selected: <int>{_channelIndex},
            onSelectionChanged: (selection) {
              setState(() => _channelIndex = selection.first);
            },
          ),
          const SizedBox(height: AppSpacing.md),
          Container(
            padding: const EdgeInsets.all(AppSpacing.lg),
            decoration: BoxDecoration(
              color: context.surfaceColor,
              borderRadius: AppRadius.brCard,
              border: Border.all(color: context.hairlineBorderColor),
            ),
            child: Column(
              children: [
                Text(_activeLabel, style: AppTypography.section(context)),
                const SizedBox(height: AppSpacing.md),
                GestureDetector(
                  onTap: _openZoomDialog,
                  child: Container(
                    padding: const EdgeInsets.all(AppSpacing.sm),
                    decoration: BoxDecoration(
                      color: context.elevatedSurfaceColor,
                      borderRadius: AppRadius.brLg,
                      border: Border.all(color: context.hairlineBorderColor),
                    ),
                    child: ClipRRect(
                      borderRadius: AppRadius.brMd,
                      child: _DonateQrImage(
                        url: _activeUrl,
                        reloadTick: _reloadTick,
                        size: 240,
                        onRetry: () => setState(() => _reloadTick++),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  '点击二维码可放大 · 截图后在${_isWechat ? '微信' : '支付宝'}扫一扫相册中打开',
                  textAlign: TextAlign.center,
                  style: AppTypography.meta(
                    context,
                  ).copyWith(color: context.secondaryTextColor),
                ),
                const SizedBox(height: AppSpacing.md),
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.sm,
                  alignment: WrapAlignment.center,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: _openZoomDialog,
                      icon: const Icon(Icons.zoom_in_rounded, size: 18),
                      label: const Text('放大查看'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _copyLink,
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      label: const Text('复制图片链接'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DonateQrImage extends StatelessWidget {
  const _DonateQrImage({
    required this.url,
    required this.reloadTick,
    required this.size,
    required this.onRetry,
  });

  final String url;
  final int reloadTick;
  final double size;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CachedNetworkImage(
        key: ValueKey<String>('$url-$reloadTick'),
        imageUrl: url,
        fit: BoxFit.contain,
        placeholder: (_, __) => Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(strokeWidth: 2),
              const SizedBox(height: AppSpacing.sm),
              Text('正在加载收款码…', style: AppTypography.meta(context)),
            ],
          ),
        ),
        errorBuilder: (_, __, ___) => Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.broken_image_outlined,
                size: 36,
                color: context.secondaryTextColor,
              ),
              const SizedBox(height: AppSpacing.xs),
              Text('收款码加载失败', style: AppTypography.meta(context)),
              const SizedBox(height: AppSpacing.xs),
              TextButton(onPressed: onRetry, child: const Text('重试')),
            ],
          ),
        ),
      ),
    );
  }
}
