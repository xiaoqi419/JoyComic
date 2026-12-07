/// Built-in native source adapters for complex crypto and image-descrambling sources.
library;

import '../domain_discovery.dart';
import '../../network/eh/eh_network.dart';
import '../../network/hitomi/hitomi_network.dart';
import '../../network/htmanga/htmanga_network.dart';
import '../../network/jm/jm_headers.dart';
import '../../network/jm/jm_image.dart';
import '../../network/jm/jm_network.dart'
    show JmNetwork, jmBuiltInDomains, jmBuiltInImgUrls;
import '../../network/nhentai/nhentai_network.dart';
import '../../network/picacg/picacg_headers.dart' show picacgApiKey;
import '../../network/picacg/picacg_media.dart';
import '../../network/picacg/picacg_network.dart'
    show PicacgNetwork, picacgApiHosts, picacgRouteLabels;
import '../comic_source.dart';
import '../source_adapter.dart';
import '../source_speed_test.dart';
import 'eh.dart';
import 'hitomi.dart';
import 'htmanga.dart';
import 'jm.dart';
import 'nhentai.dart';
import 'picacg.dart';

/// Native Dart adapter for PicACG (HMAC-SHA256 headers and channel selection).
class PicacgSourceAdapter extends ComicSourceAdapter {
  const PicacgSourceAdapter();

  @override
  SourceDescriptor get descriptor => const SourceDescriptor(
        key: 'picacg',
        name: '哔咔',
        version: '1.0.0',
        kind: SourceAdapterKind.native,
        description: '内置哔咔原生适配器（HMAC-SHA256 签名鉴权）',
        capabilities: SourceCapabilities(
          supportsHome: true,
          supportsCategories: true,
          supportsSearch: true,
          supportsComments: true,
          supportsFavorites: true,
          requiresLogin: true,
        ),
      );

  @override
  Future<void> discoverEndpoints() async {
    await PicacgNetwork().resolveSmartDns();
  }

  @override
  List<SourceEndpointCandidate> get endpointCandidates =>
      <SourceEndpointCandidate>[
        for (final entry in picacgApiHosts.entries)
          SourceEndpointCandidate(
            url: entry.value,
            label: picacgRouteLabels[entry.key] ?? '${entry.key} 接口',
            kind: EndpointKind.api,
            probePath: '/init',
            probeMethod: 'GET',
            headers: const <String, String>{
              'accept': 'application/vnd.picacomic.com.v1+json',
              'api-key': picacgApiKey,
              'User-Agent': 'okhttp/3.8.1',
            },
          ),
        for (final entry in picacgRouteFamilies.entries)
          SourceEndpointCandidate(
            url: 'https://storage1.${entry.value}',
            label: '${entry.key} 图床',
            kind: EndpointKind.image,
            probeMethod: 'GET',
            headers: picacgImageHeaders(),
          ),
      ];

  @override
  void applyFastestEndpoints(
    ComicSource source, {
    String? apiUrl,
    String? imageUrl,
  }) {
    var changed = false;
    final cleanApi = (apiUrl ?? '').trim();
    if (cleanApi.isNotEmpty) {
      source.data['apiBaseUrl'] = cleanApi;
      changed = true;
    }
    final cleanImage = (imageUrl ?? '').trim();
    if (cleanImage.isNotEmpty) {
      final preferredMedia = resolvePicacgRouteKey(cleanImage);
      picacgPreferredMediaDomain = preferredMedia;
      source.data['preferredMediaDomain'] = preferredMedia;
      changed = true;
    }
    if (changed) {
      source.saveData();
    }
  }

  @override
  ComicSource buildSource() => buildPicacgSource();
}

/// Native Dart adapter for JMComic (AES-ECB decryption and page descrambling).
class JmSourceAdapter extends ComicSourceAdapter {
  const JmSourceAdapter();

  @override
  SourceDescriptor get descriptor => const SourceDescriptor(
        key: 'jm',
        name: '禁漫',
        version: '1.0.0',
        kind: SourceAdapterKind.native,
        description: '内置禁漫原生适配器（AES-ECB 解密与像素解扰）',
        capabilities: SourceCapabilities(
          supportsHome: true,
          supportsCategories: true,
          supportsSearch: true,
          supportsComments: true,
          supportsFavorites: true,
          hasImageTransform: true,
        ),
      );

