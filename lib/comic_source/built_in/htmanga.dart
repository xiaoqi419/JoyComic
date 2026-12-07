/// 绅士漫画 (Htmanga) built-in ComicSource declaration.
library;

import '../../comic_source/comic_source.dart';
import '../../foundation/source_credential_store.dart';
import '../../network/base_comic.dart';
import '../../network/htmanga/htmanga_network.dart';
import '../../network/res.dart';
import '../../views/common/source_content_models.dart';

final List<SourceCategory> _htmangaCategories = <SourceCategory>[
  SourceCategory(key: '/albums.html', title: '最新漫画', param: '/albums.html'),
  SourceCategory(
    key: '/albums-favorite_ranking-type-day.html',
    title: '今日排行',
    param: '/albums-favorite_ranking-type-day.html',
  ),
  SourceCategory(
    key: '/albums-favorite_ranking-type-week.html',
    title: '本周排行',
    param: '/albums-favorite_ranking-type-week.html',
  ),
  SourceCategory(
    key: '/albums-favorite_ranking-type-month.html',
    title: '本月排行',
    param: '/albums-favorite_ranking-type-month.html',
  ),
  SourceCategory(
    key: '/albums-index-cate-5.html',
    title: '同人志',
    param: '/albums-index-cate-5.html',
  ),
  SourceCategory(
    key: '/albums-index-cate-1.html',
    title: '同人志 · 汉化',
    param: '/albums-index-cate-1.html',
  ),
  SourceCategory(
    key: '/albums-index-cate-6.html',
    title: '单行本',
    param: '/albums-index-cate-6.html',
  ),
  SourceCategory(
    key: '/albums-index-cate-9.html',
    title: '单行本 · 汉化',
    param: '/albums-index-cate-9.html',
  ),
  SourceCategory(
    key: '/albums-index-cate-7.html',
    title: '杂志&短篇',
    param: '/albums-index-cate-7.html',
  ),
  SourceCategory(
    key: '/albums-index-cate-19.html',
    title: '韩漫',
    param: '/albums-index-cate-19.html',
  ),
];

ComicSource buildHtmangaSource({
  HtmangaNetwork? network,
  SourceCredentialStore? credentialStore,
}) {
  final client = network ?? HtmangaNetwork.instance;
  late ComicSource source;
  source = ComicSource.named(
    name: '绅士漫画',
    key: 'htmanga',
    url: htmangaDefaultBaseUrl,
    filePath: 'built-in',
    version: '1.0.0',
    credentialStore: credentialStore,
    account: AccountConfig.named(
      registerWebsite: htmangaDefaultBaseUrl,
      loginWebsite: '$htmangaDefaultBaseUrl/users-login.html',
      login: (account, pwd) async {
        final res = await client.login(account, pwd);
        if (!res.error) {
          await source.credentialStore.saveCredentials(
            source.key,
            account,
            pwd,
          );
          source.data['authenticated'] = true;
          source.data['user'] = <String, dynamic>{'name': account};
          await source.saveData();
        }
        return res;
      },
      logout: () async {
        await client.logout();
        source.data.remove('authenticated');
        source.data.remove('user');
        source.data.remove('account');
        await source.credentialStore.clearSource(source.key);
        await source.saveData();
      },
    ),
    loadHomeSections: () async {
      final res = await client.getHomePage();
      if (res.error) return Res.fromErrorRes(res);
      final sections = <SourceContentSection>[
        for (var i = 0; i < res.data.sections.length; i++)
          SourceContentSection(
            key: 'ht-home-$i',
            title: res.data.sections[i].title,
            comics: List<BaseComic>.from(res.data.sections[i].comics),
            moreQuery: res.data.sections[i].morePath.isEmpty
                ? null
                : SourceContentQuery(
                    categoryKey: res.data.sections[i].morePath,
                    param: res.data.sections[i].morePath,
                  ),
          ),
      ];
      return Res(sections);
    },
    loadSourceCategories: () async => Res(_htmangaCategories),
    loadSourceContent: (query) async {
      final raw = (query.param ?? query.categoryKey).trim();
      if (!raw.startsWith('/') && !raw.startsWith('http') && !raw.contains('.html')) {
        final matched = _matchHtmangaCategoryPath(raw);
        final res = matched != null
            ? await client.getComicList(matched, query.page)
            : await client.search(raw, query.page);
        if (res.error) return Res.fromErrorRes(res);
        return Res(
          SourceContentPage(
            query: query,
            comics: List<BaseComic>.from(res.data),
            maxPage: res.subData is int ? res.subData as int : null,
          ),
        );
      }
      final res = await client.getComicList(raw, query.page);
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
      return Res(
        ComicInfoData.snapshot(
          title: info.title,
          subTitle: info.uploader.isEmpty ? null : info.uploader,
          cover: info.cover,
          description: info.description,
          tags: <String, List<String>>{
            if (info.category.isNotEmpty) '分类': <String>[info.category],
            if (info.tags.isNotEmpty) '标签': info.tags,
          },
          chapters: const <String, String>{'1': '第 1 话'},
          chapterList: <ComicChapter>[
            ComicChapter(
              id: '1',
              title: '全一话',
              order: 1,
              pageCount: info.pages > 0 ? info.pages : null,
            ),
          ],
          thumbnails: info.photos,
          sourceKey: 'htmanga',
          comicId: info.id,
          authors: info.uploader.isEmpty ? const <String>[] : <String>[info.uploader],
          categories: info.category.isEmpty ? const <String>[] : <String>[info.category],
          labels: info.tags,
        ),
      );
    },
    loadComicPages: (id, ep) => client.getImages(id),
    getThumbnailLoadingConfig: (imageKey) => <String, dynamic>{
      'url': imageKey,
      'cacheKey': _htImageCacheKey(imageKey),
      'headers': client.imageHeaders(),
    },
    getImageLoadingConfig: (imageKey, comicId, epId) => <String, dynamic>{
      'url': imageKey,
      'cacheKey': _htImageCacheKey(imageKey, comicId: comicId),
      'headers': client.imageHeaders(),
    },
  );
  return source;
}

String? _matchHtmangaCategoryPath(String label) {
  final text = label.trim();
  if (text.isEmpty) return null;
  final isCn = text.contains('汉化') || text.contains('漢化');
  if (text.contains('同人')) {
    return isCn ? '/albums-index-cate-1.html' : '/albums-index-cate-5.html';
  }
  if (text.contains('单行') || text.contains('單行')) {
    return isCn ? '/albums-index-cate-9.html' : '/albums-index-cate-6.html';
  }
  if (text.contains('杂志') || text.contains('雜誌') || text.contains('短篇')) {
    return '/albums-index-cate-7.html';
  }
  if (text.contains('韩漫') || text.contains('韓漫')) {
    return '/albums-index-cate-19.html';
  }
  return null;
}

String _htImageCacheKey(String imageKey, {String? comicId}) {
  final parsed = Uri.tryParse(imageKey.trim());
  final path = (parsed != null && parsed.path.isNotEmpty)
      ? parsed.path
      : imageKey.trim();
  return comicId == null ? 'ht_img|$path' : 'ht_img|$comicId|$path';
}
