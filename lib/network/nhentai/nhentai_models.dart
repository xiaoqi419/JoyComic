/// Models for nHentai.
library;

import '../base_comic.dart';

class NhentaiComicBrief extends BaseComic {
  const NhentaiComicBrief({
    required this.id,
    required this.title,
    required this.cover,
    required this.tags,
    required this.language,
  });

  @override
  final String id;

  @override
  final String title;

  @override
  final String cover;

  @override
  final List<String> tags;

  final String language;

  @override
  String get subTitle => language;

  @override
  String get description =>
      language.isNotEmpty ? 'NH$id · $language' : 'NH$id';
}

class NhentaiComment {
  const NhentaiComment({
    required this.id,
    required this.userName,
    required this.avatar,
    required this.content,
    required this.postDate,
  });

  final String id;
  final String userName;
  final String avatar;
  final String content;
  final int postDate;
}

class NhentaiComicDetail {
  const NhentaiComicDetail({
    required this.id,
    required this.title,
    this.subTitle,
    required this.cover,
    required this.tags,
    required this.thumbnails,
    required this.recommendations,
    required this.isFavorite,
    this.csrfToken = '',
    this.pageCount = 0,
  });

  final String id;
  final String title;
  final String? subTitle;
  final String cover;
  final Map<String, List<String>> tags;
  final List<String> thumbnails;
  final List<NhentaiComicBrief> recommendations;
  final bool isFavorite;
  final String csrfToken;
  final int pageCount;
}

class NhentaiHomeData {
  const NhentaiHomeData({
    required this.popular,
    required this.latest,
    required this.maxPage,
  });

  final List<NhentaiComicBrief> popular;
  final List<NhentaiComicBrief> latest;
  final int maxPage;
}
