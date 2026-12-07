/// nHentai built-in ComicSource declaration.
library;

import '../../comic_source/comic_source.dart';
import '../../foundation/source_credential_store.dart';
import '../../network/base_comic.dart';
import '../../network/nhentai/nhentai_network.dart';
import '../../network/res.dart';
import '../../views/common/source_content_models.dart';

final List<SourceCategory> _nhentaiCategories = <SourceCategory>[
  SourceCategory(key: '/', title: '最新上传', param: '/'),
  SourceCategory(
    key: '/language/chinese',
    title: '中文',
    param: '/language/chinese',
  ),
  SourceCategory(
    key: '/language/japanese',
    title: '日本語',
    param: '/language/japanese',
  ),
  SourceCategory(
    key: '/language/english',
    title: 'English',
    param: '/language/english',
  ),
  SourceCategory(
    key: '/search/?q=&sort=popular-today',
    title: '今日热门',
    param: '/search/?q=&sort=popular-today',
  ),
  SourceCategory(
    key: '/search/?q=&sort=popular-week',
    title: '本周热门',
    param: '/search/?q=&sort=popular-week',
  ),
  SourceCategory(
    key: '/search/?q=&sort=popular-month',
    title: '本月热门',
    param: '/search/?q=&sort=popular-month',
  ),
  SourceCategory(
    key: '/search/?q=&sort=popular',
    title: '全站热门',
    param: '/search/?q=&sort=popular',
  ),
];

String _normalizeNhentaiCategoryParam(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty || trimmed.startsWith('/')) return trimmed;
  final slug = trimmed.toLowerCase().replaceAll(' ', '-');
  if (slug == 'chinese' ||
      slug == 'japanese' ||
      slug == 'english' ||
      slug == 'translated') {
    return '/language/$slug';
  }
  return '/category/$slug';
}

