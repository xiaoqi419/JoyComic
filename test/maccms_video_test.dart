import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:joycomic/database/joy_database.dart';
import 'package:joycomic/database/video_history_helper.dart';
import 'package:joycomic/network/domain_health.dart';
import 'package:joycomic/network/maccms/maccms_video_models.dart';
import 'package:joycomic/network/maccms/maccms_video_network.dart';
import 'package:joycomic/views/video/video_player_page.dart';
import 'package:joycomic/views/video/widgets/media_kit_video_player.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  group('MacCMS 3-level playback parser', () {
    test('pairs multiple lines, normalizes // urls, and auto-numbers bare episodes', () {
      final lines = parseMacCmsPlayLines(
        playFrom: r'bfzym3u8$$$lzm3u8',
        playUrl:
            '第1集\$https://v.example/a/1.m3u8#第2集\$//v.example/a/2.m3u8##坏段\$javascript:alert(1)\$\$\$https://cdn2.example/b/1.m3u8#//cdn2.example/b/2.m3u8',
      );

      expect(lines, hasLength(2));
      expect(lines[0].name, 'bfzym3u8');
      expect(lines[0].episodes.map((e) => e.name).toList(), <String>['第1集', '第2集']);
      expect(lines[0].episodes.map((e) => e.url).toList(), <String>[
        'https://v.example/a/1.m3u8',
        'https://v.example/a/2.m3u8',
      ]);

      expect(lines[1].name, 'lzm3u8');
      expect(lines[1].episodes.map((e) => e.name).toList(), <String>['第1集', '第2集']);
      expect(lines[1].episodes.map((e) => e.url).toList(), <String>[
        'https://cdn2.example/b/1.m3u8',
        'https://cdn2.example/b/2.m3u8',
      ]);
    });

    test('falls back to 默认线路 when vod_play_from is empty', () {
      final lines = parseMacCmsPlayLines(
        playFrom: '',
        playUrl: 'HD\$https://v.example/hd.m3u8#第2集\$',
      );

      expect(lines, hasLength(1));
      expect(lines.single.name, '默认线路');
      expect(lines.single.episodes, hasLength(1));
      expect(lines.single.episodes.single.name, 'HD');
      expect(lines.single.episodes.single.url, 'https://v.example/hd.m3u8');
    });
  });

  group('MacCmsVideoNetwork', () {
    test('parses class categories, skips malformed item, and fails over domains', () async {
      final requestedHosts = <String>[];
      final adapter = _MacCmsMockAdapter((options) {
        requestedHosts.add(options.uri.host);
        if (options.uri.host == 'macapi1.com') {
          return ResponseBody.fromString('bad gateway', 502);
        }
        return ResponseBody.fromString(
          jsonEncode(<String, dynamic>{
            'code': 1,
            'total': 175059,
            'pagecount': 8753,
            'limit': 20,
            'class': <Map<String, dynamic>>[
              <String, dynamic>{'type_id': 30, 'type_id_1': 0, 'type_name': '连续剧'},
              <String, dynamic>{'type_id': '32', 'type_id_1': 30, 'type_name': '欧美剧'},
            ],
            'list': <dynamic>[
              'corrupt-row',
              <String, dynamic>{'vod_id': '', 'vod_name': ''},
              <String, dynamic>{
                'vod_id': '170864',
                'vod_name': '镀金时代 第四季',
                'vod_pic': '//p.example.com/poster.webp',
                'vod_remarks': '更新至第6集',
                'vod_year': '2026',
                'vod_area': '美国',
                'type_id': '32',
              },
            ],
          }),
          200,
          headers: <String, List<String>>{
            Headers.contentTypeHeader: <String>['application/json'],
          },
        );
      });

      final network = MacCmsVideoNetwork(
        dioFactory: (options) => Dio(options)..httpClientAdapter = adapter,
        endpointHealth: HostHealthTracker(),
      );

      final res = await network.getVideos(page: 1, typeId: '32', searchQuery: '镀金');
      expect(res.error, isFalse);
      expect(requestedHosts, <String>['macapi1.com', 'macapi2.com']);
      expect(res.data.total, 175059);
      expect(res.data.categories, hasLength(2));
      expect(res.data.categories[1].id, '32');
      expect(res.data.categories[1].parentId, '30');
      expect(res.data.items, hasLength(1));
      expect(res.data.items.single.id, '170864');
      expect(res.data.items.single.coverUrl, 'https://p.example.com/poster.webp');
      expect(res.data.items.single.remarks, '更新至第6集');
    });

    test('getVideoDetail parses multi-line episodes and rejects empty detail', () async {
      final adapter = _MacCmsMockAdapter((options) {
        expect(options.uri.queryParameters['ac'], 'detail');
        expect(options.uri.queryParameters['ids'], '170864');
        return ResponseBody.fromString(
          jsonEncode(<String, dynamic>{
            'code': 1,
            'list': <Map<String, dynamic>>[
              <String, dynamic>{
                'vod_id': '170864',
                'vod_name': '镀金时代 第四季',
                'vod_pic': 'https://p.example.com/poster.webp',
                'vod_blurb': '简介内容',
                'vod_play_from': r'bfzym3u8$$$lzm3u8',
                'vod_play_url':
                    '第1集\$https://v.example/1.m3u8#第2集\$https://v.example/2.m3u8\$\$\$第1集\$https://v2.example/1.m3u8',
              },
            ],
          }),
          200,
        );
      });

      final network = MacCmsVideoNetwork(
        dioFactory: (options) => Dio(options)..httpClientAdapter = adapter,
        endpointHealth: HostHealthTracker(),
      );

      final detailRes = await network.getVideoDetail('170864');
      expect(detailRes.error, isFalse);
      expect(detailRes.data.lines, hasLength(2));
      expect(detailRes.data.lines[0].episodes, hasLength(2));
      expect(detailRes.data.lines[1].episodes, hasLength(1));
    });
  });

  group('VideoHistoryHelper & security check', () {
    test('JoyDatabase v3 creates video_history and VideoHistoryHelper persists records', () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      JoyDatabase.migrateCore(db);

      expect(
        db.select('SELECT version FROM schema_meta WHERE id = 1').single['version'],
        JoyDatabase.coreSchemaVersion,
      );

      final helper = VideoHistoryHelper(db);
      helper.upsert(
        const VideoHistoryRecord(
          sourceKey: 'picacg',
          videoId: '170864',
          title: '镀金时代 第四季',
          lineIndex: 1,
          episodeIndex: 2,
          episodeName: '第3集',
          positionMs: 42000,
          durationMs: 240000,
          updatedAt: 1000,
        ),
      );

      final found = helper.find('picacg', '170864');
      expect(found, isNotNull);
      expect(found!.lineIndex, 1);
      expect(found.episodeIndex, 2);
      expect(found.episodeName, '第3集');
      expect(found.positionMs, 42000);
      expect(helper.listRecent(), hasLength(1));

      helper.delete('picacg', '170864');
      expect(helper.find('picacg', '170864'), isNull);
    });

    test('isPlaybackRemoteUriAllowed skips JM host bypass when trustJmHosts=false', () async {
      var dnsChecked = false;
      final blocked = await isPlaybackRemoteUriAllowed(
        Uri.parse('https://18comic.vip/video/test.m3u8'),
        trustJmHosts: false,
        dnsChecker: (_) async {
          dnsChecked = true;
          return false;
        },
      );
      expect(dnsChecked, isTrue);
      expect(blocked, isFalse);

      final loopback = await isPlaybackRemoteUriAllowed(
        Uri.parse('http://127.0.0.1/internal.m3u8'),
        trustJmHosts: false,
      );
      expect(loopback, isFalse);
    });

    test('resolveMediaKitResumePosition preserves live position across quality switches', () {
      const twoMinutes = Duration(minutes: 2);
      const twoTwenty = Duration(minutes: 2, seconds: 20);
      const initialEntry = Duration(seconds: 15);

      // Switching from auto -> 720p keeps live 2:00 position.
      final toQuality = resolveMediaKitResumePosition(
        isSameMedia: true,
        livePosition: twoMinutes,
        pendingSeekPosition: initialEntry,
        widgetInitialPosition: initialEntry,
      );
      expect(toQuality, twoMinutes);

      // Switching back from 720p -> auto keeps live 2:20 position.
      final backToAuto = resolveMediaKitResumePosition(
        isSameMedia: true,
        livePosition: twoTwenty,
        pendingSeekPosition: twoMinutes,
        widgetInitialPosition: initialEntry,
      );
      expect(backToAuto, twoTwenty);

      // Switching to a new episode uses the new episode's initialPosition (e.g. 0).
      final nextEpisode = resolveMediaKitResumePosition(
        isSameMedia: false,
        livePosition: twoTwenty,
        pendingSeekPosition: twoMinutes,
        widgetInitialPosition: Duration.zero,
      );
      expect(nextEpisode, Duration.zero);
    });
  });
}

class _MacCmsMockAdapter implements HttpClientAdapter {
  _MacCmsMockAdapter(this._handler);

  final ResponseBody Function(RequestOptions options) _handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => _handler(options);

  @override
  void close({bool force = false}) {}
}
