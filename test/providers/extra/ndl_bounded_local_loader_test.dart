import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:singbook/providers/extra/ndl_bounded_local_loader.dart';
import 'package:singbook/providers/extra/ndl_historical_dataset.dart';

final class _OversizeChunk extends ListBase<int> {
  @override
  int get length => NdlHistoricalDataset.maxTsvBytes;

  @override
  set length(int value) => throw UnsupportedError('Cannot resize chunk');

  @override
  int operator [](int index) => throw StateError('Oversize chunk was read');

  @override
  void operator []=(int index, int value) =>
      throw UnsupportedError('Cannot alter chunk');
}

void main() {
  test('preserves exact bytes across chunks at the cap', () async {
    final bytes = await NdlBoundedLocalLoader.readStream(
      () => Stream.fromIterable([
        [0xef, 0xbb],
        [],
        [0xbf, 0x09, 0x0d],
        [0x0a],
      ]),
      maxBytes: 6,
    );

    expect(bytes, [0xef, 0xbb, 0xbf, 0x09, 0x0d, 0x0a]);
  });

  test('validates the cap before opening the stream', () async {
    final caps = [0, -1, NdlHistoricalDataset.maxTsvBytes + 1];
    for (final cap in caps) {
      await expectLater(
        NdlBoundedLocalLoader.readStream(
          () => throw StateError('Invalid cap opened the stream'),
          maxBytes: cap,
        ),
        throwsRangeError,
      );
    }
  });

  test(
    'rejects cumulative overflow and cancels before further reads',
    () async {
      final cancelled = Completer<void>();
      var readPastCap = false;

      Stream<List<int>> chunks() async* {
        try {
          yield [1, 2];
          yield [3];
          readPastCap = true;
        } finally {
          cancelled.complete();
        }
      }

      await expectLater(
        NdlBoundedLocalLoader.readStream(chunks, maxBytes: 2),
        throwsFormatException,
      );
      expect(cancelled.isCompleted, isTrue);
      expect(readPastCap, isFalse);
    },
  );

  test('does not access elements of an oversized first chunk', () async {
    await expectLater(
      NdlBoundedLocalLoader.readStream(
        () => Stream.value(_OversizeChunk()),
        maxBytes: 16,
      ),
      throwsFormatException,
    );
  });

  test('propagates read errors and cancels the subscription', () async {
    final readError = FileSystemException('Read failed');
    final cancelled = Completer<void>();
    final stream = StreamController<List<int>>(onCancel: cancelled.complete);
    addTearDown(stream.close);

    final read = NdlBoundedLocalLoader.readStream(
      () => stream.stream,
      maxBytes: 2,
    );
    final expectation = expectLater(read, throwsA(same(readError)));
    stream.add([1]);
    stream.addError(readError);

    await expectation;
    expect(cancelled.isCompleted, isTrue);
  });

  test('reads a local file and rejects a directory', () async {
    final directory = await Directory.systemTemp.createTemp('ndl-loader-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File.fromUri(directory.uri.resolve('snapshot.tsv'));
    final contents = [0xef, 0xbb, 0xbf, 0x09, 0x0d, 0x0a];
    await file.writeAsBytes(contents);

    expect(
      await NdlBoundedLocalLoader.readFile(file, maxBytes: contents.length),
      contents,
    );
    await expectLater(
      NdlBoundedLocalLoader.readFile(file, maxBytes: contents.length - 1),
      throwsFormatException,
    );
    await expectLater(
      NdlBoundedLocalLoader.readFile(File(directory.path), maxBytes: 16),
      throwsA(isA<FileSystemException>()),
    );
  });
}
