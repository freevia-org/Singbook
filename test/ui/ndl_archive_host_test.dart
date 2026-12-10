import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:singbook/providers/extra/ndl_historical_dataset.dart';
import 'package:singbook/providers/extra/ndl_projected_snapshot.dart';
import 'package:singbook/providers/extra/ndl_snapshot_verifier.dart';
import 'package:singbook/ui/ndl_archive_browser_screen.dart';
import 'package:singbook/ui/ndl_archive_host.dart';

final _tsvSha = sha256.convert([1]).toString();
final _zipSha = sha256.convert([2]).toString();
final _snapshot = Uint8List.fromList(
  utf8.encode(
    jsonEncode({
      'schemaVersion': 1,
      'source': {
        'name': 'National Diet Library Historical Recordings Collection',
        'attribution': NdlHistoricalDataset.attribution,
        'url': NdlHistoricalDataset.documentationUrl,
        'licenseScope': 'Public-domain bibliographic metadata only',
        'snapshotDate': NdlSnapshotVerifier.supportedSnapshotId,
        'tsvSha256': _tsvSha,
        'tsvBytes': 1,
        'zipSha256': _zipSha,
        'recordCount': 1,
      },
      'records': [
        {
          'pid': 'info:ndljp/pid/1001',
          'title': '架空曲',
          'creator': '架空歌手',
          'publisher': '',
          'publicationDate': '',
          'productNumber': '',
          'genre': '',
          'access': '',
          'rights': '',
        },
      ],
    }),
  ),
);

final _manifest = NdlProjectedSnapshotManifest(
  assetSha256: sha256.convert(_snapshot).toString(),
  assetBytes: _snapshot.length,
  tsvSha256: _tsvSha,
  tsvBytes: 1,
  zipSha256: _zipSha,
  expectedRowCount: 1,
);

final _labels = NdlArchiveBrowserLabels(
  title: 'Archive browser',
  metadataNotice: 'Bibliographic metadata only',
  titleQuery: 'Archive title',
  search: 'Search archive',
  loading: 'Loading archive',
  loadError: 'Archive could not be loaded',
  retry: 'Try again',
  queryTooLong: 'Title is too long',
  noMatches: 'No archive matches',
  resultCount: (count) => 'Showing $count archive items',
  snapshot: (id) => 'Snapshot $id',
  documentation: 'Dataset documentation',
  contributors: 'Contributors',
  publisher: 'Publisher',
  publicationDate: 'Publication date',
  productNumber: 'Product number',
  genre: 'Genre',
  historicalAccess: 'Historical access',
  historicalCopyright: 'Historical copyright',
  openArchiveItem: (pid) => 'Open $pid',
);

Widget _app(
  Future<Uint8List> Function(int) loadLocalBytes,
  ValueChanged<Uri> onOpenLink,
) => MaterialApp(
  home: Builder(
    builder: (context) => Scaffold(
      body: TextButton(
        onPressed: () => Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => NdlArchiveHost(
              manifest: _manifest,
              loadLocalBytes: loadLocalBytes,
              labels: _labels,
              onOpenLink: onOpenLink,
            ),
          ),
        ),
        child: const Text('Open archive'),
      ),
    ),
  ),
);

Future<void> _open(WidgetTester tester) async {
  await tester.tap(find.text('Open archive'));
  await tester.pumpAndSettle();
}

Future<void> _submit(WidgetTester tester) async {
  await tester.testTextInput.receiveAction(TextInputAction.search);
  await tester.pump();
}

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (finder.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  expect(finder, findsOneWidget);
}

