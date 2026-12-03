/// Built-in native source adapters for complex crypto and image-descrambling sources.
library;

import '../comic_source.dart';
import '../source_adapter.dart';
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
  ComicSource buildSource() => buildJmSource();
}
