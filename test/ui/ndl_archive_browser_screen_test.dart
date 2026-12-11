import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:singbook/application/ndl_archive_browser.dart';
import 'package:singbook/providers/extra/ndl_snapshot_verifier.dart';
import 'package:singbook/ui/ndl_archive_browser_screen.dart';

const _header =
    '永続的識別子\tタイトル\t著者\t出版者\t出版日（W3CDTF）\t商品番号\t歴史的音源ジャンル\t公開範囲\t権利区分';
const _title = '架空曲';
const _firstPid = 'info:ndljp/pid/1001';
const _secondPid = 'info:ndljp/pid/1002';
const _notice =
    'Bibliographic metadata only. The public-domain statement applies to '
    'this metadata. Historical access and copyright statements grant no '
    'current access or reuse permission.';
final _bytes = Uint8List.fromList(
  utf8.encode(
    [
      _header,
      for (final pid in [_firstPid, _secondPid])
        '$pid\t$_title\t架空乙[作曲]||架空乙[歌]\t架空レーベル\t1927\tABC-42\t'
            '架空分類\tインターネット公開\t許諾',
    ].join('\n'),
  ),
);

NdlArchiveBrowser _browser(Future<Uint8List> Function() load) =>
    NdlArchiveBrowser(
      manifest: NdlSnapshotManifest(
        snapshotId: NdlSnapshotVerifier.supportedSnapshotId,
        schemaId: NdlSnapshotVerifier.supportedSchemaId,
        tsvSha256: sha256.convert(_bytes).toString(),
        expectedRowCount: 2,
        maxTsvBytes: _bytes.length,
      ),
      loadLocalBytes: load,
    );

String _snapshotLabel(String value) => 'Snapshot $value';
String _itemLabel(String pid) => 'Open NDL item $pid';

Widget _screen(
  NdlArchiveBrowser browser,
  ValueChanged<Uri> onOpenLink, {
  double textScale = 1,
}) => MaterialApp(
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(textScale)),
    child: child!,
  ),
  home: NdlArchiveBrowserScreen(
    browser: browser,
    labels: NdlArchiveBrowserLabels(
      title: 'NDL Historical Recordings',
      metadataNotice: _notice,
      titleQuery: 'Archive title',
      search: 'Search',
      loading: 'Loading archive snapshot',
      loadError: 'The archive snapshot could not be loaded.',
      retry: 'Retry',
      queryTooLong: 'Enter a shorter title.',
      noMatches: 'No matching archive items.',
      resultCount: (count) => 'Showing $count archive items',
      snapshot: _snapshotLabel,
      documentation: 'Dataset documentation',
      contributors: 'Contributors as recorded',
      publisher: 'Publisher',
      publicationDate: 'Publication date',
      productNumber: 'Product number',
      genre: 'Genre',
      historicalAccess: 'Historical access statement',
      historicalCopyright: 'Historical copyright statement',
      openArchiveItem: _itemLabel,
    ),
    onOpenLink: onOpenLink,
  ),
);

Future<void> _submit(WidgetTester tester, String query) async {
  await tester.enterText(find.byType(TextField), query);
  await tester.testTextInput.receiveAction(TextInputAction.search);
  await tester.pump();
}