void main() {
  testWidgets(
    'bounds explicit search, verifies native results and opens links',
    (tester) async {
      final caps = <int>[];
      final opened = <Uri>[];
      await tester.pumpWidget(
        _app((cap) async {
          caps.add(cap);
          return caps.length == 1
              ? (Uint8List.fromList(_snapshot)..[0] = 0)
              : _snapshot;
        }, opened.add),
      );
      await _open(tester);
      expect(caps, isEmpty);
      expect(opened, isEmpty);
      await tester.tap(find.text(_labels.documentation));
      expect(opened, [
        Uri.parse('https://www.ndl.go.jp/en/dlib/standards/opendataset/'),
      ]);

      await tester.enterText(find.byType(TextField), '架空曲');
      expect(caps, isEmpty);
      await _submit(tester);
      await _waitFor(tester, find.text(_labels.loadError));

      await tester.tap(find.text(_labels.retry));
      await _waitFor(tester, find.text(_labels.resultCount(1)));
      expect(caps, [_snapshot.length, _snapshot.length]);
      expect(opened, hasLength(1));

      final itemLink = find.text(
        _labels.openArchiveItem('info:ndljp/pid/1001'),
      );
      await tester.ensureVisible(itemLink);
      await tester.pumpAndSettle();
      await tester.tap(itemLink);
      expect(opened.last, Uri.parse('https://dl.ndl.go.jp/pid/1001'));
    },
  );

  testWidgets('reopened routes wait for a retired read and skip retired work', (
    tester,
  ) async {
    final pending = Completer<Uint8List>();
    var loads = 0;
    await tester.pumpWidget(
      _app((_) {
        loads++;
        return loads == 1 ? pending.future : Future.value(_snapshot);
      }, (_) => fail('Unexpected external link')),
    );
    await _open(tester);
    await tester.enterText(find.byType(TextField), '架空曲');
    await _submit(tester);
    expect(loads, 1);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Open archive'), findsOneWidget);

    await _open(tester);
    expect(find.text(_labels.title), findsOneWidget);
    expect(find.text('架空曲'), findsNothing);
    expect(loads, 1);
    await tester.enterText(find.byType(TextField), 'retired query');
    await _submit(tester);
    expect(loads, 1);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await _open(tester);
    await tester.enterText(find.byType(TextField), '架空曲');
    await _submit(tester);
    expect(loads, 1);

    pending.completeError(StateError('Failure from the closed archive route'));
    await _waitFor(tester, find.text(_labels.resultCount(1)));
    expect(loads, 2);
    expect(find.text(_labels.loadError), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('replaced loaders share one slot and skip superseded requests', (
    tester,
  ) async {
    final firstRead = Completer<Uint8List>();
    final latestRead = Completer<Uint8List>();
    final loads = <String>[];
    final loader = ValueNotifier<Future<Uint8List> Function(int)>((_) {
      loads.add('first');
      return firstRead.future;
    });
    addTearDown(loader.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ValueListenableBuilder(
          valueListenable: loader,
          builder: (_, load, _) => NdlArchiveHost(
            manifest: _manifest,
            loadLocalBytes: load,
            labels: _labels,
            onOpenLink: (_) => fail('Unexpected external link'),
          ),
        ),
      ),
    );

    await tester.enterText(find.byType(TextField), '架空曲');
    await _submit(tester);
    expect(loads, ['first']);

    loader.value = (_) async {
      loads.add('superseded');
      return _snapshot;
    };
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'superseded');
    await _submit(tester);

    loader.value = (_) {
      loads.add('latest');
      return latestRead.future;
    };
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'outdated');
    await _submit(tester);
    await tester.enterText(find.byType(TextField), '架空曲');
    await _submit(tester);
    expect(loads, ['first']);

    firstRead.completeError(StateError('Failure from retired loader'));
    await tester.pump();
    expect(loads, ['first', 'latest']);
    expect(find.text(_labels.loadError), findsNothing);
    expect(find.text(_labels.noMatches), findsNothing);

    latestRead.complete(_snapshot);
    await _waitFor(tester, find.text(_labels.resultCount(1)));
    expect(loads, ['first', 'latest']);
    expect(tester.takeException(), isNull);
  });
}
