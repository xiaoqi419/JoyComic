/// Models for 绅士漫画 (Htmanga / Wnacg).
library;

import '../base_comic.dart';

class HtComicBrief extends BaseComic {
  const HtComicBrief({
    required this.id,
    required this.title,
    required this.time,
    required this.coverUrl,
    required this.pages,
    this.favoriteId,
  });

  @override
  final String id;

  @override
  final String title;

  final String time;
  final String coverUrl;
  final int pages;
  final String? favoriteId;

  @override
  String get cover => coverUrl;

  @override
  String get subTitle => pages > 0 ? '$pages 页' : time;

  @override
  String get description => time;

  @override
  List<String> get tags => const <String>[];

  @override
  bool get enableTagsTranslation => false;
}

class HtHomeSection {
  const HtHomeSection({
    required this.title,
    required this.morePath,
    required this.comics,
  });

  final String title;
  final String morePath;
  final List<HtComicBrief> comics;
}

class HtHomePageData {
  const HtHomePageData({required this.sections});

  final List<HtHomeSection> sections;
}

class HtComicInfo {
  const HtComicInfo({
    required this.id,
    required this.cover,
    required this.title,
    required this.category,
    required this.pages,
    required this.tags,
    required this.description,
    required this.uploader,
    required this.photos,
  });

  final String id;
  final String cover;
  final String title;
  final String category;
  final int pages;
  final List<String> tags;
  final String description;
  final String uploader;
  final List<String> photos;
}
