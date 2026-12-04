/// Models for Hitomi.la.
library;

import '../base_comic.dart';

class HitomiFile {
  const HitomiFile({
    required this.name,
    required this.hash,
    required this.hasWebp,
    required this.hasAvif,
    required this.width,
    required this.height,
  });

  final String name;
  final String hash;
  final bool hasWebp;
  final bool hasAvif;
  final int width;
  final int height;
}

class HitomiComicBrief extends BaseComic {
  const HitomiComicBrief({
    required this.id,
    required this.title,
    required this.artist,
    required this.coverUrl,
    required this.type,
    required this.lang,
    required this.tags,
    required this.link,
    required this.time,
  });

  @override
  final String id;

  @override
  final String title;

  final String artist;
  final String coverUrl;
  final String type;
  final String lang;

  @override
  final List<String> tags;

  final String link;
  final String time;

  @override
  String get cover => coverUrl;

  @override
  String get subTitle => artist;

  @override
  String get description => [if (type.isNotEmpty) type, if (lang.isNotEmpty) lang].join(' · ');

  @override
  bool get enableTagsTranslation => true;
}

class HitomiComic {
  const HitomiComic({
    required this.id,
    required this.title,
    required this.artists,
    required this.type,
    required this.lang,
    required this.tags,
    required this.parodies,
    required this.characters,
    required this.cover,
    required this.files,
    required this.time,
  });

  final String id;
  final String title;
  final List<String> artists;
  final String type;
  final String lang;
  final List<String> tags;
  final List<String> parodies;
  final List<String> characters;
  final String cover;
  final List<HitomiFile> files;
  final String time;
}
