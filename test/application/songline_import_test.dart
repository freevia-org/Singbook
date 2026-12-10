import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:singbook/application/songline_import.dart';
import 'package:singbook/data/library_repository.dart';
import 'package:singbook/domain/chordpro.dart';
import 'package:singbook/domain/models.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

Uint8List encodeScore(JsonMap value) => utf8.encode(jsonEncode(value));

SonglineProvenance provenanceFor(
  Uint8List bytes, {
  String title = 'Invented score',
  String artist = 'Example',
}) => SonglineProvenance(
  commit: 'a' * 40,
  filename: 'example.txt',
  sourceSha256: 'b' * 64,
  convertedSha256: sha256.convert(bytes).toString(),
  expectedTitle: title,
  expectedArtist: artist,
  attribution: 'Example arrangement for a synthetic test',
  rightsStatement: 'Public domain fixture',
  rightsBasis: 'Invented words and tune for testing',
  notices: const ['Example notice'],
);

JsonMap bar(
  int n,
  int pass,
  num beat,
  num beats,
  List<int> meter,
  List<(num, String)> changes,
) => {
  'n': n,
  'pass': pass,
  't': beat,
  'beats': beats,
  'ts': meter,
  'chords': [
    for (final (onset, name) in changes) {'t': onset, 'name': name},
  ],
};

JsonMap note(
  int bar,
  int pass,
  num beat,
  num duration,
  String lyric, {
  bool hyphen = false,
  bool melisma = false,
}) => {
  'bar': bar,
  'pass': pass,
  't': beat,
  'dur': duration,
  'midi': 60,
  'lyric': lyric,
  'hyphen': hyphen,
  'melisma': melisma,
};

JsonMap score() => {
  'format': 'sing-app/1',
  'title': 'Invented score',
  'artist': 'Example',
  'key': 'C',
  'tempo': 90,
  'totalBeats': 10,
  'bars': [
    bar(1, 1, 0, 2, [2, 4], [(0, 'C')]),
    bar(2, 1, 2, 3, [6, 8], [(2, 'F/C'), (3.5, 'G')]),
    bar(1, 2, 5, 2, [2, 4], [(5, 'Dm')]),
    bar(2, 2, 7, 3, [6, 8], [(7, 'G')]),
  ],
  'notes': [
    note(1, 1, 1, 1, 'sun', hyphen: true),
    note(2, 1, 2, 0.3333333333333333, 'light'),
    note(2, 1, 2.3333, 0.6666666666666666, '', melisma: true),
    note(2, 1, 3, 2.5, 'rises.'),
    note(1, 2, 5.5, 0.5, 'moon', hyphen: true),
    note(1, 2, 6, 1, 'light'),
    note(2, 2, 7, 2, 'falls.'),
  ],
};

SongDocument convert(JsonMap json) {
  final bytes = encodeScore(json);
  return importSonglineScore(
    bytes,
    documentId: 'test-songline',
    provenance: provenanceFor(bytes),
  );
}

