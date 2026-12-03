import 'package:flutter/material.dart';

import '../../comic_source/comic_source.dart';
import '../../comic_source/source_adapter.dart';
import '../../comic_source/source_registry.dart';
import '../../comic_source/source_speed_test.dart';
import '../../foundation/app_data.dart';
import '../../theme/app_safe_area.dart';
import '../../theme/app_spacing.dart';

class SourceManagerPage extends StatefulWidget {
  const SourceManagerPage({super.key});

  @override
  State<SourceManagerPage> createState() => _SourceManagerPageState();
}

class _SourceManagerPageState extends State<SourceManagerPage> {
  late Set<String> _enabled = AppData.instance.enabledSources;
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

  String _formatEndpointSummary(String prefix, EndpointSpeedResult? result) {
    if (result == null) return '$prefix: 不可达';
    final host =
        Uri.tryParse(result.candidate.url)?.host ?? result.candidate.label;
    final latency = result.latencyMs == null ? '-' : '${result.latencyMs}ms';
    return '$prefix: $host ($latency · ${result.qualityLabel})';
  }

  String _subtitleFor(SourceDescriptor descriptor, bool isEnabled) {
    final kindLabel = descriptor.kind == SourceAdapterKind.native
        ? '内置原生适配器'
        : 'JSON 规则源';
    final versionLabel =
        descriptor.version.isNotEmpty ? ' v${descriptor.version}' : '';
    final statusLabel = isEnabled ? '已启用' : '未启用';
    final baseLine = '$kindLabel$versionLabel · $statusLabel';
    final report = SourceSpeedTester.instance.latestReports[descriptor.key];
    if (!isEnabled || report == null) return baseLine;
    final parts = <String>[
      if (report.apiResults.isNotEmpty)
        _formatEndpointSummary('API', report.fastestApi),
      if (report.imageResults.isNotEmpty)
        _formatEndpointSummary('图床', report.fastestImage),
    ];
    if (parts.isEmpty) return baseLine;
    return '$baseLine\n${parts.join(' | ')}';
  }

  @override
  Widget build(BuildContext context) {
    final descriptors = _currentDescriptors();
    return Scaffold(
      appBar: AppBar(
        title: const Text('源管理'),
        actions: <Widget>[
          IconButton(
            key: const Key('source-manager-speed-test'),
            tooltip: '测速并优选线路',
            onPressed: _saving || _testingSpeed ? null : _runSpeedTest,
            icon: const Icon(Icons.speed_rounded),
          ),
          IconButton(
            tooltip: '导入规则源',
            onPressed: _saving ? null : _importRuleSource,
            icon: const Icon(Icons.add_rounded),
          ),
        ],
      ),
      body: ListView(
        padding: EdgeInsets.only(
          top: AppSpacing.sm,
          bottom: bottomContentInset(context),
        ),
        children: <Widget>[
          const Padding(
            padding: EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.sm,
              AppSpacing.md,
              AppSpacing.md,
            ),
            child: Text('统一插件注册表管理原生适配器与 JSON 规则源。启用状态与账号登录相互独立。'),
          ),
          for (final descriptor in descriptors)
            SwitchListTile(
              key: ValueKey<String>('source-manager-${descriptor.key}'),
              title: Text(descriptor.name),
              subtitle: Text(
                _subtitleFor(descriptor, _enabled.contains(descriptor.key)),
              ),
              isThreeLine:
                  _enabled.contains(descriptor.key) &&
                  SourceSpeedTester.instance.latestReports.containsKey(
                    descriptor.key,
                  ),
              secondary: descriptor.removable
                  ? IconButton(
                      tooltip: '删除规则源',
                      onPressed: _saving
                          ? null
                          : () => _removeRuleSource(descriptor),
                      icon: const Icon(Icons.delete_outline_rounded),
                    )
                  : null,
              value: _enabled.contains(descriptor.key),
              onChanged: _saving
                  ? null
                  : (value) => _toggle(descriptor.key, value),
            ),
          if (_saving || _testingSpeed)
            const Padding(
              padding: EdgeInsets.all(AppSpacing.lg),
              child: Center(child: CircularProgressIndicator()),
            ),
        ],
      ),
    );
  }
}
