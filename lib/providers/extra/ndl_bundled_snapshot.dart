import 'package:flutter/services.dart';

import 'ndl_projected_snapshot.dart';

/// The generated, metadata-only NDL projection shipped in the app bundle.
abstract final class NdlBundledSnapshot {
  static const assetPath = 'assets/ndl/2026-02-02.json';

  // Pin independently of the payload. See docs/ndl-snapshot.md for provenance
  // and the generator's exact-byte build check.
  static const manifest = NdlProjectedSnapshotManifest(
    assetSha256:
        'ff9eedce3eac55bbad7a2ce0adc68f00b67e0501f17d0f489637f548acb7ffea',
    assetBytes: 2206496,
    tsvSha256:
        'ed695706a2c389b0ef60668f17d73a03446c632f0cbaba3310a4173a4bba987e',
    tsvBytes: 1494219,
    zipSha256:
        '59316685ef80ae3d50f24c1d7a486a12422aed2edc286677bee6500b413b8e6a',
    expectedRowCount: 6137,
  );

  /// Load only the pinned app asset for verification by the archive worker.
  ///
  /// Flutter's asset API reads one complete resource. The verified build asset
  /// bounds that read. Check the caller's cap before reading, and enforce the
  /// exact length before passing a view to the runtime SHA-256 verifier.
  static Future<Uint8List> load(int maxBytes) async {
    if (maxBytes != manifest.assetBytes) {
      throw const FormatException('Invalid bundled NDL snapshot byte cap');
    }
    final data = await rootBundle.load(assetPath);
    if (data.lengthInBytes != maxBytes) {
      throw const FormatException('NDL snapshot asset size mismatch');
    }
    return Uint8List.sublistView(data);
  }
}
