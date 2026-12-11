import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../application/ndl_archive_browser.dart';
import '../providers/extra/ndl_historical_dataset.dart';
import '../providers/extra/ndl_projected_snapshot.dart';
import '../providers/extra/ndl_snapshot_verifier.dart';
import 'ndl_archive_browser_screen.dart';

/// Route-local host for a trusted, bundled JSON projection of the archive.
///
/// [loadLocalBytes] must enforce its supplied byte cap while reading, or load
/// only a fixed packaged asset whose size is verified before packaging. The
/// host checks the returned length and verifies its hash in a native worker
/// isolate after an explicit title search. Flutter's packaged-asset API reads
/// the complete resource before its runtime length check.
class NdlArchiveHost extends StatefulWidget {
  const NdlArchiveHost({
    super.key,
    required this.manifest,
    required this.loadLocalBytes,
    required this.labels,
    required this.onOpenLink,
  });

  final NdlProjectedSnapshotManifest manifest;
  final Future<Uint8List> Function(int maxBytes) loadLocalBytes;
  final NdlArchiveBrowserLabels labels;
  final ValueChanged<Uri> onOpenLink;

  @override
  State<NdlArchiveHost> createState() => _NdlArchiveHostState();
}

class _NdlArchiveHostState extends State<NdlArchiveHost> {
  late _IsolateTitleBrowser _browser = _createBrowser();

  _IsolateTitleBrowser _createBrowser() =>
      _IsolateTitleBrowser(widget.manifest, widget.loadLocalBytes);

  @override
  void didUpdateWidget(covariant NdlArchiveHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.manifest != oldWidget.manifest ||
        widget.loadLocalBytes != oldWidget.loadLocalBytes) {
      _browser.dispose();
      _browser = _createBrowser();
    }
  }

  @override
  void dispose() {
    _browser.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => NdlArchiveBrowserScreen(
    browser: _browser,
    labels: widget.labels,
    onOpenLink: widget.onOpenLink,
  );
}

// Archive routes share the native worker budget through the app UI isolate.
// Closing a route cannot interrupt a dispatched read or worker.
final _archiveSearchQueue = _ArchiveSearchQueue();

class _ArchiveSearchQueue {
  Future<void>? _tail;

  Future<List<NdlHistoricalItem>> run({
    required bool Function() isCurrent,
    required Future<List<NdlHistoricalItem>> Function() search,
  }) async {
    final previous = _tail;
    final finished = Completer<void>();
    _tail = finished.future;
    try {
      if (previous != null) await previous;
      if (!isCurrent()) return const [];
      final items = await search();
      return isCurrent() ? items : const [];
    } finally {
      if (identical(_tail, finished.future)) _tail = null;
      finished.complete();
    }
  }
}

typedef _TitleSearch = ({
  NdlProjectedSnapshotManifest manifest,
  Uint8List bytes,
  String title,
  int limit,
});

List<NdlHistoricalItem> _verifyAndSearch(_TitleSearch request) =>
    NdlProjectedSnapshotVerifier.verify(
      request.bytes,
      manifest: request.manifest,
    ).searchTitle(request.title, limit: request.limit);

class _IsolateTitleBrowser implements NdlArchiveTitleBrowser {
  _IsolateTitleBrowser(this._manifest, this._loadBounded);

  final NdlProjectedSnapshotManifest _manifest;
  final Future<Uint8List> Function(int maxBytes) _loadBounded;
  var _generation = 0;
  var _disposed = false;

  void dispose() {
    _disposed = true;
  }

  bool _isCurrent(int generation) => !_disposed && generation == _generation;

  @override
  String get snapshotId => NdlSnapshotVerifier.supportedSnapshotId;
  @override
  String get attribution => NdlHistoricalDataset.attribution;
  @override
  Uri get documentationPage => Uri.parse(NdlHistoricalDataset.documentationUrl);

  @override
  Future<List<NdlHistoricalItem>> searchTitle(
    String title, {
    int limit = NdlHistoricalDataset.maxResults,
  }) async {
    if (_disposed || title.length > 256 || title.trim().isEmpty || limit <= 0) {
      return const [];
    }
    if (kIsWeb) {
      throw UnsupportedError('Archive search requires a native worker isolate');
    }

    final generation = ++_generation;
    return _archiveSearchQueue.run(
      isCurrent: () => _isCurrent(generation),
      search: () => _search(title, limit, generation),
    );
  }

  Future<List<NdlHistoricalItem>> _search(
    String title,
    int limit,
    int generation,
  ) async {
    final cap = _manifest.assetBytes;
    if (cap <= 0 || cap > NdlProjectedSnapshotVerifier.maxAssetBytes) {
      throw const FormatException('Invalid NDL snapshot byte cap');
    }
    final bytes = await _loadBounded(cap);
    if (!_isCurrent(generation)) return const [];
    if (bytes.length != cap) {
      throw const FormatException('NDL snapshot asset size mismatch');
    }
    return compute(_verifyAndSearch, (
      manifest: _manifest,
      bytes: bytes,
      title: title,
      limit: limit,
    ), debugLabel: 'singbook-ndl-archive-search');
  }
}
