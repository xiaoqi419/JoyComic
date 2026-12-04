/// Manual WebView verification and Cookie/User-Agent sync page for nHentai.
library;

import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../comic_source/comic_source.dart';
import '../../foundation/source_session_notifier.dart';
import '../../network/nhentai/nhentai_network.dart';
import '../../network/res.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_safe_area.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_theme_context.dart';
import '../../theme/app_typography.dart';

/// Applies and persists the verified nHentai Cookie + User-Agent pair.
Future<Res<bool>> syncNhentaiSession({
  required String cookie,
  String? userAgent,
  ComicSource? source,
  NhentaiNetwork? network,
}) async {
  final cleanCookie = cookie.trim();
  if (cleanCookie.isEmpty) {
    return const Res.error('Cookie 不能为空，请先完成页面验证并重试');
  }
  final client = network ?? NhentaiNetwork.instance;
  final effectiveUa = (userAgent ?? '').trim().isNotEmpty
      ? userAgent!.trim()
      : client.userAgent;

  final targetSource = source ?? ComicSource.find('nhentai');
  if (targetSource?.account?.login != null) {
    final res = await targetSource!.account!.login!(cleanCookie, effectiveUa);
    if (res.error) return res;
  } else {
    final header = cleanCookie.contains('=')
        ? cleanCookie
        : 'sessionid=$cleanCookie';
    client.setCookieHeader(header);
    client.setUserAgent(effectiveUa);
  }

  SourceSessionNotifier.instance.notifyChanged('nhentai');
  return const Res(true);
}

String _decodeJsStringResult(Object raw) {
  final text = raw.toString().trim();
  if (text.isEmpty || text == 'null' || text == 'undefined') return '';
  if (text.startsWith('"') && text.endsWith('"')) {
    try {
      final decoded = jsonDecode(text);
      if (decoded is String) return decoded;
    } catch (_) {
      return text.substring(1, text.length - 1);
    }
  }
  return text;
}

class NhentaiVerifyPage extends StatefulWidget {
  const NhentaiVerifyPage({super.key, this.forceManualMode = false});

  final bool forceManualMode;

  @override
  State<NhentaiVerifyPage> createState() => _NhentaiVerifyPageState();
}

class _NhentaiVerifyPageState extends State<NhentaiVerifyPage> {
  late bool _manualMode;
  bool _syncing = false;
  bool _loadingPage = true;
  WebViewController? _webController;

  late final TextEditingController _cookieCtrl = TextEditingController();
  late final TextEditingController _uaCtrl = TextEditingController(
    text: NhentaiNetwork.instance.userAgent,
  );

  bool get _supportsEmbeddedWebView =>
      !kIsWeb && (Platform.isIOS || Platform.isAndroid);

  @override
  void initState() {
    super.initState();
    _manualMode = widget.forceManualMode || !_supportsEmbeddedWebView;
    if (!_manualMode) {
      _initWebView();
    }
  }

