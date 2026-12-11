import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../domain/models.dart';
import 'songline_import.dart';

/// Maximum size of the original TXT accepted by the two-file import path.
const maxSonglineSourceBytes = 4 * 1024 * 1024;

/// Checks the exact TXT and converted JSON bytes against a separately supplied
/// pin, then parses the supported score format. The TXT is used only for the
/// digest check. Matching digests do not prove how the JSON was produced,
/// publisher authenticity, or the item's rights.
SongDocument importPinnedSonglineFiles({
  required Uint8List originalTxtBytes,
  required Uint8List convertedJsonBytes,
  required String documentId,
  required SonglineProvenance provenance,
}) {
  if (originalTxtBytes.isEmpty ||
      originalTxtBytes.length > maxSonglineSourceBytes) {
    throw const FormatException('Invalid Songline source file size');
  }
  if (sha256.convert(originalTxtBytes).toString() != provenance.sourceSha256) {
    throw const FormatException('Invalid Songline source file hash');
  }
  return importSonglineScore(
    convertedJsonBytes,
    documentId: documentId,
    provenance: provenance,
  );
}
