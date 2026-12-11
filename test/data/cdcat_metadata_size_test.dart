import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:singbook/data/library_repository.dart';
import 'package:singbook/domain/chordpro.dart';
import 'package:singbook/domain/models.dart';
import 'package:singbook/sync/sync_protocol.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _key = 'cdcatReleaseTrackMetadata';
const _candidate = SongCandidate(
  providerId: 'cdcat',
  id: '42',
  title: 'Title',
  artist: 'Artist',
);

void main() {
  late LibraryRepository repo;
  final codec = ChordProCodec();
  final date = DateTime.utc(2026, 12, 10);
  final annotation = {
    'version': 1,
    'verification': 'unverified',
    'projectionJson': jsonEncode({'credit': 'é' * 1800}),
    'projectionSha256': '0' * 64,
  };

  setUpAll(sqfliteFfiInit);
  setUp(() async {
    repo = await LibraryRepository.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
  });
  tearDown(() => repo.close());

  SongDocument chart({String body = '[C]A lyric', JsonMap extra = const {}}) =>
      SongDocument(
        id: 'cdcat-size-test',
        title: _candidate.title,
        artist: _candidate.artist,
        body: body,
        selectedRecording: _candidate,
        createdAt: date,
        updatedAt: date,
        extra: {'userNote': 'keep', ...extra},
      );

  Future<void> expectSavedWithoutCredits(
    SongDocument stored,
    String body,
  ) async {
    expect(stored.extra.containsKey(_key), isFalse);
    expect(stored.extra['userNote'], 'keep');
    final reopened = (await repo.getPlayableSong(stored.id))!;
    expect(reopened.body, body);
    expect(reopened.extra.containsKey(_key), isFalse);
    expect(reopened.extra['userNote'], 'keep');
  }

  test(
    'legacy chosen insertion drops credits at the local extension limit',
    () async {
      final padding = 'a' * (ChordProCodec.maxDecoded - 1024);
      final baseline = chart(extra: {'padding': padding});
      final annotated = chart(extra: {'padding': padding, _key: annotation});
      expect(codec.encode(baseline), isNotEmpty);
      expect(
        () => codec.encode(annotated),
        throwsA(isA<ChordProSizeException>()),
      );

      final saved = await repo.saveChosenSong(annotated);
      await expectSavedWithoutCredits(saved, baseline.body);
      expect(saved.extra['padding'], padding);
    },
  );

  test(
    'legacy replacement checks the size after carrying the prior chart extra',
    () async {
      const uploadLimit = maxSyncFileBytes - 8192;
      final priorNote = 'a' * 700;
      final prior = await repo.saveChosenSong(
        chart(extra: {'priorNote': priorNote}),
      );
      final body = '[D]New chart\n#${'é' * ((uploadLimit - 6000) ~/ 2)}';
      final incoming = chart(body: body, extra: {_key: annotation});
      expect(utf8.encode(codec.encode(incoming)).length, lessThan(uploadLimit));

      final saved = await repo.saveChosenSong(incoming);
      expect(saved.id, prior.id);
      expect(saved.revision, prior.revision + 1);
      expect(saved.extra['priorNote'], priorNote);
      await expectSavedWithoutCredits(saved, incoming.body);
    },
  );

  test(
    'fast chosen save drops credits when they cross the UTF-8 upload limit',
    () async {
      const uploadLimit = maxSyncFileBytes - 8192;
      // Two UTF-8 bytes per character ensure a UTF-16 length check would miss
      // the overflow. A comment keeps the lyric hash independent of padding.
      final body = '[C]A lyric\n#${'é' * ((uploadLimit - 1800) ~/ 2)}';
      final annotated = chart(body: body, extra: {_key: annotation});
      final baseline = codec.encode(chart(body: body));
      final annotatedDocument = codec.encode(annotated);
      expect(utf8.encode(baseline).length, lessThan(uploadLimit));
      expect(annotatedDocument.length, lessThan(uploadLimit));
      expect(utf8.encode(annotatedDocument).length, greaterThan(uploadLimit));

      final saved = await repo.saveChosenSongFast(
        annotated,
        candidateIdentity: _candidate.identity,
        discoveryGeneration: 1,
        existingSongId: null,
        expectedExistingHash: null,
      );
      await expectSavedWithoutCredits(saved.song, body);
      final wire = (await repo.getSyncSongRaw(saved.song.id))!.document;
      expect(utf8.encode(wire).length, lessThanOrEqualTo(uploadLimit));
    },
  );

  test('legacy chosen save retains credits when the chart fits', () async {
    final saved = await repo.saveChosenSong(chart(extra: {_key: annotation}));
    final reopened = (await repo.getPlayableSong(saved.id))!;
    expect(saved.extra[_key], annotation);
    expect(reopened.extra[_key], annotation);
  });

  test(
    'an oversized chart still throws when credits cannot make it fit',
    () async {
      final annotated = chart(
        extra: {'padding': 'a' * ChordProCodec.maxDecoded, _key: annotation},
      );
      await expectLater(
        repo.saveChosenSong(annotated),
        throwsA(isA<ChordProSizeException>()),
      );
      expect(await repo.getPlayableSong(annotated.id), isNull);
    },
  );
}
