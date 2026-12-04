import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:joycomic/comic_source/built_in/nhentai.dart';
import 'package:joycomic/comic_source/comic_source.dart';
import 'package:joycomic/foundation/source_credential_store.dart';
import 'package:joycomic/network/nhentai/nhentai_network.dart';
import 'package:joycomic/theme/app_theme.dart';
import 'package:joycomic/views/auth/nhentai_verify_page.dart';

class _MemorySecretStore implements SecretKeyValueStore {
  final Map<String, String> _values = <String, String>{};

  @override
  Future<void> delete(String key) async {
    _values.remove(key);
  }

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async {
    _values[key] = value;
  }
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('joycomic_nh_verify_');
    ComicSource.dataPathProvider = () => tempDir.path;
    NhentaiNetwork.instance.clearCookies();
  });

  tearDown(() async {
    NhentaiNetwork.instance.clearCookies();
    ComicSource.sources.clear();
    ComicSource.dataPathProvider = null;
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('syncNhentaiSession persists Cookie + UA and initData restores them', () async {
    final secretStore = _MemorySecretStore();
    final store = SourceCredentialStore(secretStore);
    final network = NhentaiNetwork();
    final source = buildNhentaiSource(
      network: network,
      credentialStore: store,
    );

    final res = await syncNhentaiSession(
      cookie: 'cf_clearance=abc123; sessionid=xyz999',
      userAgent: 'CustomTestUA/1.0',
      source: source,
      network: network,
    );
    expect(res.error, isFalse);
    expect(source.isLogin, isTrue);
    expect(network.hasCookies, isTrue);
    expect(network.userAgent, 'CustomTestUA/1.0');

    // Simulate app restart with fresh NhentaiNetwork instance and same secret store.
    final restoredNetwork = NhentaiNetwork();
    final restoredSource = buildNhentaiSource(
      network: restoredNetwork,
      credentialStore: SourceCredentialStore(secretStore),
    );
    await restoredSource.initData!(restoredSource);
    expect(restoredNetwork.hasCookies, isTrue);
    expect(restoredNetwork.userAgent, 'CustomTestUA/1.0');
    expect(restoredNetwork.imageHeaders()['Cookie'], 'cf_clearance=abc123; sessionid=xyz999');
  });

  testWidgets('NhentaiVerifyPage manual mode syncs Cookie and User-Agent', (
    tester,
  ) async {
    final store = SourceCredentialStore(_MemorySecretStore());
    final source = buildNhentaiSource(
      network: NhentaiNetwork.instance,
      credentialStore: store,
    );
    ComicSource.sources.add(source);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const NhentaiVerifyPage(forceManualMode: true),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('nhentai-cookie-input')),
      'cf_clearance=manual_token; sessionid=sess_1',
    );
    await tester.enterText(
      find.byKey(const Key('nhentai-ua-input')),
      'VerifiedBrowserUA/2.0',
    );
    await tester.tap(find.byKey(const Key('nhentai-sync-button')));
    await tester.pumpAndSettle();

    expect(NhentaiNetwork.instance.hasCookies, isTrue);
    expect(NhentaiNetwork.instance.userAgent, 'VerifiedBrowserUA/2.0');
    expect(source.isLogin, isTrue);
  });
}
