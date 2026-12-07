/// E-Hentai / ExHentai built-in ComicSource declaration.
library;

import '../../comic_source/comic_source.dart';
import '../../foundation/source_credential_store.dart';
import '../../network/base_comic.dart';
import '../../network/eh/eh_network.dart';
import '../../network/eh/eh_parsing.dart';
import '../../network/res.dart';
import '../../views/common/source_content_models.dart';

final List<SourceCategory> _ehCategories = <SourceCategory>[
  SourceCategory(key: '/popular', title: '热门画廊', param: '/popular'),
  SourceCategory(key: '/', title: '最新画廊', param: '/'),
  SourceCategory(
    key: '/toplist.php?tl=15',
    title: '昨日排行',
    param: '/toplist.php?tl=15',
  ),
  SourceCategory(
    key: '/toplist.php?tl=13',
    title: '本月排行',
    param: '/toplist.php?tl=13',
  ),
  SourceCategory(
    key: '/toplist.php?tl=12',
    title: '今年排行',
    param: '/toplist.php?tl=12',
  ),
  SourceCategory(
    key: '/toplist.php?tl=11',
    title: '总排行',
    param: '/toplist.php?tl=11',
  ),
  SourceCategory(key: '/doujinshi', title: '同人志', param: '/doujinshi'),
  SourceCategory(key: '/manga', title: '漫画', param: '/manga'),
  SourceCategory(key: '/artistcg', title: '画师 CG', param: '/artistcg'),
  SourceCategory(key: '/gamecg', title: '游戏 CG', param: '/gamecg'),
  SourceCategory(key: '/western', title: '西方', param: '/western'),
  SourceCategory(key: '/non-h', title: 'Non-H', param: '/non-h'),
  SourceCategory(key: '/imageset', title: '图集', param: '/imageset'),
  SourceCategory(key: '/cosplay', title: 'Cosplay', param: '/cosplay'),
];

