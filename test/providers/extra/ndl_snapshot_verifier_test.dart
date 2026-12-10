import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:singbook/providers/extra/ndl_historical_dataset.dart';
import 'package:singbook/providers/extra/ndl_snapshot_verifier.dart';

const _header =
    '永続的識別子\tタイトル\t著者\t出版者\t出版日（W3CDTF）\t商品番号\t歴史的音源ジャンル\t公開範囲\t権利区分';
const _first =
    'info:ndljp/pid/1001\t星の架空曲\t架空乙[歌]\t\t\tABC-42\t\t'
    'インターネット公開\t許諾';
const _second =
    'info:ndljp/pid/1002\t星の架空曲\t架空乙[歌]\t\t\tABC-42\t\t'
    'インターネット公開\t保護期間満了';

Uint8List _encode(String text) => Uint8List.fromList(utf8.encode(text));

NdlSnapshotManifest _manifest(
  Uint8List bytes, {
  String snapshotId = NdlSnapshotVerifier.supportedSnapshotId,
  String schemaId = NdlSnapshotVerifier.supportedSchemaId,
  String? hash,
  int rows = 2,
  int? maxBytes,
}) => NdlSnapshotManifest(
  snapshotId: snapshotId,
  schemaId: schemaId,
  tsvSha256: hash ?? sha256.convert(bytes).toString(),
  expectedRowCount: rows,
  maxTsvBytes: maxBytes ?? bytes.length,
);

Matcher _formatError(String message) => throwsA(
  isA<FormatException>().having((error) => error.message, 'message', message),
);

void main() {
  final complete = _encode('\ufeff$_header\r\n$_first\r\n$_second\r\n');

  test(
    'accepts verified TSV and preserves archival identity and raw rights',
    () {
      final dataset = NdlSnapshotVerifier.verify(
        complete,
        manifest: _manifest(complete),
      );

      final items = dataset.searchTitle('星の架空曲');
      expect(dataset.length, 2);
      expect(items.map((item) => item.pid), [
        'info:ndljp/pid/1001',
        'info:ndljp/pid/1002',
      ]);
      expect(items.map((item) => item.productNumber), ['ABC-42', 'ABC-42']);
      expect(dataset.lookupPid('ABC-42'), isNull);
      expect(
        items.first.archivePage.toString(),
        'https://dl.ndl.go.jp/pid/1001',
      );
      expect(items.first.accessRestriction, 'インターネット公開');
      expect(items.map((item) => item.copyrightStatus), ['許諾', '保護期間満了']);
    },
  );

  test('rejects invalid manifest identity, digest and configured limits', () {
    for (final manifest in [
      _manifest(complete, snapshotId: '2026-02-03'),
      _manifest(complete, schemaId: 'unknown'),
      _manifest(complete, hash: '0' * 63),
      _manifest(complete, hash: 'z' * 64),
      _manifest(complete, hash: '${'0' * 63}\n'),
      _manifest(complete, rows: 0),
      _manifest(complete, rows: NdlHistoricalDataset.maxRows + 1),
      _manifest(complete, maxBytes: 0),
      _manifest(complete, maxBytes: NdlHistoricalDataset.maxTsvBytes + 1),
    ]) {
      expect(
        () => NdlSnapshotVerifier.verify(complete, manifest: manifest),
        _formatError('Invalid NDL snapshot manifest'),
      );
    }
  });

  test('checks the byte cap before hashing', () {
    final manifest = _manifest(complete, maxBytes: complete.length - 1);
    for (final bytes in [complete, Uint8List(0)]) {
      expect(
        () => NdlSnapshotVerifier.verify(bytes, manifest: manifest),
        _formatError('NDL snapshot TSV size outside bounds'),
      );
    }
  });

  test('authenticates exact bytes before parsing, including BOM and CRLF', () {
    final manifest = _manifest(complete);
    final modified = Uint8List.fromList(complete);
    modified[0] = 0xff;
    for (final bytes in [
      _encode('\ufeff$_header\r\n$_first\r\n'),
      _encode('$_header\n$_first\n$_second\n'),
      _encode(
        '\ufeff$_header\r\n$_first\r\n${_second.replaceFirst('ABC', 'XYZ')}\r\n',
      ),
      modified,
    ]) {
      expect(
        () => NdlSnapshotVerifier.verify(bytes, manifest: manifest),
        _formatError('NDL snapshot TSV SHA-256 mismatch'),
      );
    }
  });

  test('rejects malformed schemas despite a matching digest', () {
    final badHeader = _header.replaceFirst('著者', '作者');
    final wrongSchema = _encode('$badHeader\n$_first\n$_second\n');
    expect(
      () => NdlSnapshotVerifier.verify(
        wrongSchema,
        manifest: _manifest(wrongSchema),
      ),
      _formatError('Unexpected NDL TSV header'),
    );
  });

  test('rejects either direction of row count mismatch after hashing', () {
    for (final rows in [1, 3]) {
      expect(
        () => NdlSnapshotVerifier.verify(
          complete,
          manifest: _manifest(complete, rows: rows),
        ),
        _formatError('NDL snapshot TSV row count mismatch'),
      );
    }
  });
}
