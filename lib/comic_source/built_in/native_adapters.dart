/// Built-in native source adapters for complex crypto and image-descrambling sources.
library;

import '../../network/jm/jm_headers.dart';
import '../../network/jm/jm_image.dart';
import '../../network/jm/jm_network.dart'
    show jmBuiltInDomains, jmBuiltInImgUrls;
import '../../network/picacg/picacg_media.dart';
import '../../network/picacg/picacg_network.dart' show picacgApiHosts;
import '../comic_source.dart';
import '../source_adapter.dart';
import '../source_speed_test.dart';
import 'jm.dart';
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
  List<SourceEndpointCandidate> get endpointCandidates =>
      <SourceEndpointCandidate>[
        for (final entry in picacgApiHosts.entries)
          SourceEndpointCandidate(
            url: entry.value,
            label: '${entry.key} 接口',
            kind: EndpointKind.api,
            probePath: '/init',
          ),
        SourceEndpointCandidate(
          url: 'https://storage1.go2778.com',
          label: 'go2778 图床',
          kind: EndpointKind.image,
          headers: picacgImageHeaders(),
        ),
        SourceEndpointCandidate(
          url: 'https://storage1.picacomic.com',
          label: 'picacomic 图床',
          kind: EndpointKind.image,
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
      final preferredMedia = cleanImage.contains('picacomic')
          ? 'picacomic'
          : 'go2778';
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
  List<SourceEndpointCandidate> get endpointCandidates =>
      <SourceEndpointCandidate>[
        for (final domain in jmBuiltInDomains)
          SourceEndpointCandidate(
            url: 'https://$domain',
            label: domain,
            kind: EndpointKind.api,
            probePath: '/setting',
          ),
        for (final imgUrl in jmBuiltInImgUrls)
          SourceEndpointCandidate(
            url: imgUrl,
            label: Uri.tryParse(imgUrl)?.host ?? imgUrl,
            kind: EndpointKind.image,
            headers: imageHeaders(),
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
