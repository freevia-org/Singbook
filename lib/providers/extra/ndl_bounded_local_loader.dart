import 'dart:io';
import 'dart:typed_data';

import 'ndl_historical_dataset.dart';

/// Reads exact TSV bytes from local sources on native Dart targets.
/// Pass the result to `NdlSnapshotVerifier` to establish snapshot identity.
class NdlBoundedLocalLoader {
  /// Opens a regular local file selected by the caller.
  static Future<Uint8List> readFile(File file, {required int maxBytes}) {
    return readStream(() async* {
      final type = await FileSystemEntity.type(file.path);
      if (type != FileSystemEntityType.file) {
        throw FileSystemException('Expected an NDL snapshot file', file.path);
      }
      yield* file.openRead();
    }, maxBytes: maxBytes);
  }

  /// Reads a local byte stream with a cap supplied by the trusted manifest.
  /// The loader checks each chunk's length before accessing or retaining its
  /// bytes. The stream producer controls the size of its own chunk allocations.
  static Future<Uint8List> readStream(
    Stream<List<int>> Function() openRead, {
    required int maxBytes,
  }) async {
    if (maxBytes <= 0 || maxBytes > NdlHistoricalDataset.maxTsvBytes) {
      throw RangeError.range(maxBytes, 1, NdlHistoricalDataset.maxTsvBytes);
    }

    final bytes = BytesBuilder(copy: false);
    await for (final chunk in openRead()) {
      if (chunk.length > maxBytes - bytes.length) {
        throw const FormatException('NDL snapshot TSV size outside bounds');
      }
      if (chunk.isNotEmpty) {
        bytes.add(Uint8List.fromList(chunk));
      }
    }
    return bytes.takeBytes();
  }
}
