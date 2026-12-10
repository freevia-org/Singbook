import 'dart:typed_data';

import '../providers/extra/ndl_historical_dataset.dart';
import '../providers/extra/ndl_snapshot_verifier.dart';

/// On-demand access to one pinned NDL bibliographic snapshot.
///
/// Use a trusted manifest supplied independently of the payload. The local
/// reader must enforce the manifest's byte cap before allocating the TSV.
/// Search and lookup return archival references and historical access and
/// copyright statements for display. Those statements grant no reuse rights.
/// Opening an archive page is a separate user action handled by the caller.
/// A UI should let only its latest active request update the view and consider
/// running verification and parsing off the UI isolate for production data.
class NdlArchiveBrowser {
  NdlArchiveBrowser({required this._manifest, required this._loadLocalBytes});

  final NdlSnapshotManifest _manifest;
  final Future<Uint8List> Function() _loadLocalBytes;
  Future<NdlHistoricalDataset>? _verifiedDataset;

  // Keep the pre-load check aligned with the dataset parser's PID format.
  static final _pidPattern = RegExp(r'^info:ndljp/pid/[1-9][0-9]{0,15}$');

  String get snapshotId => _manifest.snapshotId;
  String get attribution => NdlHistoricalDataset.attribution;
  Uri get documentationPage => Uri.parse(NdlHistoricalDataset.documentationUrl);

  Future<List<NdlHistoricalItem>> searchTitle(
    String title, {
    int limit = NdlHistoricalDataset.maxResults,
  }) async {
    if (limit <= 0 || title.length > 256 || title.trim().isEmpty)
      return const [];
    return (await _dataset()).searchTitle(title, limit: limit);
  }

  /// Retrieves an exact archive PID from the verified snapshot.
  Future<NdlHistoricalItem?> lookupPid(String pid) async {
    if (pid.length > 'info:ndljp/pid/'.length + 16 ||
        _pidPattern.stringMatch(pid) != pid) {
      return null;
    }
    return (await _dataset()).lookupPid(pid);
  }

  Future<NdlHistoricalDataset> _dataset() =>
      _verifiedDataset ??= Future.sync(_loadLocalBytes)
          .then(
            (bytes) => NdlSnapshotVerifier.verify(bytes, manifest: _manifest),
          )
          .catchError((Object error, StackTrace stackTrace) {
            _verifiedDataset = null;
            Error.throwWithStackTrace(error, stackTrace);
          });
}