void main() {
  testWidgets('loads on keyboard search and keeps shared-title PIDs separate', (
    tester,
  ) async {
    final pending = Completer<Uint8List>();
    final opened = <Uri>[];
    var loads = 0;
    final browser = _browser(() {
      loads++;
      return pending.future;
    });
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(_screen(browser, opened.add, textScale: 1.5));

    expect(find.text(_notice), findsOneWidget);
    expect(find.text('Snapshot 2026-02-02'), findsOneWidget);
    expect(loads, 0);
    expect(opened, isEmpty);
    await tester.ensureVisible(find.text('Dataset documentation'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dataset documentation'));
    expect(opened, [browser.documentationPage]);
    await tester.ensureVisible(find.byType(TextField));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), _title);
    expect(loads, 0);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(loads, 1);
    final semantics = tester.ensureSemantics();
    try {
      await tester.pump();
      expect(find.bySemanticsLabel('Loading archive snapshot'), findsOneWidget);
    } finally {
      semantics.dispose();
    }

    pending.complete(_bytes);
    await tester.pumpAndSettle();
    final resultCount = find.text('Showing 2 archive items');
    await tester.ensureVisible(resultCount);
    await tester.pumpAndSettle();
    final resultSemantics = tester.ensureSemantics();
    try {
      await tester.pump();
      expect(
        tester.getSemantics(resultCount),
        matchesSemantics(label: 'Showing 2 archive items', isLiveRegion: true),
      );
    } finally {
      resultSemantics.dispose();
    }
    final list = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(
      find.text('Contributors as recorded'),
      180,
      scrollable: list,
    );
    await tester.pumpAndSettle();
    expect(find.text('架空乙[作曲]\n架空乙[歌]'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text(_itemLabel(_firstPid)),
      180,
      scrollable: list,
    );
    await tester.pumpAndSettle();
    expect(find.text('ABC-42'), findsWidgets);
    expect(find.text('Historical access statement'), findsWidgets);
    expect(find.text('インターネット公開'), findsWidgets);
    expect(find.text('Historical copyright statement'), findsWidgets);
    expect(find.text('許諾'), findsWidgets);
    expect(opened, [browser.documentationPage]);
    await tester.tap(find.text(_itemLabel(_firstPid)));
    await tester.scrollUntilVisible(
      find.text(_itemLabel(_secondPid)),
      180,
      scrollable: list,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(_itemLabel(_secondPid)));
    expect(opened, [
      browser.documentationPage,
      Uri.parse('https://dl.ndl.go.jp/pid/1001'),
      Uri.parse('https://dl.ndl.go.jp/pid/1002'),
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('rejects invalid input and retries a failed snapshot', (
    tester,
  ) async {
    var loads = 0;
    final opened = <Uri>[];
    final browser = _browser(() async {
      loads++;
      if (loads == 1) throw StateError('unlocalized internal failure');
      return _bytes;
    });
    await tester.pumpWidget(_screen(browser, opened.add));

    await _submit(tester, ' ');
    await _submit(tester, 'x' * 257);
    expect(loads, 0);
    expect(find.text('Enter a shorter title.'), findsOneWidget);
    await _submit(tester, _title);
    expect(
      find.text('The archive snapshot could not be loaded.'),
      findsOneWidget,
    );
    expect(find.textContaining('internal failure'), findsNothing);
    expect(find.byType(Card), findsNothing);

    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(loads, 2);
    expect(find.byKey(const ValueKey(_firstPid)), findsOneWidget);
    expect(opened, isEmpty);
  });

  testWidgets('an edited query supersedes an in-flight search', (tester) async {
    final pending = Completer<Uint8List>();
    final browser = _browser(() => pending.future);
    await tester.pumpWidget(_screen(browser, (_) {}));
    await _submit(tester, _title);
    await _submit(tester, 'different title');
    pending.complete(_bytes);
    await tester.pumpAndSettle();
    expect(find.text('No matching archive items.'), findsOneWidget);
    expect(find.byType(Card), findsNothing);
  });

  testWidgets('a replaced browser cannot publish its stale failure', (
    tester,
  ) async {
    final pending = Completer<Uint8List>();
    final firstBrowser = _browser(() => pending.future);
    final secondBrowser = _browser(() async => _bytes);
    await tester.pumpWidget(_screen(firstBrowser, (_) {}));
    await _submit(tester, _title);
    await tester.pumpWidget(_screen(secondBrowser, (_) {}));
    await _submit(tester, _title);
    pending.completeError(StateError('Stale failure'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey(_firstPid)), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
  });
}
