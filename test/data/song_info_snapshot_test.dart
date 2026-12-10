import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:singbook/data/library_repository.dart';
import 'package:singbook/domain/models.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late Directory dir;
  late LibraryRepository repo;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('song-info-snapshot-');
    repo = await LibraryRepository.open(
      path: '${dir.path}/library.db',
      factory: databaseFactoryFfi,
    );
  });
  tearDown(() async {
    await repo.close();
    await dir.delete(recursive: true);
  });
  const track = SongCandidate(
    providerId: 'cdcat',
    id: '42',
    title: 'Title',
    artist: 'Artist',
  );
  const other = SongCandidate(
    providerId: 'other',
    id: '5',
    title: 'Title',
    artist: 'Artist',
  );
  SourceResult source(
    SongCandidate c,
    String text, {
    MatchKind kind = MatchKind.sameSong,
  }) => SourceResult(candidate: c, body: text, matchKind: kind);

  test('manual document preserves its own sources and atomic hashes', () async {
    await repo.saveSong(
      SongDocument(
        id: 'manual',
        title: 'Title',
        artist: 'Artist',
        body: 'chart',
        sources: [source(track, 'direct'), source(other, 'other')],
      ),
    );
    final snapshot = (await repo.getSongInfoSnapshot('manual'))!;
    expect(snapshot.song.sources.map((s) => s.body), ['direct', 'other']);
    expect(snapshot.linkedEvidenceOmitted, isFalse);
    expect(snapshot.contentHash, await repo.getSongHash('manual'));
    expect(snapshot.editHash, await repo.getSongEditHash('manual'));
    expect(await repo.getSongInfoSnapshot('missing'), isNull);
  });

  test(
    'linked discovery generations and rejected sources are not promoted to current',
    () async {
      final first = source(track, 'original');
      await repo.beginDiscoverySession(
        candidateIdentity: track.identity,
        generation: 1,
      );
      await repo.stageDiscoverySources(
        candidateIdentity: track.identity,
        generation: 1,
        sources: [first, source(other, 'other')],
      );
      final saved = await repo.saveChosenSongFast(
        SongDocument(
          id: 'linked',
          title: 'Title',
          artist: 'Artist',
          body: 'chart',
          selectedRecording: track,
          sources: [first],
          extra: {'selectedSourceId': track.identity},
        ),
        candidateIdentity: track.identity,
        discoveryGeneration: 1,
        existingSongId: null,
        expectedExistingHash: null,
      );
      final before = (await repo.getSongInfoSnapshot(saved.song.id))!;
      expect(before.song.sources, isEmpty);
      expect(before.linkedEvidenceOmitted, isTrue);
      expect(before.contentHash, await repo.getSongHash(saved.song.id));
      expect(before.editHash, await repo.getSongEditHash(saved.song.id));
      await repo.beginDiscoverySession(
        candidateIdentity: track.identity,
        generation: 2,
      );
      await repo.stageDiscoverySources(
        candidateIdentity: track.identity,
        generation: 2,
        sources: [
          source(track, 'replacement'),
          source(other, 'rejected', kind: MatchKind.rejected),
        ],
      );
      final after = (await repo.getSongInfoSnapshot(saved.song.id))!;
      expect(after.song.sources, isEmpty);
      expect(after.linkedEvidenceOmitted, isTrue);
      expect(after.contentHash, await repo.getSongHash(saved.song.id));
      expect(after.editHash, await repo.getSongEditHash(saved.song.id));
      final retained = (await repo.getSongWithEvidence(saved.song.id))!;
      expect(retained.sources.any((s) => s.body == 'original'), isTrue);
    },
  );
}
