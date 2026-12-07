import 'package:flutter/material.dart';
import 'package:joycomic/theme/app_theme_context.dart';

import '../../comic_source/comic_source.dart';
import '../../comic_source/source_adapter.dart';
import '../../comic_source/source_registry.dart';
import '../../comic_source/source_speed_test.dart';
import '../../foundation/app_data.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_safe_area.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';

class SourceManagerPage extends StatefulWidget {
  const SourceManagerPage({super.key});

  @override
  State<SourceManagerPage> createState() => _SourceManagerPageState();
}

class _SourceManagerPageState extends State<SourceManagerPage> {
  late Set<String> _enabled = AppData.instance.enabledSources;
  final Map<String, String> _selectedApiBySource = <String, String>{};
  final Map<String, String> _selectedImageBySource = <String, String>{};
  bool _saving = false;
  bool _testingSpeed = false;

  List<SourceDescriptor> _currentDescriptors() {
    final descriptors = SourceRegistry.allDescriptors;
    if (descriptors.isNotEmpty) return descriptors;
    return [
      for (final key in ComicSource.builtInMap.keys)
        SourceDescriptor(
          key: key,
          name: ComicSource.find(key)?.name ?? key,
          version: ComicSource.find(key)?.version ?? '',
          kind: SourceAdapterKind.native,
        ),
    ];
  }

  Future<void> _runSpeedTest() async {
    if (_saving || _testingSpeed) return;
    setState(() => _testingSpeed = true);
    try {
      final reports = await SourceSpeedTester.instance.testAllEnabledSources(
        applyFastest: true,
      );
      if (!mounted) return;
      setState(() {
        for (final report in reports) {
          final api = report.fastestApi?.candidate.url;
          final img = report.fastestImage?.candidate.url;
          if (api != null) _selectedApiBySource[report.sourceKey] = api;
          if (img != null) _selectedImageBySource[report.sourceKey] = img;
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已完成 ${reports.length} 个漫画源线路优选')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('测速失败：$error')));
    } finally {
      if (mounted) setState(() => _testingSpeed = false);
    }
  }

  void _selectEndpoint(
    SourceDescriptor descriptor,
    SourceEndpointCandidate candidate,
  ) {
    final source = ComicSource.find(descriptor.key);
    final adapter = SourceRegistry.findAdapter(descriptor.key);
    if (source != null && adapter != null) {
      adapter.applyFastestEndpoints(
        source,
        apiUrl: candidate.kind == EndpointKind.api ? candidate.url : null,
        imageUrl: candidate.kind == EndpointKind.image ? candidate.url : null,
      );
      SourceSpeedTester.instance.markEndpointsUpdated(<String>{descriptor.key});
    }
    setState(() {
      if (candidate.kind == EndpointKind.api) {
        _selectedApiBySource[descriptor.key] = candidate.url;
      } else {
        _selectedImageBySource[descriptor.key] = candidate.url;
      }
    });
    final host = Uri.tryParse(candidate.url)?.host ?? candidate.label;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('已切换 ${descriptor.name} 节点：$host')));
  }

  Future<void> _toggle(String key, bool enabled) async {
    if (_saving) return;
    final next = Set<String>.of(_enabled);
    enabled ? next.add(key) : next.remove(key);
    if (next.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('至少保留一个漫画源')));
      return;
    }

