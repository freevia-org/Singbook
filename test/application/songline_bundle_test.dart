import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:singbook/application/songline_bundle.dart';
import 'package:singbook/application/songline_import.dart';
import 'package:singbook/domain/models.dart';

void main() {
  final original = utf8.encode('Synthetic source\r\n');
  final converted = utf8.encode('''{
    "format": "sing-app/1",
    "title": "Synthetic score",
    "artist": "Example",
    "key": "C",
    "tempo": 90,
    "totalBeats": 4,
    "bars": [{"n": 1, "pass": 1, "t": 0, "beats": 4, "ts": [4, 4],
      "chords": [{"t": 0, "name": "C"}]}],
    "notes": [{"t": 0, "dur": 1, "midi": 60, "lyric": "Moon",
      "hyphen": false, "melisma": false, "bar": 1, "pass": 1}]
  }''');

  SonglineProvenance pin({Uint8List? source, Uint8List? json}) =>
      SonglineProvenance(
        commit: 'a' * 40,
        filename: 'example.txt',
        sourceSha256: sha256.convert(source ?? original).toString(),
        convertedSha256: sha256.convert(json ?? converted).toString(),
        expectedTitle: 'Synthetic score',
        expectedArtist: 'Example',
        attribution: 'Example',
        rightsStatement: 'Caller-supplied statement',
        rightsBasis: 'Synthetic fixture',
        notices: const ['Example notice'],
      );

  SongDocument importFiles({
    Uint8List? source,
    Uint8List? json,
    SonglineProvenance? provenance,
  }) => importPinnedSonglineFiles(
    originalTxtBytes: source ?? original,
    convertedJsonBytes: json ?? converted,
    documentId: 'test-songline-files',
    provenance: provenance ?? pin(),
  );

  Matcher formatError(String message) => isA<FormatException>().having(
    (error) => error.message,
    'message',
    message,
  );

  test('matches both digests and keeps caller-supplied provenance', () {
    final provenance = pin();
    final song = importFiles(provenance: provenance);
    final source = song.sources.single;
    final evidence = jsonMap(source.extra['songlineScoreImport']);
    expect(song.body, '[C]Moon');
    expect(source.matchKind, MatchKind.unverified);
    expect(source.candidate.url, provenance.url);
    expect(evidence['evidenceOrigin'], 'callerSupplied');
    expect(evidence['sourceSha256'], provenance.sourceSha256);
    expect(evidence['convertedSha256'], provenance.convertedSha256);
    expect(evidence['rightsStatement'], provenance.rightsStatement);
    expect(song.selectedRecording, isNull);
    expect(song.timingTracks, isEmpty);
  });

  test('rejects source bytes with changed line endings', () {
    expect(
      () => importFiles(source: utf8.encode('Synthetic source\n')),
      throwsA(formatError('Invalid Songline source file hash')),
    );
  });

  test('rejects empty or oversized source before comparing hashes', () {
    for (final source in [
      Uint8List(0),
      Uint8List(maxSonglineSourceBytes + 1),
    ]) {
      expect(
        () => importFiles(source: source),
        throwsA(formatError('Invalid Songline source file size')),
      );
    }
  });

  test('still rejects changed or empty converted bytes', () {
    expect(
      () => importFiles(json: Uint8List.fromList([...converted, 10])),
      throwsA(formatError('Invalid Songline converted file hash')),
    );
    expect(
      () => importFiles(json: Uint8List(0)),
      throwsA(formatError('Invalid Songline converted file size')),
    );
  });

  test('matching digests do not bypass JSON and score validation', () {
    final invalidJson = utf8.encode('not JSON');
    expect(
      () => importFiles(
        json: invalidJson,
        provenance: pin(json: invalidJson),
      ),
      throwsFormatException,
    );
    final unsupportedScore = utf8.encode('{"format":"other"}');
    expect(
      () => importFiles(
        json: unsupportedScore,
        provenance: pin(json: unsupportedScore),
      ),
      throwsA(formatError('Invalid Songline format')),
    );
  });
}
