import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:singbook/providers/extra/ndl_projected_snapshot.dart';

const _tsvHash =
    'ed695706a2c389b0ef60668f17d73a03446c632f0cbaba3310a4173a4bba987e';
const _zipHash =
    '59316685ef80ae3d50f24c1d7a486a12422aed2edc286677bee6500b413b8e6a';
const _tsvBytes = 250;
const _pid = 'info:ndljp/pid/42';
const _record = <String, Object>{
  'pid': _pid,
  'title': '原題||Archive title',
  'creator': '演奏者||  唄',
  'publisher': '出版社',
  'publicationDate': '1932',
  'productNumber': '625-B',
  'genre': '歌謡曲',
  'access': '館内限定',
  'rights': '資料の権利表記',
};
const _source = <String, Object>{
  'name': 'National Diet Library Historical Recordings Collection',
  'attribution': 'National Diet Library, Historical Recordings Collection',
  'url': 'https://www.ndl.go.jp/en/dlib/standards/opendataset/',
  'licenseScope': 'Public-domain bibliographic metadata only',
  'snapshotDate': '2026-02-02',
  'tsvSha256': _tsvHash,
  'tsvBytes': _tsvBytes,
  'zipSha256': _zipHash,
  'recordCount': 1,
};

Uint8List _asset({
  Object schemaVersion = 1,
  Map<String, Object> source = _source,
  List<Map<String, Object?>> records = const [_record],
}) => _encode({
  'schemaVersion': schemaVersion,
  'source': source,
  'records': records,
});

Uint8List _encode(Object value) =>
    Uint8List.fromList(utf8.encode('${jsonEncode(value)}\n'));

NdlProjectedSnapshotManifest _manifest(
  Uint8List bytes, {
  int? assetBytes,
  int tsvBytes = _tsvBytes,
  int count = 1,
}) => NdlProjectedSnapshotManifest(
  assetSha256: sha256.convert(bytes).toString(),
  assetBytes: assetBytes ?? bytes.length,
  tsvSha256: _tsvHash,
  tsvBytes: tsvBytes,
  zipSha256: _zipHash,
  expectedRowCount: count,
);