    setState(() => _saving = true);
    try {
      final persisted = await AppData.instance.prefs.setStringList(
        'enabledSources',
        next.toList(growable: false),
      );
      if (!persisted) throw StateError('源设置保存失败');
      await ComicSource.reload(next);
      if (!mounted) return;
      setState(() => _enabled = next);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('更新漫画源失败：$error')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _importRuleSource() async {
    if (_saving) return;
    final controller = TextEditingController();
    final rawJson = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('导入 JSON 规则源'),
        content: TextField(
          controller: controller,
          maxLines: 8,
          decoration: const InputDecoration(
            hintText: '{"key":"demo","name":"示例源","baseUrl":"https://..."}',
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(controller.text),
            child: const Text('导入'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (rawJson == null || rawJson.trim().isEmpty || !mounted) return;

    setState(() => _saving = true);
    try {
      final rule = await SourceRegistry.registerRuleJson(
        rawJson,
        prefs: AppData.instance.prefs,
      );
      final next = Set<String>.of(_enabled)..add(rule.key);
      await AppData.instance.prefs.setStringList(
        'enabledSources',
        next.toList(growable: false),
      );
      await ComicSource.reload(next);
      if (!mounted) return;
      setState(() => _enabled = next);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('已导入并启用：${rule.name}')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('导入规则源失败：$error')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _removeRuleSource(SourceDescriptor descriptor) async {
    if (_saving || !descriptor.removable) return;
    final next = Set<String>.of(_enabled)..remove(descriptor.key);
    if (next.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('至少保留一个已启用的漫画源')));
      return;
    }

    setState(() => _saving = true);
    try {
      await SourceRegistry.removeRuleSource(
        descriptor.key,
        prefs: AppData.instance.prefs,
      );
      await AppData.instance.prefs.setStringList(
        'enabledSources',
        next.toList(growable: false),
      );
      await ComicSource.reload(next);
      if (!mounted) return;
      setState(() => _enabled = next);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('移除规则源失败：$error')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  ({Color bg, Color fg, String label}) _tierStyle(
    BuildContext context,
    EndpointSpeedResult? result,
  ) {
    if (result == null) {
      return (
        bg: context.elevatedSurfaceColor,
        fg: context.secondaryTextColor,
        label: '待测速',
      );
    }
    return switch (result.quality) {
      EndpointQuality.smooth => (
        bg: context.successColor.withValues(alpha: 0.14),
        fg: context.successColor,
        label: '${result.latencyMs}ms · ${result.qualityLabel}',
      ),
      EndpointQuality.normal => (
        bg: context.warningColor.withValues(alpha: 0.14),
        fg: context.warningColor,
        label: '${result.latencyMs}ms · ${result.qualityLabel}',
      ),
      EndpointQuality.laggy || EndpointQuality.unreachable => (
        bg: context.colorScheme.error.withValues(alpha: 0.14),
        fg: context.colorScheme.error,
        label: result.reachable ? '${result.latencyMs}ms · 卡顿' : '超时',
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final descriptors = _currentDescriptors();
    final scheme = context.colorScheme;
    return Scaffold(
      backgroundColor: context.pageBackground,
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.sm,
            AppSpacing.md,
            bottomContentInset(context),
          ),
          children: <Widget>[
            // Editorial header with vermilion speed-test pill CTA
            Row(
              children: <Widget>[
                IconButton(
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                  icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 19),
                  onPressed: () => Navigator.of(context).maybePop(),
                  tooltip: '返回',
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text('源管理与测速', style: AppTypography.section(context)),
                      Text(
                        '启动自动择优最快 API 与图床 CDN',
                        style: AppTypography.meta(context).copyWith(
                          color: context.secondaryTextColor,
                        ),
                      ),
                    ],
                  ),
                ),
                FilledButton.icon(
                  key: const Key('source-manager-speed-test'),
                  onPressed: _saving || _testingSpeed ? null : _runSpeedTest,
                  style: FilledButton.styleFrom(
                    backgroundColor: scheme.primary,
                    foregroundColor: scheme.onPrimary,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: AppRadius.pill(36),
                    ),
                  ),
                  icon: _testingSpeed
                      ? SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: scheme.onPrimary,
                          ),
                        )
                      : const Icon(Icons.bolt_rounded, size: 16),
                  label: Text(_testingSpeed ? '测速中...' : '一键测速'),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            for (final descriptor in descriptors)
              _buildSourceSection(context, descriptor),
            // Custom declarative JSON rule source slot
            Container(
              padding: const EdgeInsets.only(top: AppSpacing.md),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: context.hairlineBorderColor, width: 0.6),
                ),
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '自定义 JSON 规则源',
                          style: AppTypography.cardTitle(context),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '通过统一适配器沙盒导入第三方规则',
                          style: AppTypography.meta(context).copyWith(
                            color: context.secondaryTextColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  InkWell(
                    onTap: _saving ? null : _importRuleSource,
                    borderRadius: AppRadius.pill(28),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: context.elevatedSurfaceColor,
                        borderRadius: AppRadius.pill(28),
                        border: Border.all(color: context.hairlineBorderColor),
                      ),
                      child: Text(
                        '+ 导入规则',
                        style: AppTypography.meta(context).copyWith(
                          fontWeight: FontWeight.w600,
                          color: context.primaryTextColor,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSourceSection(BuildContext context, SourceDescriptor descriptor) {
    final isEnabled = _enabled.contains(descriptor.key);
    final report = SourceSpeedTester.instance.latestReports[descriptor.key];
    final candidates =
        SourceRegistry.findAdapter(descriptor.key)?.endpointCandidates ??
        const <SourceEndpointCandidate>[];
    final apiCandidates = candidates
        .where((c) => c.kind == EndpointKind.api)
        .toList(growable: false);
    final imageCandidates = candidates
        .where((c) => c.kind == EndpointKind.image)
        .toList(growable: false);
    final kindLabel = descriptor.kind == SourceAdapterKind.native
        ? '内置原生适配器'
        : 'JSON 规则源';
    final versionLabel = descriptor.version.isNotEmpty
        ? ' v${descriptor.version}'
        : '';

    return Container(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: context.hairlineBorderColor, width: 0.6),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            descriptor.name,
                            style: AppTypography.section(context).copyWith(
                              fontSize: 16,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: isEnabled
                                ? context.successColor.withValues(alpha: 0.14)
                                : context.elevatedSurfaceColor,
                            borderRadius: AppRadius.pill(20),
                          ),
                          child: Text(
                            isEnabled ? '已启用' : '未启用',
                            style: AppTypography.meta(context).copyWith(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: isEnabled
                                  ? context.successColor
                                  : context.tertiaryTextColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$kindLabel$versionLabel'
                      '${descriptor.description.isNotEmpty ? ' · ${descriptor.description}' : ''}',
                      style: AppTypography.meta(context).copyWith(
                        color: context.secondaryTextColor,
                      ),
                    ),
                  ],
                ),
              ),
              if (descriptor.removable)
                IconButton(
                  tooltip: '删除规则源',
                  onPressed: _saving
                      ? null
                      : () => _removeRuleSource(descriptor),
                  icon: const Icon(Icons.delete_outline_rounded, size: 20),
                ),
              Switch.adaptive(
                key: ValueKey<String>('source-manager-${descriptor.key}'),
                value: isEnabled,
                onChanged: _saving
                    ? null
                    : (value) => _toggle(descriptor.key, value),
              ),
            ],
          ),
          if (isEnabled && apiCandidates.isNotEmpty) ...[
            const SizedBox(height: 10),
            _buildEndpointGroup(
              context,
              title: 'API 接口节点',
              descriptor: descriptor,
              candidates: apiCandidates,
              results: report?.apiResults,
              selectedUrl:
                  _selectedApiBySource[descriptor.key] ??
                  report?.fastestApi?.candidate.url ??
                  apiCandidates.first.url,
            ),
          ],
          if (isEnabled && imageCandidates.isNotEmpty) ...[
            const SizedBox(height: 10),
            _buildEndpointGroup(
              context,
              title: '图片 CDN 节点',
              descriptor: descriptor,
              candidates: imageCandidates,
              results: report?.imageResults,
              selectedUrl:
                  _selectedImageBySource[descriptor.key] ??
                  report?.fastestImage?.candidate.url ??
                  imageCandidates.first.url,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildEndpointGroup(
    BuildContext context, {
    required String title,
    required SourceDescriptor descriptor,
    required List<SourceEndpointCandidate> candidates,
    required List<EndpointSpeedResult>? results,
    required String selectedUrl,
  }) {
    final resultByUrl = <String, EndpointSpeedResult>{
      if (results != null)
        for (final r in results) r.candidate.url: r,
    };
    final scheme = context.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          title,
          style: AppTypography.meta(context).copyWith(
            fontWeight: FontWeight.w600,
            color: context.tertiaryTextColor,
          ),
        ),
        const SizedBox(height: 6),
        for (final candidate in candidates)
          Builder(
            builder: (context) {
              final result = resultByUrl[candidate.url];
              final selected = candidate.url == selectedUrl;
              final tier = _tierStyle(context, result);
              final host =
                  Uri.tryParse(candidate.url)?.host ?? candidate.label;
              return Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: InkWell(
                  onTap: () => _selectEndpoint(descriptor, candidate),
                  borderRadius: AppRadius.brMd,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: selected
                          ? context.surfaceColor
                          : context.elevatedSurfaceColor,
                      borderRadius: AppRadius.brMd,
                      border: Border.all(
                        color: selected
                            ? scheme.primary
                            : context.hairlineBorderColor,
                        width: selected ? 1 : 0.5,
                      ),
                    ),
                    child: Row(
                      children: <Widget>[
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: selected
                                ? scheme.primary
                                : context.tertiaryTextColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            host.isNotEmpty ? host : candidate.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTypography.meta(context).copyWith(
                              color: context.primaryTextColor,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: tier.bg,
                            borderRadius: AppRadius.pill(20),
                          ),
                          child: Text(
                            tier.label,
                            style: AppTypography.meta(context).copyWith(
                              fontSize: 11,
                              color: tier.fg,
                              fontWeight: FontWeight.w600,
                              fontFeatures: const <FontFeature>[
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}
