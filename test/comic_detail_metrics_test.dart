import 'package:flutter_test/flutter_test.dart';
import 'package:joycomic/network/jm/jm_parsing.dart';
import 'package:joycomic/network/json_value.dart';

void main() {
  group('tryJsonCount & jsonBestCount', () {
    test('parses human-formatted counts across suffixes and separators', () {
      expect(tryJsonCount('12.3K'), 12300);
      expect(tryJsonCount('1.5M'), 1500000);
      expect(tryJsonCount('12,345'), 12345);
      expect(tryJsonCount('3.2万'), 32000);
      expect(tryJsonCount('1200+'), 1200);
      expect(tryJsonCount(''), isNull);
    });

    test('prefers positive candidate over zeroed legacy field', () {
      expect(
        jsonBestCount(<Object?>[0, '98210', null]),
        98210,
      );
      expect(
        jsonBestCount(<Object?>['0', '45.6K']),
        45600,
      );
      expect(
        jsonBestCount(<Object?>[0, '0']),
        0,
      );
      expect(
        jsonBestCount(<Object?>[null, '']),
        isNull,
      );
    });
  });

  group('parseJmComicInfoResponse metrics', () {
    test('parses formatted views, likes, and comments', () {
      final info = parseJmComicInfoResponse(<String, dynamic>{
        'name': 'Test Comic',
        'author': <String>['Author A'],
        'total_views': '45.6K',
        'likes': '1,234',
        'comment_total': '2.1k',
        'series': const <Object?>[],
      }, id: '438696');

      expect(info, isNotNull);
      expect(info!.views, 45600);
      expect(info.likes, 1234);
      expect(info.comments, 2100);
    });

    test('uses non-zero fallback when primary total_views is empty or zero', () {
      final info = parseJmComicInfoResponse(<String, dynamic>{
        'name': 'Fallback Views Comic',
        'total_views': '0',
        'views': '8800',
        'likes': '0',
        'total_likes': '320',
        'series': const <Object?>[],
      }, id: '12345');

      expect(info, isNotNull);
      expect(info!.views, 8800);
      expect(info.likes, 320);
    });
  });
}