void main() {
  test('projects unrolled lyrics and chords and preserves score beats', () {
    final original = score();
    final song = convert(original);
    expect(
      song.body,
      '[C]\nsun[F/C]light rises.[G]\n\n[Dm]\nmoonlight [G]falls.',
    );
    final evidence = jsonMap(song.extra['songlineScoreImport']);
    expect(evidence['beatUnit'], 'quarterNote');
    expect(evidence['totalBeats'], 10);
    expect(evidence['bars'], original['bars']);
    expect(evidence['notes'], original['notes']);
    expect(evidence['betweenSyllableOnsetChordCount'], 3);
    expect(song.metadata, {'key': 'C', 'tempo': 90, 'timeSignature': '2/4'});
    expect(song.selectedRecording, isNull);
    expect(song.activeTimingTrackId, isNull);
    expect(song.timingTracks, isEmpty);
    expect(song.sources.single.timingTracks, isEmpty);
    expect(song.sources.single.candidate.recordingIds, isEmpty);
    expect(song.sources.single.candidate.durationSeconds, isNull);
  });

  test('rejects JSON-escaped unpaired surrogates in title and lyrics', () {
    final json = jsonEncode(score());
    final invalid = [
      (
        json.replaceFirst('"Invented score"', r'"Invented \uD800 score"'),
        'title',
      ),
      (json.replaceFirst('"sun"', r'"\uDC00sun"'), 'syllable'),
    ];
    for (final (raw, field) in invalid) {
      final bytes = utf8.encode(raw);
      expect(
        () => importSonglineScore(
          bytes,
          documentId: 'test-songline',
          provenance: provenanceFor(bytes),
        ),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            'Invalid Songline $field',
          ),
        ),
      );
    }
  });

  test('preserves paired supplementary characters through UTF-8 export', () {
    final original = score()..['title'] = 'Invented \u{1F31E} score';
    original['notes'][0]['lyric'] = 'sun\u{1F31E}';
    final bytes = encodeScore(original);
    final song = importSonglineScore(
      bytes,
      documentId: 'test-songline',
      provenance: provenanceFor(bytes, title: original['title'] as String),
    );
    final codec = ChordProCodec();
    final restored = codec.decode(utf8.decode(utf8.encode(codec.encode(song))));
    expect(restored.title, original['title']);
    expect(restored.body, song.body);
    expect(restored.body, contains('sun\u{1F31E}[F/C]light'));
    expect(restored.extra, song.extra);
  });

  test('round trips score plus pinned evidence through ChordPro', () {
    final original = score()
      ..['sourceSha256'] = 'untrusted'
      ..['raw'] = 'exclude this'
      ..['rightsStatement'] = 'untrusted';
    final song = convert(original);
    final provenance = provenanceFor(encodeScore(original));
    final codec = ChordProCodec();
    final recovered = codec.decode(codec.encode(song));
    expect(recovered.body, song.body);
    expect(recovered.extra, song.extra);
    expect(recovered.timingTracks, isEmpty);
    expect(recovered.sources.single.timingTracks, isEmpty);
    final source = recovered.sources.single;
    final evidence = jsonMap(source.extra['songlineScoreImport']);
    expect(source.candidate.url, provenance.url);
    expect(source.matchKind, MatchKind.unverified);
    expect(evidence['evidenceOrigin'], 'callerSupplied');
    expect(evidence['sourceSha256'], provenance.sourceSha256);
    expect(evidence['convertedSha256'], provenance.convertedSha256);
    expect(evidence['rightsStatement'], provenance.rightsStatement);
    expect(evidence['notices'], provenance.notices);
    expect(evidence.containsKey('raw'), isFalse);
  });

  test('saves, reopens and exports local score evidence', () async {
    sqfliteFfiInit();
    final directory = await Directory.systemTemp.createTemp('songline-import-');
    addTearDown(() => directory.delete(recursive: true));
    final path = '${directory.path}/library.sqlite';
    final song = convert(score());
    final repository = await LibraryRepository.open(
      path: path,
      factory: databaseFactoryFfi,
    );
    try {
      await repository.saveSong(song);
    } finally {
      await repository.close();
    }

    final reopened = await LibraryRepository.open(
      path: path,
      factory: databaseFactoryFfi,
    );
    addTearDown(reopened.close);
    final restored = await reopened.getSongWithEvidence(song.id);
    expect(restored, isNotNull);
    final codec = ChordProCodec();
    final exported = codec.decode(codec.encode(restored!));
    expect(exported.body, song.body);
    expect(
      exported.extra['songlineScoreImport'],
      song.extra['songlineScoreImport'],
    );
    expect(exported.sources.single.extra, song.sources.single.extra);
    expect(exported.timingTracks, isEmpty);
    expect(exported.activeTimingTrackId, isNull);
    expect(exported.selectedRecording, isNull);
  });

  test('rejects altered converted bytes even with the same identity', () {
    final trusted = provenanceFor(encodeScore(score()));
    final changed = score();
    changed['notes'][3]['lyric'] = 'changes.';
    expect(
      () => importSonglineScore(
        encodeScore(changed),
        documentId: 'test-songline',
        provenance: trusted,
      ),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          'Invalid Songline converted file hash',
        ),
      ),
    );
  });

  test('rejects an oversized converted file before hashing or decoding', () {
    final trusted = provenanceFor(encodeScore(score()));
    expect(
      () => importSonglineScore(
        Uint8List(4 * 1024 * 1024 + 1),
        documentId: 'test-songline',
        provenance: trusted,
      ),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          'Invalid Songline converted file size',
        ),
      ),
    );
  });

  test('rejects unsafe header separators in titles and artists', () {
    for (final (title, artist) in [
      ('Invented {score}', 'Example'),
      ('Invented score', 'Example {artist}'),
      ('Invented\u2028score', 'Example'),
      ('Invented score', 'Example\u2029artist'),
    ]) {
      final bytes = encodeScore(
        score()
          ..['title'] = title
          ..['artist'] = artist,
      );
      expect(
        () => importSonglineScore(
          bytes,
          documentId: 'test-songline',
          provenance: provenanceFor(bytes, title: title, artist: artist),
        ),
        throwsA(
          isA<FormatException>().having(
            (error) => error.message,
            'message',
            'Invalid Songline title or artist',
          ),
        ),
      );
    }
  });

  test('rejects an irregular change outside the pinned TXT-derived subset', () {
    final json = score();
    json['bars'][1]['chords'][1]['t'] = 3.75;
    expect(
      () => convert(json),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          'Invalid Songline TXT-derived chord chronology or spacing',
        ),
      ),
    );
  });

  test('rejects mismatched identity and malformed score data', () {
    final mutations = <void Function(JsonMap)>[
      (json) => json['format'] = 'sing-app/2',
      (json) => json['title'] = 'Different score',
      (json) => json['tempo'] = 'NaN',
      (json) => json['totalBeats'] = 11,
      (json) => json['bars'][1]['pass'] = 2,
      (json) => json['bars'][1]['beats'] = 4,
      (json) => json['bars'][1]['chords'][1]['name'] = 'D][E',
      (json) => json['notes'][0]['lyric'] = '{soc}',
      (json) => json['notes'][1]['t'] = 1.75,
      (json) => json['notes'][2]['midi'] = 128,
      (json) => json['notes'][2]['hyphen'] = true,
      (json) => json['notes'][3]['hyphen'] = true,
      (json) => json['notes'][6]['hyphen'] = true,
    ];
    for (final mutate in mutations) {
      final json = score();
      mutate(json);
      expect(() => convert(json), throwsFormatException);
    }
  });
}
