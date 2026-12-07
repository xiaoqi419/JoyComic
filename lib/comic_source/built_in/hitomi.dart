/// Hitomi.la built-in ComicSource declaration.
library;

import '../../comic_source/comic_source.dart';
import '../../network/base_comic.dart';
import '../../network/hitomi/hitomi_network.dart';
import '../../network/res.dart';
import '../../views/common/source_content_models.dart';

final List<SourceCategory> _hitomiCategories = <SourceCategory>[
  SourceCategory(
    key: 'index-chinese.nozomi',
    title: '中文最新',
    param: 'index-chinese.nozomi',
  ),
  SourceCategory(
    key: 'index-japanese.nozomi',
    title: '日语最新',
    param: 'index-japanese.nozomi',
  ),
  SourceCategory(
    key: 'index-english.nozomi',
    title: '英语最新',
    param: 'index-english.nozomi',
  ),
  SourceCategory(
    key: 'index-all.nozomi',
    title: '全站最新',
    param: 'index-all.nozomi',
  ),
  SourceCategory(
    key: 'popular/week-all.nozomi',
    title: '本周热门',
    param: 'popular/week-all.nozomi',
  ),
  SourceCategory(
    key: 'popular/month-all.nozomi',
    title: '本月热门',
    param: 'popular/month-all.nozomi',
  ),
  SourceCategory(
    key: 'type/doujinshi-all.nozomi',
    title: '同人志',
    param: 'type/doujinshi-all.nozomi',
  ),
  SourceCategory(
    key: 'type/manga-all.nozomi',
    title: '单行本',
    param: 'type/manga-all.nozomi',
  ),
  SourceCategory(
    key: 'type/artistcg-all.nozomi',
    title: 'CG画集',
    param: 'type/artistcg-all.nozomi',
  ),
  SourceCategory(
    key: 'type/gamecg-all.nozomi',
    title: '游戏CG',
    param: 'type/gamecg-all.nozomi',
  ),
];

ComicSource buildHitomiSource({HitomiNetwork? network}) {
  final client = network ?? HitomiNetwork.instance;
  return ComicSource.named(
    name: 'Hitomi.la',
    key: 'hitomi',
    url: 'https://hitomi.la',
    filePath: 'built-in',
    version: '1.0.0',
    loadHomeSections: () async {
      final latestFuture = client.fetchNozomiPage('index-chinese.nozomi', pageSize: 12);
      final popularFuture = client.fetchNozomiPage('popular/week-all.nozomi', pageSize: 12);
      final results = await Future.wait([latestFuture, popularFuture]);
      final latest = results[0];
      final popular = results[1];
      final sections = <SourceContentSection>[
        if (!latest.error && latest.data.isNotEmpty)
          SourceContentSection(
            key: 'hitomi-latest-cn',
            title: '中文最新',
            comics: List<BaseComic>.from(latest.data),
            moreQuery: const SourceContentQuery(
              categoryKey: 'index-chinese.nozomi',
              param: 'index-chinese.nozomi',
            ),
          ),
        if (!popular.error && popular.data.isNotEmpty)
          SourceContentSection(
            key: 'hitomi-popular-week',
            title: '本周热门',
            comics: List<BaseComic>.from(popular.data),
            moreQuery: const SourceContentQuery(
              categoryKey: 'popular/week-all.nozomi',
              param: 'popular/week-all.nozomi',
            ),
          ),
      ];
      if (sections.isEmpty && latest.error) {
        return Res.fromErrorRes(latest);
      }
      return Res(sections);
    },
    loadSourceCategories: () async => Res(_hitomiCategories),
    loadSourceContent: (query) async {
      final raw = (query.param ?? query.categoryKey).trim();
      final path = raw.endsWith('.nozomi') || raw.contains('/')
          ? raw
          : 'type/${raw.toLowerCase().replaceAll(' ', '')}-all.nozomi';
      final res = await client.fetchNozomiPage(path, page: query.page);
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
      final comic = res.data;
      return Res(
        ComicInfoData.snapshot(
          title: comic.title,
          subTitle: comic.artists.isEmpty ? null : comic.artists.first,
          cover: comic.cover,
          description: [
            if (comic.type.isNotEmpty) '类型：${comic.type}',
            if (comic.lang.isNotEmpty) '语言：${comic.lang}',
            if (comic.time.isNotEmpty) '时间：${comic.time}',
          ].join(' · '),
          tags: <String, List<String>>{
            if (comic.parodies.isNotEmpty) '原作': comic.parodies,
            if (comic.characters.isNotEmpty) '角色': comic.characters,
            if (comic.tags.isNotEmpty) '标签': comic.tags,
          },
          chapters: const <String, String>{'1': '全一话'},
          chapterList: <ComicChapter>[
            ComicChapter(
              id: '1',
              title: '全一话',
              order: 1,
              pageCount: comic.files.length,
            ),
          ],
          thumbnails: comic.cover.isEmpty
              ? const <String>[]
              : <String>[comic.cover],
          sourceKey: 'hitomi',
          comicId: comic.id,
          authors: comic.artists,
          categories: comic.type.isEmpty ? const <String>[] : <String>[comic.type],
          labels: comic.tags,
        ),
      );
    },
    loadComicPages: (id, ep) => client.getImageUrls(id),
    getThumbnailLoadingConfig: (imageKey) => <String, dynamic>{
      'url': imageKey,
      'headers': client.imageHeaders(),
    },
    getImageLoadingConfig: (imageKey, comicId, epId) {
      final fallbacks = _hitomiFormatFallbacks(imageKey);
      final parsed = Uri.tryParse(imageKey);
      final cacheKey = parsed != null && parsed.path.isNotEmpty
          ? 'hitomi_img|$comicId|${parsed.path}'
          : 'hitomi_img|$comicId|$imageKey';
      return <String, dynamic>{
        'url': imageKey,
        'cacheKey': cacheKey,
        if (fallbacks.isNotEmpty) 'fallbackUrls': fallbacks,
        'headers': client.imageHeaders(),
      };
    },
  );
}

List<String> _hitomiFormatFallbacks(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || uri.host.isEmpty) return const <String>[];
  final host = uri.host.toLowerCase();
  if (host.startsWith('a1.') && uri.path.endsWith('.avif')) {
    return <String>[
      uri
          .replace(
            host: 'w1.${host.substring(3)}',
            path: '${uri.path.substring(0, uri.path.length - 5)}.webp',
          )
          .toString(),
    ];
  }
  if (host.startsWith('a2.') && uri.path.endsWith('.avif')) {
    return <String>[
      uri
          .replace(
            host: 'w2.${host.substring(3)}',
            path: '${uri.path.substring(0, uri.path.length - 5)}.webp',
          )
          .toString(),
    ];
  }
  if (host.startsWith('w1.') && uri.path.endsWith('.webp')) {
    return <String>[
      uri
          .replace(
            host: 'a1.${host.substring(3)}',
            path: '${uri.path.substring(0, uri.path.length - 5)}.avif',
          )
          .toString(),
    ];
  }
  if (host.startsWith('w2.') && uri.path.endsWith('.webp')) {
    return <String>[
      uri
          .replace(
            host: 'a2.${host.substring(3)}',
            path: '${uri.path.substring(0, uri.path.length - 5)}.avif',
          )
          .toString(),
    ];
  }
  return const <String>[];
}