ComicSource buildEhSource({
  EhNetwork? network,
  SourceCredentialStore? credentialStore,
}) {
  final client = network ?? EhNetwork.instance;
  late ComicSource source;
  source = ComicSource.named(
    name: 'E-Hentai',
    key: 'eh',
    url: ehDefaultBaseUrl,
    filePath: 'built-in',
    version: '1.0.0',
    credentialStore: credentialStore,
    supportsChapterThumbnailFallback: false,
    idMatcher: RegExp(
      r'^(?:\d+/[0-9a-fA-F]+|https?://e[x-]?hentai\.org/g/\d+/[0-9a-fA-F]+/?)$',
    ),
    initData: (s) async {
      final saved = await s.credentialStore.readCredentials(s.key);
      if (saved != null && saved.user.trim().isNotEmpty) {
        final first = saved.user.trim();
        final second = saved.password.trim();
        if (first.contains('=')) {
          client.setCookieHeader(first);
        } else if (second.isNotEmpty) {
          client.setCookies(memberId: first, passHash: second);
        }
      }
    },
    account: AccountConfig.named(
      registerWebsite: 'https://forums.e-hentai.org/index.php?act=Reg',
      loginWebsite: 'https://forums.e-hentai.org/index.php?act=Login',
      allowReLogin: false,
      login: (memberIdOrCookie, passHash) async {
        final first = memberIdOrCookie.trim();
        final second = passHash.trim();
        if (first.isEmpty) {
          return const Res.error('请输入 ipb_member_id 或完整 Cookie');
        }
        if (first.contains('=')) {
          client.setCookieHeader(first);
        } else {
          if (second.isEmpty) {
            return const Res.error('请输入 ipb_pass_hash');
          }
          client.setCookies(memberId: first, passHash: second);
        }
        await source.credentialStore.saveCredentials(source.key, first, second);
        source.data['authenticated'] = true;
        source.data['user'] = <String, dynamic>{
          'name': client.memberId ?? first,
        };
        await source.saveData();
        return const Res(true);
      },
      logout: () async {
        client.logout();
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
      final data = res.data;
      final sections = <SourceContentSection>[
        if (data.popular.isNotEmpty)
          SourceContentSection(
            key: 'eh-popular',
            title: '热门画廊',
            comics: List<BaseComic>.from(data.popular),
            moreQuery: const SourceContentQuery(
              categoryKey: '/popular',
              param: '/popular',
            ),
          ),
        if (data.latest.isNotEmpty)
          SourceContentSection(
            key: 'eh-latest',
            title: '最新画廊',
            comics: List<BaseComic>.from(data.latest),
            moreQuery: const SourceContentQuery(
              categoryKey: '/',
              param: '/',
            ),
          ),
      ];
      return Res(sections);
    },
    loadSourceCategories: () async => Res(_ehCategories),
    loadSourceContent: (query) async {
      final raw = (query.param ?? query.categoryKey).trim();
      final path = raw.startsWith('/')
          ? raw
          : '/${raw.toLowerCase().replaceAll(' ', '')}';
      final res = await client.getCategoryGalleries(path, query.page);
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
        final parsedDirect = extractEhGidToken(keyword);
        if (parsedDirect != null && page == 1) {
          final res = await client.search(
            '${parsedDirect.gid}/${parsedDirect.token}',
            1,
          );
          if (res.error) return Res.fromErrorRes(res);
          return Res(List<BaseComic>.from(res.data), subData: res.subData);
        }
        final res = await client.search(keyword, page);
        if (res.error) return Res.fromErrorRes(res);
        return Res(List<BaseComic>.from(res.data), subData: res.subData);
      },
    ),
    loadComicInfo: (id) async {
      final res = await client.getGalleryInfo(id);
      if (res.error) return Res.fromErrorRes(res);
      final info = res.data;
      final chapterCount = info.paginationPages > 0 ? info.paginationPages : 1;
      final chapters = <String, String>{
        for (var i = 1; i <= chapterCount; i++)
          '$i': chapterCount == 1 ? '全一话' : '第 $i 组',
      };
      final chapterList = <ComicChapter>[
        for (var i = 1; i <= chapterCount; i++)
          ComicChapter(
            id: '$i',
            title: chapterCount == 1 ? '全一话' : '第 $i 组',
            order: i,
          ),
      ];
      final artists = info.tags['artist'] ?? const <String>[];
      final labels = <String>[
        for (final entry in info.tags.entries) ...entry.value,
      ];
      return Res(
        ComicInfoData.snapshot(
          title: info.title,
          subTitle: info.subTitle ?? info.uploader,
          cover: info.cover,
          description: info.ratingLabel != null && info.ratingLabel!.isNotEmpty
              ? '${info.type} · ${info.ratingLabel} · ${info.totalPages} 页'
              : '${info.type} · ${info.totalPages} 页',
          tags: info.tags,
          chapters: chapters,
          chapterList: chapterList,
          thumbnails: info.thumbnails,
          sourceKey: 'eh',
          comicId: '${info.gid}/${info.token}',
          isFavorite: info.isFavorite,
          authors: artists.isNotEmpty
              ? artists
              : (info.uploader.isEmpty ? const <String>[] : <String>[info.uploader]),
          categories: <String>[info.type],
          labels: labels,
          commentCount: info.comments.length,
          sourceRating: info.stars,
        ),
      );
    },
    loadComicPages: (id, ep) async {
      final groupIndex = (int.tryParse(ep ?? '1') ?? 1) - 1;
      return client.getChapterImages(
        id,
        pageIndex: groupIndex < 0 ? 0 : groupIndex,
      );
    },
    commentsLoader: (id, subId, page, replyToId) async {
      final res = await client.getComments(id);
      if (res.error) return Res.fromErrorRes(res);
      final mapped = <Comment>[
        for (final c in res.data)
          Comment.snapshot(
            c.author,
            null,
            c.content,
            c.time,
            0,
            c.id,
            c.score,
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
      'headers': client.imageHeaders(),
    },
    getImageLoadingConfig: (imageKey, comicId, epId) => <String, dynamic>{
      'url': imageKey,
      'headers': client.imageHeaders(),
    },
  );
  return source;
}