String _formatUnixSeconds(int timestamp) {
  if (timestamp <= 0) return '';
  final dt = DateTime.fromMillisecondsSinceEpoch(timestamp * 1000).toLocal();
  final y = dt.year.toString().padLeft(4, '0');
  final m = dt.month.toString().padLeft(2, '0');
  final d = dt.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

ComicSource buildNhentaiSource({
  NhentaiNetwork? network,
  SourceCredentialStore? credentialStore,
}) {
  final client = network ?? NhentaiNetwork.instance;
  late ComicSource source;
  source = ComicSource.named(
    name: 'nHentai',
    key: 'nhentai',
    url: nhentaiDefaultBaseUrl,
    filePath: 'built-in',
    version: '1.0.0',
    credentialStore: credentialStore,
    idMatcher: RegExp(r'^(?:\d+|nh\d+|nhentai\d+)$', caseSensitive: false),
    initData: (s) async {
      final saved = await s.credentialStore.readCredentials(s.key);
      if (saved != null && saved.user.trim().isNotEmpty) {
        client.setCookieHeader(saved.user);
        if (saved.password.trim().isNotEmpty) {
          client.setUserAgent(saved.password);
        }
      }
    },
    account: AccountConfig.named(
      registerWebsite: '$nhentaiDefaultBaseUrl/register/',
      loginWebsite: '$nhentaiDefaultBaseUrl/login/',
      allowReLogin: false,
      login: (cookieOrSession, userAgent) async {
        final raw = cookieOrSession.trim();
        if (raw.isEmpty) {
          return const Res.error('请输入 nHentai Cookie 或 sessionid');
        }
        final header = raw.contains('=') ? raw : 'sessionid=$raw';
        client.setCookieHeader(header);
        if (userAgent.trim().isNotEmpty) {
          client.setUserAgent(userAgent.trim());
        }
        await source.credentialStore.saveCredentials(
          source.key,
          header,
          client.userAgent,
        );
        source.data['authenticated'] = true;
        source.data['userAgent'] = client.userAgent;
        source.data['user'] = <String, dynamic>{'name': 'nHentai 会话已同步'};
        await source.saveData();
        return const Res(true);
      },
      logout: () async {
        client.clearCookies();
        source.data.remove('authenticated');
        source.data.remove('user');
        source.data.remove('userAgent');
        source.data.remove('account');
        await source.credentialStore.clearSource(source.key);
        await source.saveData();
      },
    ),
    loadHomeSections: () async {
      final res = await client.getHomePage();
      if (res.error) return Res.fromErrorRes(res);
      final data = res.data;
      final sections = <SourceContentSection>[
        if (data.popular.isNotEmpty)
          SourceContentSection(
            key: 'nh-popular',
            title: '热门本子',
            comics: List<BaseComic>.from(data.popular),
            moreQuery: const SourceContentQuery(
              categoryKey: '/search/?q=&sort=popular-today',
              param: '/search/?q=&sort=popular-today',
            ),
          ),
        if (data.latest.isNotEmpty)
          SourceContentSection(
            key: 'nh-latest',
            title: '最新上传',
            comics: List<BaseComic>.from(data.latest),
            moreQuery: const SourceContentQuery(
              categoryKey: '/',
              param: '/',
            ),
          ),
      ];
      return Res(sections);
    },
    loadSourceCategories: () async => Res(_nhentaiCategories),
    loadSourceContent: (query) async {
      final raw = (query.param ?? query.categoryKey).trim();
      final param = _normalizeNhentaiCategoryParam(raw);
      if (param.startsWith('/search/')) {
        final uri = Uri.parse(param);
        final sortParam = uri.queryParameters['sort'];
        final sortSuffix = sortParam == null || sortParam.isEmpty
            ? ''
            : '&sort=$sortParam';
        final q = uri.queryParameters['q'] ?? '';
        final res = await client.search(q, query.page, sort: sortSuffix);
        if (res.error) return Res.fromErrorRes(res);
        return Res(
          SourceContentPage(
            query: query,
            comics: List<BaseComic>.from(res.data),
            maxPage: res.subData is int ? res.subData as int : null,
          ),
        );
      }
      final res = await client.getCategoryComics(param, query.page);
      if (res.error) return Res.fromErrorRes(res);
      return Res(
        SourceContentPage(
          query: query,
          comics: List<BaseComic>.from(res.data),
          maxPage: res.subData is int ? res.subData as int : null,
        ),
      );
    },
    searchPageData: SearchPageData.named(
      loadPage: (keyword, page, options) async {
        final res = await client.search(keyword, page);
        if (res.error) return Res.fromErrorRes(res);
        return Res(List<BaseComic>.from(res.data), subData: res.subData);
      },
    ),
    loadComicInfo: (id) async {
      final res = await client.getComicInfo(id);
      if (res.error) return Res.fromErrorRes(res);
      final info = res.data;
      final artists = info.tags['Artists'] ?? const <String>[];
      final categories = <String>[
        ...?info.tags['Categories'],
        ...?info.tags['Languages'],
      ];
      final labels = <String>[
        for (final entry in info.tags.entries) ...entry.value,
      ];
      return Res(
        ComicInfoData.snapshot(
          title: info.title,
          subTitle: info.subTitle,
          cover: info.cover,
          description: info.pageCount > 0 ? 'NH${info.id} · ${info.pageCount} 页' : 'NH${info.id}',
          tags: info.tags,
          chapters: const <String, String>{'1': '全一话'},
          chapterList: <ComicChapter>[
            ComicChapter(
              id: '1',
              title: '全一话',
              order: 1,
              pageCount: info.pageCount > 0 ? info.pageCount : null,
            ),
          ],
          thumbnails: info.thumbnails,
          suggestions: List<BaseComic>.from(info.recommendations),
          sourceKey: 'nhentai',
          comicId: info.id,
          isFavorite: info.isFavorite,
          authors: artists,
          categories: categories,
          labels: labels,
        ),
      );
    },
    loadComicPages: (id, ep) => client.getImages(id),
    commentsLoader: (id, subId, page, replyToId) async {
      final res = await client.getComments(id);
      if (res.error) return Res.fromErrorRes(res);
      final mapped = <Comment>[
        for (final c in res.data)
          Comment.snapshot(
            c.userName,
            c.avatar.isEmpty ? null : c.avatar,
            c.content,
            _formatUnixSeconds(c.postDate),
            0,
            c.id,
          ),
      ];
      return Res(
        CommentPageData(
          comments: mapped,
          page: 1,
          totalPages: 1,
          totalComments: mapped.length,
        ),
      );
    },
    getThumbnailLoadingConfig: (imageKey) => <String, dynamic>{
      'url': imageKey,
      'cacheKey': client.mediaCacheKey(imageKey),
      'fallbackUrls': client.mediaFallbackUrls(imageKey),
      'headers': client.imageHeaders(),
    },
    getImageLoadingConfig: (imageKey, comicId, epId) => <String, dynamic>{
      'url': imageKey,
      'cacheKey': client.mediaCacheKey(imageKey),
      'fallbackUrls': client.mediaFallbackUrls(imageKey),
      'headers': client.imageHeaders(),
    },
  );
  return source;
}