  @override
  Future<void> discoverEndpoints() async {
    await JmNetwork().discoverBootstrapDomains();
  }

  @override
  List<SourceEndpointCandidate> get endpointCandidates {
    final mergedApiUrls = SourceDomainRegistry.instance.mergeApiCandidates(
      'jm',
      <String>[for (final domain in jmBuiltInDomains) 'https://$domain'],
      orderByHealth: false,
    );
    return <SourceEndpointCandidate>[
      for (final apiUrl in mergedApiUrls)
        SourceEndpointCandidate(
          url: apiUrl,
          label: Uri.tryParse(apiUrl)?.host ?? apiUrl,
          kind: EndpointKind.api,
          probePath: '/setting',
          probeMethod: 'GET',
          headers: const <String, String>{'User-Agent': 'Mozilla/5.0'},
        ),
      for (final imgUrl in jmBuiltInImgUrls)
        SourceEndpointCandidate(
          url: imgUrl,
          label: Uri.tryParse(imgUrl)?.host ?? imgUrl,
          kind: EndpointKind.image,
          headers: imageHeaders(),
        ),
    ];
  }

  @override
  void applyFastestEndpoints(
    ComicSource source, {
    String? apiUrl,
    String? imageUrl,
  }) {
    var changed = false;
    final cleanApi = (apiUrl ?? '').trim();
    if (cleanApi.isNotEmpty) {
      final host = Uri.tryParse(cleanApi)?.host ?? '';
      source.data['apiBaseUrl'] = cleanApi;
      if (host.isNotEmpty) {
        source.data['preferredDomain'] = host;
      }
      changed = true;
    }
    final cleanImage = (imageUrl ?? '').trim();
    if (cleanImage.isNotEmpty) {
      final resolved = resolveJmImageBaseUrl(cleanImage);
      source.data['imageBaseUrl'] = resolved;
      jmBaseUrl = resolved;
      changed = true;
    }
    if (changed) {
      source.saveData();
    }
  }

  @override
  ComicSource buildSource() => buildJmSource();
}

/// Native Dart adapter for 绅士漫画 (Htmanga HTML/DOM scraping).
class HtmangaSourceAdapter extends ComicSourceAdapter {
  const HtmangaSourceAdapter();

  @override
  SourceDescriptor get descriptor => const SourceDescriptor(
        key: 'htmanga',
        name: '绅士漫画',
        version: '1.0.0',
        kind: SourceAdapterKind.native,
        description: '内置绅士漫画原生适配器（HTML/DOM 分类与画廊解析）',
        capabilities: SourceCapabilities(
          supportsHome: true,
          supportsCategories: true,
          supportsSearch: true,
          supportsFavorites: true,
        ),
      );

  @override
  List<SourceEndpointCandidate> get endpointCandidates =>
      <SourceEndpointCandidate>[
        for (final domain in htmangaBuiltInDomains)
          SourceEndpointCandidate(
            url: domain,
            label: Uri.tryParse(domain)?.host ?? domain,
            kind: EndpointKind.api,
            probePath: '/albums.html',
          ),
      ];

  @override
  void applyFastestEndpoints(
    ComicSource source, {
    String? apiUrl,
    String? imageUrl,
  }) {
    final cleanApi = (apiUrl ?? '').trim();
    if (cleanApi.isEmpty) return;
    HtmangaNetwork.instance.setBaseUrl(cleanApi);
    source.data['apiBaseUrl'] = HtmangaNetwork.instance.baseUrl;
    source.saveData();
  }

  @override
  ComicSource buildSource() => buildHtmangaSource();
}

/// Native Dart adapter for Hitomi.la (binary .nozomi + gg.js dynamic resolver).
class HitomiSourceAdapter extends ComicSourceAdapter {
  const HitomiSourceAdapter();

  @override
  SourceDescriptor get descriptor => const SourceDescriptor(
        key: 'hitomi',
        name: 'Hitomi.la',
        version: '1.0.0',
        kind: SourceAdapterKind.native,
        description: '内置 Hitomi.la 原生适配器（二进制 .nozomi 与 gg.js 解析）',
        capabilities: SourceCapabilities(
          supportsHome: true,
          supportsCategories: true,
          supportsSearch: true,
          requiresLogin: false,
        ),
      );