  void _initWebView() {
    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (mounted) setState(() => _loadingPage = true);
          },
          onPageFinished: (_) {
            if (mounted) setState(() => _loadingPage = false);
          },
        ),
      )
      ..loadRequest(Uri.parse(NhentaiNetwork.instance.baseUrl));
    _webController = controller;
  }

  @override
  void dispose() {
    _cookieCtrl.dispose();
    _uaCtrl.dispose();
    super.dispose();
  }

  Future<void> _syncFromWebView() async {
    final controller = _webController;
    if (controller == null || _syncing) return;
    setState(() => _syncing = true);
    try {
      final rawCookie = await controller.runJavaScriptReturningResult(
        'document.cookie',
      );
      final rawUa = await controller.runJavaScriptReturningResult(
        'navigator.userAgent',
      );
      final cookie = _decodeJsStringResult(rawCookie);
      final ua = _decodeJsStringResult(rawUa);
      final res = await syncNhentaiSession(cookie: cookie, userAgent: ua);
      if (!mounted) return;
      if (res.error) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(res.errorMessageWithoutNull)),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('nHentai 会话 Cookie 与 UA 已同步')),
        );
        context.pop(true);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('读取网页会话失败：$e')));
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _syncFromManualInputs() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    final res = await syncNhentaiSession(
      cookie: _cookieCtrl.text,
      userAgent: _uaCtrl.text,
    );
    if (!mounted) return;
    setState(() => _syncing = false);
    if (res.error) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(res.errorMessageWithoutNull)),
      );
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('nHentai 会话 Cookie 与 UA 已同步')),
    );
    context.pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.pageBackground,
      appBar: AppBar(
        title: const Text('nHentai 会话验证'),
        backgroundColor: context.pageBackground,
        actions: [
          if (_supportsEmbeddedWebView)
            IconButton(
              tooltip: _manualMode ? '切换 WebView 验证' : '手动粘贴 Cookie',
              icon: Icon(
                _manualMode ? Icons.web_outlined : Icons.edit_note_rounded,
              ),
              onPressed: () {
                setState(() {
                  _manualMode = !_manualMode;
                  if (!_manualMode && _webController == null) {
                    _initWebView();
                  }
                });
              },
            ),
          if (!_manualMode)
            TextButton(
              onPressed: _syncing ? null : _syncFromWebView,
              child: Text(_syncing ? '同步中...' : '同步会话'),
            ),
        ],
      ),
      body: _manualMode ? _buildManualForm(context) : _buildWebViewBody(context),
    );
  }

  Widget _buildWebViewBody(BuildContext context) {
    final controller = _webController;
    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md,
            vertical: AppSpacing.xs,
          ),
          color: context.semanticColors.surfaceMuted,
          child: Text(
            '请在下方页面中手动完成 Cloudflare 验证（如需要也可顺便登录），随后点击右上角“同步会话”。',
            style: AppTypography.meta(context).copyWith(
              color: context.secondaryTextColor,
            ),
          ),
        ),
        if (_loadingPage) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: controller == null
              ? const SizedBox.shrink()
              : WebViewWidget(controller: controller),
        ),
      ],
    );
  }

  Widget _buildManualForm(BuildContext context) {
    return ListView(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.md,
        bottomContentInset(context),
      ),
      children: [
        Container(
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: context.surfaceColor,
            borderRadius: AppRadius.brLg,
            border: Border.all(color: context.hairlineBorderColor),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '手动同步浏览器会话',
                style: AppTypography.section(context).copyWith(fontSize: 15),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                '在浏览器打开 nHentai 完成验证后，从开发者工具复制 Cookie（需包含 cf_clearance）及对应的 User-Agent。',
                style: AppTypography.meta(context).copyWith(
                  color: context.secondaryTextColor,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              OutlinedButton.icon(
                onPressed: () async {
                  final uri = Uri.parse(NhentaiNetwork.instance.baseUrl);
                  if (await canLaunchUrl(uri)) {
                    await launchUrl(uri);
                  }
                },
                icon: const Icon(Icons.open_in_new_rounded, size: 18),
                label: const Text('在浏览器中打开 nHentai'),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        TextField(
          key: const Key('nhentai-cookie-input'),
          controller: _cookieCtrl,
          maxLines: 3,
          decoration: InputDecoration(
            labelText: 'Cookie',
            hintText: '粘贴 cf_clearance=...; sessionid=...',
            filled: true,
            fillColor: context.surfaceColor,
            border: OutlineInputBorder(
              borderRadius: AppRadius.brLg,
              borderSide: BorderSide(color: context.borderColor),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        TextField(
          key: const Key('nhentai-ua-input'),
          controller: _uaCtrl,
          maxLines: 2,
          decoration: InputDecoration(
            labelText: 'User-Agent',
            hintText: '需与获取 cf_clearance 时保持一致',
            filled: true,
            fillColor: context.surfaceColor,
            border: OutlineInputBorder(
              borderRadius: AppRadius.brLg,
              borderSide: BorderSide(color: context.borderColor),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        SizedBox(
          height: 48,
          child: FilledButton(
            key: const Key('nhentai-sync-button'),
            onPressed: _syncing ? null : _syncFromManualInputs,
            style: FilledButton.styleFrom(shape: const StadiumBorder()),
            child: Text(_syncing ? '同步中...' : '同步会话并生效'),
          ),
        ),
      ],
    );
  }
}
