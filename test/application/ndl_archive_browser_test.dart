import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:singbook/application/ndl_archive_browser.dart';
import 'package:singbook/providers/extra/ndl_snapshot_verifier.dart';

const _header =
    '永続的識別子\tタイトル\t著者\t出版者\t出版日（W3CDTF）\t商品番号\t歴史的音源ジャンル\t公開範囲\t権利区分';
const _title = '星の架空曲';
const _firstPid = 'info:ndljp/pid/1001';
const _secondPid = 'info:ndljp/pid/1002';

Uint8List _snapshot(Iterable<int> ids) => Uint8List.fromList(
  utf8.encode(
    [
      _header,
      for (final id in ids)
        'info:ndljp/pid/$id\t$_title||架空の星\t架空乙[作曲]||架空乙[歌]\t'
            '架空レーベル\t1927\tABC-42\t架空分類\tインターネット公開\t許諾',
    ].join('\n'),
  ),
);

NdlSnapshotManifest _manifest(Uint8List bytes, int rows) => NdlSnapshotManifest(
  snapshotId: NdlSnapshotVerifier.supportedSnapshotId,
  schemaId: NdlSnapshotVerifier.supportedSchemaId,
  tsvSha256: sha256.convert(bytes).toString(),
  expectedRowCount: rows,
  maxTsvBytes: bytes.length,
);

void main() {
  test(
    'loads on first request and shares verified data across requests',
    () async {
      final bytes = _snapshot([1001, 1002]);
      final pending = Completer<Uint8List>();
      var loads = 0;
      final browser = NdlArchiveBrowser(
        manifest: _manifest(bytes, 2),
        loadLocalBytes: () {
          loads++;
          return pending.future;
        },
      );

      expect(browser.snapshotId, '2026-02-02');
      expect(browser.attribution, contains('National Diet Library'));
      expect(browser.documentationPage.host, 'www.ndl.go.jp');
      expect(await browser.searchTitle(' '), isEmpty);
      expect(await browser.searchTitle(_title, limit: 0), isEmpty);
      expect(await browser.searchTitle('x' * 257), isEmpty);
      for (final pid in [
        '',
        'ABC-42',
        'https://dl.ndl.go.jp/pid/1002',
        'info:ndljp/pid/01001',
        '$_firstPid\n',
        'info:ndljp/pid/${'9' * 17}',
        'info:ndljp/pid/${'9' * 4096}',
      ]) {
        expect(await browser.lookupPid(pid), isNull);
      }
      expect(loads, 0);

      final matches = browser.searchTitle(_title);
      final lookup = browser.lookupPid(_secondPid);
      expect(loads, 1);
      pending.complete(bytes);
      final items = await matches;
      expect(items.map((item) => item.pid), [_firstPid, _secondPid]);
      expect(items[0].productNumber, items[1].productNumber);
      expect(await lookup, same(items[1]));
      expect(await browser.lookupPid('ABC-42'), isNull);
      expect(await browser.lookupPid('https://dl.ndl.go.jp/pid/1002'), isNull);
      expect(
        (await browser.searchTitle('架空の星', limit: 1)).single,
        same(items[0]),
      );
      expect(items[0].creatorCredits, ['架空乙[作曲]', '架空乙[歌]']);
      expect(items[0].archivePage.toString(), 'https://dl.ndl.go.jp/pid/1001');
      expect(items[0].accessRestriction, 'インターネット公開');
      expect(items[0].copyrightStatus, '許諾');
      expect(loads, 1);
    },
  );

  test(
    'retries loader and verification failures without exposing bad rows',
    () async {
      final bytes = _snapshot([1001, 1002]);
      var loads = 0;
      final browser = NdlArchiveBrowser(
        manifest: _manifest(bytes, 2),
        loadLocalBytes: () {
          loads++;
          if (loads == 1) throw StateError('Local asset missing');
          return Future.value(loads == 2 ? _snapshot([1001]) : bytes);
        },
      );

      await expectLater(browser.searchTitle(_title), throwsStateError);
      await expectLater(browser.lookupPid(_firstPid), throwsFormatException);
      expect((await browser.lookupPid(_secondPid))?.pid, _secondPid);
      expect((await browser.searchTitle(_title)).length, 2);
      expect(loads, 3);
    },
  );

  test('caps user-requested results at fifty in snapshot order', () async {
    final bytes = _snapshot(List.generate(51, (index) => 1001 + index));
    final browser = NdlArchiveBrowser(
      manifest: _manifest(bytes, 51),
      loadLocalBytes: () async => bytes,
    );

    final items = await browser.searchTitle(_title, limit: 1000);
    expect(items.length, 50);
    expect(items.last.pid, 'info:ndljp/pid/1050');
    expect(() => items.clear(), throwsUnsupportedError);
    expect(
      (await browser.lookupPid('info:ndljp/pid/1051'))?.pid,
      'info:ndljp/pid/1051',
    );
  });
}
