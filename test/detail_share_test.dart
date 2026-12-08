import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:joycomic/foundation/share_helper.dart';
import 'package:joycomic/views/detail/detail_page.dart';

void main() {
  test('share waits until the detail action sheet has closed', () async {
    final sheet = Completer<DetailMoreAction?>();
    final dismissal = Completer<void>();
    var shareCalls = 0;

    final future = handleDetailMoreAction(
      sheet.future,
      waitForDismissal: () => dismissal.future,
      onShare: () async => shareCalls++,
    );
    await Future<void>.delayed(Duration.zero);
    expect(shareCalls, 0);

    sheet.complete(DetailMoreAction.share);
    await Future<void>.delayed(Duration.zero);
    expect(shareCalls, 0);

    dismissal.complete();
    await future;
    expect(shareCalls, 1);
  });

  testWidgets('detail share origin is non-empty and inside the page', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SizedBox.expand())),
    );

    final context = tester.element(find.byType(SizedBox).last);
    final origin = detailShareOrigin(context);
    expect(origin, isNotNull);
    if (origin == null) return;
    expect(origin.isEmpty, isFalse);
    expect(origin.left, greaterThanOrEqualTo(0));
    expect(origin.top, greaterThanOrEqualTo(0));
    // Full-screen SizedBox.expand collapses to a compact 1x1 anchor for iPadOS popovers.
    expect(origin.width, lessThanOrEqualTo(10));
    expect(origin.height, lessThanOrEqualTo(10));
  });

  test('buildComicShareText formats readable source names and canonical links', () {
    final jmText = buildComicShareText(
      sourceKey: 'jm',
      sourceName: '禁漫天堂',
      comicId: '1494761',
      title: '测试作品',
      author: '作者A',
    );
    expect(jmText, contains('来源：禁漫天堂'));
    expect(jmText, contains('ID：JM1494761'));

    final ehText = buildComicShareText(
      sourceKey: 'eh',
      sourceName: 'E-Hentai',
      comicId: '301122/abcdef1234',
      title: 'EH Work',
      author: '',
    );
    expect(ehText, contains('作者：未知作者'));
    expect(ehText, contains('链接：https://e-hentai.org/g/301122/abcdef1234/'));

    expect(
      buildComicShareUrl('nhentai', '512345'),
      'https://nhentai.net/g/512345/',
    );
    expect(
      buildComicShareUrl('hitomi', '3104821'),
      'https://hitomi.la/galleries/3104821.html',
    );
    expect(
      buildComicShareUrl('htmanga', '298410'),
      'https://www.wnacg.com/photos-index-aid-298410.html',
    );
  });
}
