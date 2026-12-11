import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'ndl_historical_dataset.dart';
import 'ndl_snapshot_verifier.dart';

/// Trusted values for the exact generated asset and its upstream snapshot.
/// Supply these independently of the asset being verified.
class NdlProjectedSnapshotManifest {
  const NdlProjectedSnapshotManifest({
    required this.assetSha256,
    required this.assetBytes,
    required this.tsvSha256,
    required this.tsvBytes,
    required this.zipSha256,
    required this.expectedRowCount,
  });

  final String assetSha256;
  final int assetBytes;
  final String tsvSha256;
  final int tsvBytes;
  final String zipSha256;
  final int expectedRowCount;
}

/// Reads the metadata-only JSON schema emitted by tool/ndl/build_snapshot.py.
class NdlProjectedSnapshotVerifier {
  static const maxAssetBytes = 4 * 1024 * 1024;
  static const maxRows = NdlHistoricalDataset.maxRows;
  static const _schemaVersion = 1;
  static const _tsvHeader =
      '永続的識別子\tタイトル\t著者\t出版者\t出版日（W3CDTF）\t商品番号\t歴史的音源ジャンル\t公開範囲\t権利区分';
  static const _fields = [
    'pid',
    'title',
    'creator',
    'publisher',
    'publicationDate',
    'productNumber',
    'genre',
    'access',
    'rights',
  ];
  static final _nonHex = RegExp(r'[^0-9a-f]');
  static final _invalidField = RegExp(r'[\x00-\x1f\x7f-\x9f\ufeff]');

  static NdlHistoricalDataset verify(
    Uint8List bytes, {
    required NdlProjectedSnapshotManifest manifest,
  }) {
    if (manifest.assetBytes <= 0 ||
        manifest.assetBytes > maxAssetBytes ||
        manifest.tsvBytes <= 0 ||
        manifest.tsvBytes > NdlHistoricalDataset.maxTsvBytes ||
        manifest.expectedRowCount <= 0 ||
        manifest.expectedRowCount > maxRows ||
        !_isDigest(manifest.assetSha256) ||
        !_isDigest(manifest.tsvSha256) ||
        !_isDigest(manifest.zipSha256)) {
      throw const FormatException('Invalid NDL projected snapshot manifest');
    }
    if (bytes.length != manifest.assetBytes) {
      throw const FormatException('NDL projected snapshot size mismatch');
    }
    if (sha256.convert(bytes).toString() != manifest.assetSha256) {
      throw const FormatException('NDL projected snapshot SHA-256 mismatch');
    }

    final root = jsonDecode(utf8.decode(bytes));
    if (root is! Map<String, dynamic> ||
        root.length != 3 ||
        root['schemaVersion'] is! int ||
        root['schemaVersion'] != _schemaVersion) {
      throw const FormatException('Unsupported NDL projected snapshot schema');
    }
    final expectedSource = {
      'name': 'National Diet Library Historical Recordings Collection',
      'attribution': NdlHistoricalDataset.attribution,
      'url': NdlHistoricalDataset.documentationUrl,
      'licenseScope': 'Public-domain bibliographic metadata only',
      'snapshotDate': NdlSnapshotVerifier.supportedSnapshotId,
      'tsvSha256': manifest.tsvSha256,
      'tsvBytes': manifest.tsvBytes,
      'zipSha256': manifest.zipSha256,
      'recordCount': manifest.expectedRowCount,
    };
    final source = root['source'];
    if (source is! Map<String, dynamic> ||
        source.length != expectedSource.length ||
        expectedSource.entries.any((entry) {
          final value = source[entry.key];
          return (entry.value is int && value is! int) || value != entry.value;
        })) {
      throw const FormatException('NDL projected snapshot source mismatch');
    }
    final records = root['records'];
    if (records is! List || records.length != manifest.expectedRowCount) {
      throw const FormatException('NDL projected snapshot row count mismatch');
    }

    // Validate fields before constructing the TSV so no JSON string can add
    // delimiters or change through ill-formed UTF-16 replacement.
    final tsv = StringBuffer()..writeln(_tsvHeader);
    for (final (index, record) in records.indexed) {
      if (record is! Map<String, dynamic> || record.length != _fields.length) {
        throw FormatException('Invalid NDL projected record ${index + 1}');
      }
      final values = <String>[];
      for (final key in _fields) {
        final value = record[key];
        if (value is! String || !_isField(value)) {
          throw FormatException(
            'Invalid NDL projected field at row ${index + 1}',
          );
        }
        values.add(value);
      }
      tsv.writeln(values.join('\t'));
    }
    // Preserve PID, title, and creator/access/rights behavior across the two
    // readers. The TSV digest identifies the upstream file. The JSON digest
    // independently pins the projection derived from it.
    return NdlHistoricalDataset.fromTsv(
      Uint8List.fromList(utf8.encode(tsv.toString())),
    );
  }

  static bool _isDigest(String value) =>
      value.length == 64 && !_nonHex.hasMatch(value);

  static bool _isField(String value) =>
      value.length <= 4096 &&
      !_invalidField.hasMatch(value) &&
      !value.runes.any((rune) => rune >= 0xd800 && rune <= 0xdfff);
}
