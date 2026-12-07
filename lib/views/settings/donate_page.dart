/// 打赏作者页面（请作者喝杯咖啡）。
library;

import 'package:flutter/material.dart';

import '../../theme/app_radius.dart';
import '../../theme/app_safe_area.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_theme_context.dart';
import '../../theme/app_typography.dart';

const String wechatDonateQrAsset = 'assets/donate/wechat_qr.jpg';
const String alipayDonateQrAsset = 'assets/donate/alipay_qr.jpg';

class DonatePage extends StatefulWidget {
  const DonatePage({super.key});

  @override
  State<DonatePage> createState() => _DonatePageState();
}

class _DonatePageState extends State<DonatePage> {
  int _channelIndex = 0;

  bool get _isWechat => _channelIndex == 0;
  String get _activeAsset =>
      _isWechat ? wechatDonateQrAsset : alipayDonateQrAsset;
  String get _activeLabel => _isWechat ? '微信赞赏码' : '支付宝收款码';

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
                    assetPath: _activeAsset,
                    size: 300,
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
                  '感谢支持 Joy Comic',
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
                        assetPath: _activeAsset,
                        size: 240,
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
                FilledButton.tonalIcon(
                  onPressed: _openZoomDialog,
                  icon: const Icon(Icons.zoom_in_rounded, size: 18),
                  label: const Text('放大查看'),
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
    required this.assetPath,
    required this.size,
  });

  final String assetPath;
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: Image.asset(
        assetPath,
        key: ValueKey<String>(assetPath),
        fit: BoxFit.contain,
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
              Text('收款码资源加载失败', style: AppTypography.meta(context)),
            ],
          ),
        ),
      ),
    );
  }
}
