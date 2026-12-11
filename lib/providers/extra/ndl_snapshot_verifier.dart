import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'ndl_historical_dataset.dart';

/// A caller-supplied, trusted pin for an NDL bibliographic snapshot.
/// Obtain its values independently of the untrusted delivery. The digest is
/// for the exact uncompressed TSV bytes, including any BOM and line endings.
class NdlSnapshotManifest {
  const NdlSnapshotManifest({
    required this.snapshotId,
    required this.schemaId,
    required this.tsvSha256,
    required this.expectedRowCount,
    required this.maxTsvBytes,
  });

  final String snapshotId;
  final String schemaId;
  final String tsvSha256;
  final int expectedRowCount;
  final int maxTsvBytes;
}

/// Verifies an already-extracted TSV for the supported snapshot and schema.
/// Acceptance verifies the bytes and row count against the trusted pin.
/// Item access and copyright statements retain their original scope.
class NdlSnapshotVerifier {
  static const supportedSnapshotId = '2026-02-02';
  static const supportedSchemaId =
      'ndl-historical-recordings-online-access-tsv-v1';
  static final _nonHex = RegExp(r'[^0-9a-f]');

  static NdlHistoricalDataset verify(
    Uint8List bytes, {
    required NdlSnapshotManifest manifest,
  }) {
    if (manifest.snapshotId != supportedSnapshotId ||
        manifest.schemaId != supportedSchemaId ||
        manifest.tsvSha256.length != 64 ||
        _nonHex.hasMatch(manifest.tsvSha256) ||
        manifest.expectedRowCount <= 0 ||
        manifest.expectedRowCount > NdlHistoricalDataset.maxRows ||
        manifest.maxTsvBytes <= 0 ||
        manifest.maxTsvBytes > NdlHistoricalDataset.maxTsvBytes) {
      throw const FormatException('Invalid NDL snapshot manifest');
    }
    if (bytes.isEmpty || bytes.length > manifest.maxTsvBytes) {
      throw const FormatException('NDL snapshot TSV size outside bounds');
    }
    if (sha256.convert(bytes).toString() != manifest.tsvSha256) {
      throw const FormatException('NDL snapshot TSV SHA-256 mismatch');
    }

    final dataset = NdlHistoricalDataset.fromTsv(bytes);
    if (dataset.length != manifest.expectedRowCount) {
      throw const FormatException('NDL snapshot TSV row count mismatch');
    }
    return dataset;
  }
}