void main() {
  test('reads exact pinned bytes and preserves archive metadata', () {
    final bytes = _asset();
    final dataset = NdlProjectedSnapshotVerifier.verify(
      bytes,
      manifest: _manifest(bytes),
    );
    final item = dataset.lookupPid(_pid)!;
    expect(dataset.length, 1);
    expect(item.title, _record['title']);
    expect(item.creatorCredits, ['演奏者', '  唄']);
    expect(item.publisher, _record['publisher']);
    expect(item.publicationDate, _record['publicationDate']);
    expect(item.productNumber, _record['productNumber']);
    expect(item.genre, _record['genre']);
    expect(item.accessRestriction, _record['access']);
    expect(item.copyrightStatus, _record['rights']);
    expect(item.archivePage.toString(), 'https://dl.ndl.go.jp/pid/42');
    expect(dataset.searchTitle('  archive TITLE ').single, same(item));
  });

  test('object order is immaterial once the exact bytes are pinned', () {
    final bytes = _encode({
      'records': [Map.fromEntries(_record.entries.toList().reversed)],
      'source': Map.fromEntries(_source.entries.toList().reversed),
      'schemaVersion': 1,
    });
    expect(
      NdlProjectedSnapshotVerifier.verify(
        bytes,
        manifest: _manifest(bytes),
      ).lookupPid(_pid),
      isNotNull,
    );
    expect(
      () => NdlProjectedSnapshotVerifier.verify(
        bytes,
        manifest: _manifest(_asset()),
      ),
      throwsFormatException,
    );
  });

  test('rejects tampered bytes, length mismatch and malformed UTF-8', () {
    final bytes = _asset();
    final manifest = _manifest(bytes);
    bytes[4] ^= 1;
    expect(
      () => NdlProjectedSnapshotVerifier.verify(bytes, manifest: manifest),
      throwsFormatException,
    );
    expect(
      () => NdlProjectedSnapshotVerifier.verify(
        Uint8List.sublistView(bytes, 0, bytes.length - 1),
        manifest: manifest,
      ),
      throwsFormatException,
    );
    final malformed = Uint8List.fromList([0xff]);
    expect(
      () => NdlProjectedSnapshotVerifier.verify(
        malformed,
        manifest: _manifest(malformed),
      ),
      throwsFormatException,
    );
  });

  test('checks source semantics against independent upstream pins', () {
    for (final (key, wrong) in [
      ('name', 'Another archive'),
      ('attribution', 'Unknown'),
      ('url', 'https://example.test/'),
      ('licenseScope', 'Includes recordings'),
      ('snapshotDate', '2026-03-02'),
      ('tsvSha256', '0' * 64),
      ('tsvBytes', _tsvBytes + 1),
      ('tsvBytes', _tsvBytes.toDouble()),
      ('zipSha256', '0' * 64),
      ('recordCount', 2),
      ('unknown', 'text'),
    ]) {
      final bytes = _asset(source: {..._source, key: wrong});
      expect(
        () => NdlProjectedSnapshotVerifier.verify(
          bytes,
          manifest: _manifest(bytes),
        ),
        throwsFormatException,
        reason: key,
      );
    }
  });

  test('requires the supported schema and exact counts', () {
    for (final bytes in [
      _asset(schemaVersion: 2),
      _asset(schemaVersion: 1.0),
      _asset(records: []),
      _asset(
        records: [
          _record,
          {..._record, 'pid': 'info:ndljp/pid/43'},
        ],
      ),
    ]) {
      expect(
        () => NdlProjectedSnapshotVerifier.verify(
          bytes,
          manifest: _manifest(bytes),
        ),
        throwsFormatException,
      );
    }
  });

  test('rejects invalid fields and duplicate or malformed PIDs', () {
    for (final record in [
      {..._record}..remove('genre'),
      {..._record}
        ..remove('genre')
        ..['genreOther'] = 'genre',
      {..._record, 'rights': null},
      {..._record, 'creator': 1},
      {..._record, 'pid': 'info:ndljp/pid/042'},
      {..._record, 'pid': 'https://dl.ndl.go.jp/pid/42'},
      {..._record, 'pid': 'info:ndljp/pid/12345678901234567'},
      {..._record, 'pid': 'info:ndljp/pid/42\n'},
      {..._record, 'title': ' || '},
      {..._record, 'title': 'x' * 4097},
      {..._record, 'title': 'A\tB'},
      {..._record, 'title': 'A\rB'},
      {..._record, 'title': 'A\u0085B'},
      {..._record, 'title': 'A\ufeffB'},
      {..._record, 'title': String.fromCharCode(0xd800)},
    ]) {
      final bytes = _asset(records: [record]);
      expect(
        () => NdlProjectedSnapshotVerifier.verify(
          bytes,
          manifest: _manifest(bytes),
        ),
        throwsFormatException,
      );
    }
    final bytes = _asset(
      source: {..._source, 'recordCount': 2},
      records: [_record, _record],
    );
    expect(
      () => NdlProjectedSnapshotVerifier.verify(
        bytes,
        manifest: _manifest(bytes, count: 2),
      ),
      throwsFormatException,
    );
  });

  test('enforces byte, record and UTF-16 field bounds', () {
    final bytes = _asset();
    for (final manifest in [
      _manifest(bytes, count: 0),
      _manifest(bytes, count: 10001),
      _manifest(bytes, assetBytes: 4 * 1024 * 1024 + 1),
      _manifest(bytes, tsvBytes: 4 * 1024 * 1024 + 1),
    ]) {
      expect(
        () => NdlProjectedSnapshotVerifier.verify(bytes, manifest: manifest),
        throwsFormatException,
      );
    }
    final title = '𠮷' * 2048;
    final bounded = _asset(
      records: [
        {..._record, 'title': title},
      ],
    );
    expect(
      NdlProjectedSnapshotVerifier.verify(
        bounded,
        manifest: _manifest(bounded),
      ).lookupPid(_pid)?.title,
      title,
    );
  });
}