  @override
  List<SourceEndpointCandidate> get endpointCandidates =>
      <SourceEndpointCandidate>[
        for (final domain in hitomiBuiltInDomains)
          SourceEndpointCandidate(
            url: 'https://ltn.$domain',
            label: domain,
            kind: EndpointKind.api,
            probePath: '/gg.js',
          ),
      ];

  @override
  void applyFastestEndpoints(
    ComicSource source, {
    String? apiUrl,
    String? imageUrl,
  }) {
    final cleanApi = (apiUrl ?? '').trim();
    if (cleanApi.isEmpty) return;
    HitomiNetwork.instance.setBaseDomain(cleanApi);
    source.data['apiBaseUrl'] = HitomiNetwork.instance.baseDomain;
    source.saveData();
  }

  @override
  ComicSource buildSource() => buildHitomiSource();
}

/// Native Dart adapter for E-Hentai / ExHentai (HTML/DOM scraping + Cookie auth).
class EhSourceAdapter extends ComicSourceAdapter {
  const EhSourceAdapter();

  @override
  SourceDescriptor get descriptor => const SourceDescriptor(
        key: 'eh',
        name: 'E-Hentai',
        version: '1.0.0',
        kind: SourceAdapterKind.native,
        description: '内置 E-Hentai / ExHentai 原生适配器（画廊解析与 Cookie 鉴权）',
        capabilities: SourceCapabilities(
          supportsHome: true,
          supportsCategories: true,
          supportsSearch: true,
          supportsComments: true,
        ),
      );

  @override
  List<SourceEndpointCandidate> get endpointCandidates =>
      <SourceEndpointCandidate>[
        for (final domain in ehBuiltInDomains)
          if (domain != exHentaiBaseUrl || EhNetwork.instance.hasAuthCookies)
            SourceEndpointCandidate(
              url: domain,
              label: Uri.tryParse(domain)?.host ?? domain,
              kind: EndpointKind.api,
              probePath: '/popular',
            ),
      ];

  @override
  void applyFastestEndpoints(
    ComicSource source, {
    String? apiUrl,
    String? imageUrl,
  }) {
    final cleanApi = (apiUrl ?? '').trim();
    if (cleanApi.isEmpty) return;
    if (cleanApi.contains('exhentai.org') && !EhNetwork.instance.hasAuthCookies) {
      return;
    }
    EhNetwork.instance.setBaseUrl(cleanApi);
    source.data['apiBaseUrl'] = EhNetwork.instance.baseUrl;
    source.saveData();
  }

  @override
  ComicSource buildSource() => buildEhSource();
}

/// Native Dart adapter for nHentai (HTML/JSON scraping).
class NhentaiSourceAdapter extends ComicSourceAdapter {
  const NhentaiSourceAdapter();

  @override
  SourceDescriptor get descriptor => const SourceDescriptor(
        key: 'nhentai',
        name: 'nHentai',
        version: '1.0.0',
        kind: SourceAdapterKind.native,
        description: '内置 nHentai 原生适配器（本子解析、评论与相关推荐）',
        capabilities: SourceCapabilities(
          supportsHome: true,
          supportsCategories: true,
          supportsSearch: true,
          supportsComments: true,
        ),
      );

  @override
  List<SourceEndpointCandidate> get endpointCandidates =>
      <SourceEndpointCandidate>[
        for (final domain in nhentaiBuiltInDomains)
          SourceEndpointCandidate(
            url: domain,
            label: Uri.tryParse(domain)?.host ?? domain,
            kind: EndpointKind.api,
            probePath: '/api/v2/galleries/popular',
          ),
      ];

  @override
  void applyFastestEndpoints(
    ComicSource source, {
    String? apiUrl,
    String? imageUrl,
  }) {
    final cleanApi = (apiUrl ?? '').trim();
    if (cleanApi.isEmpty) return;
    NhentaiNetwork.instance.setBaseUrl(cleanApi);
    source.data['apiBaseUrl'] = NhentaiNetwork.instance.baseUrl;
    source.saveData();
  }

  @override
  ComicSource buildSource() => buildNhentaiSource();
}
