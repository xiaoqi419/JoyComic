/// Models for E-Hentai / ExHentai.
library;

import '../base_comic.dart';

class EhGalleryBrief extends BaseComic {
  const EhGalleryBrief({
    required this.gid,
    required this.token,
    required this.galleryUrl,
    required this.title,
    required this.type,
    required this.time,
    required this.uploader,
    required this.cover,
    required this.stars,
    required this.tags,
    this.pages,
  });

  final String gid;
  final String token;
  final String galleryUrl;

  @override
  final String title;

  final String type;
  final String time;
  final String uploader;

  @override
  final String cover;

  final double stars;

  @override
  final List<String> tags;

  final int? pages;

  @override
  String get id => '$gid/$token';

  @override
  String get subTitle => uploader.isNotEmpty ? uploader : type;

  @override
  String get description =>
      pages != null ? '$type · $pages 页 · $time' : '$type · $time';
}

class EhComment {
  const EhComment({
    required this.id,
    required this.author,
    required this.content,
    required this.time,
    required this.score,
  });

  final String id;
  final String author;
  final String content;
  final String time;
  final int score;
}

class EhGalleryDetail {
  const EhGalleryDetail({
    required this.gid,
    required this.token,
    required this.galleryUrl,
    required this.title,
    this.subTitle,
    required this.type,
    required this.time,
    required this.uploader,
    required this.cover,
    required this.stars,
    this.ratingLabel,
    required this.totalPages,
    required this.paginationPages,
    required this.tags,
    required this.comments,
    required this.readerLinks,
    required this.thumbnails,
    required this.isFavorite,
  });

  final String gid;
  final String token;
  final String galleryUrl;
  final String title;
  final String? subTitle;
  final String type;
  final String time;
  final String uploader;
  final String cover;
  final double stars;
  final String? ratingLabel;
  final int totalPages;
  final int paginationPages;
  final Map<String, List<String>> tags;
  final List<EhComment> comments;
  final List<String> readerLinks;
  final List<String> thumbnails;
  final bool isFavorite;
}

class EhGalleriesPage {
  const EhGalleriesPage({required this.galleries, this.nextUrl});

  final List<EhGalleryBrief> galleries;
  final String? nextUrl;
}
