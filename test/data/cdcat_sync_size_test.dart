import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:singbook/data/library_repository.dart';
import 'package:singbook/domain/chordpro.dart';
import 'package:singbook/domain/models.dart';
import 'package:singbook/sync/sync_protocol.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _key = 'cdcatReleaseTrackMetadata';
const _driveUploadLimit = maxSyncFileBytes - 8192;
const _candidate = SongCandidate(
  providerId: 'cdcat',
  id: 'release-42-track-1',
  title: 'Title',
  artist: 'Artist',
);
const _evidenceCandidate = SongCandidate(
  providerId: 'test',
  id: 'chart-1',
  title: 'Title',
  artist: 'Artist',
);

void main() {
  late LibraryRepository repo;
  final codec = ChordProCodec();
  final annotation = {
    'version': 1,
    'verification': 'unverified',
    'projectionJson': jsonEncode({'credit': 'é' * 1400}),
    'projectionSha256': '0' * 64,
  };
  final evidence = SourceResult(
    candidate: _evidenceCandidate,
    body: '[C]Evidence lyric',
    extra: {'retainedEvidence': 'x' * 3000},
  );
  // The compact annotated chart and the hydrated unannotated chart each
  // fit separately. Together the linked evidence and annotation overflow.
  final body = '[C]A lyric\n#${'é' * ((_driveUploadLimit - 6600) ~/ 2)}';

  setUpAll(sqfliteFfiInit);
  setUp(() async {
    repo = await LibraryRepository.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    await repo.beginDiscoverySession(
      candidateIdentity: _candidate.identity,
      generation: 1,
    );
  });
  tearDown(() => repo.close());

  Future<String?> stageEvidence() => repo.stageDiscoverySources(
    candidateIdentity: _candidate.identity,
    generation: 1,
    sources: [evidence],
  );

  Future<({SongDocument song, String contentHash, bool changed})> save({
    void Function(SongDocument)? onChartPrepared,
  }) => repo.saveChosenSongFast(
    SongDocument(
      id: 'cdcat-linked-size-test',
      title: _candidate.title,
      artist: _candidate.artist,
      body: body,
      selectedRecording: _candidate,
      extra: {_key: annotation, 'userNote': 'keep'},
    ),
    candidateIdentity: _candidate.identity,
    discoveryGeneration: 1,
    existingSongId: null,
    expectedExistingHash: null,
    onChartPrepared: onChartPrepared,
  );

  test(
    'evidence linked during Save can make the complete sync payload oversized',
    () async {
      await stageEvidence();
      SongDocument? preview;
      final saved = await save(onChartPrepared: (song) => preview = song);
      final id = saved.song.id;
      expect(saved.song.extra[_key], annotation);
      expect(preview!.extra[_key], annotation);
      expect(await repo.getSongEditHash(id), saved.contentHash);

      final local = (await repo.getSongRaw(id))!;
      final wire = (await repo.getSyncSongRaw(id))!;
      expect(wire.hash, await repo.getSongHash(id));
      expect(wire.hash, isNot(saved.contentHash));
      expect(utf8.encode(local.document).length, lessThan(_driveUploadLimit));
      expect(utf8.encode(wire.document).length, greaterThan(_driveUploadLimit));

      final compact = codec.decode(local.document);
      final hydrated = codec.decode(wire.document);
      final withoutAnnotation = hydrated.copyWith(
        extra: {...hydrated.extra}..remove(_key),
        revision: hydrated.revision,
        updatedAt: hydrated.updatedAt,
      );
      expect(
        utf8.encode(codec.encode(withoutAnnotation)).length,
        lessThan(_driveUploadLimit),
      );
      expect(compact.extra[_key], annotation);
      expect(hydrated.extra[_key], annotation);
      expect(hydrated.extra['userNote'], 'keep');
      expect(hydrated.body, body);
      expect(hydrated.sources.single.body, evidence.body);
      expect(hydrated.sources.single.extra, evidence.extra);
    },
  );

  test('later evidence does not strip already saved credits at sync', () async {
    final saved = await save();
    final id = saved.song.id;
    final before = (await repo.getSyncSongRaw(id))!;
    expect(utf8.encode(before.document).length, lessThan(_driveUploadLimit));
    expect(codec.decode(before.document).extra[_key], annotation);

    await stageEvidence();
    final after = (await repo.getSyncSongRaw(id))!;
    expect(after.hash, await repo.getSongHash(id));
    expect(after.hash, isNot(before.hash));
    expect(await repo.getSongEditHash(id), saved.contentHash);
    expect(utf8.encode(after.document).length, greaterThan(_driveUploadLimit));
    final hydrated = codec.decode(after.document);
    expect(hydrated.extra[_key], annotation);
    expect(hydrated.sources.single.extra, evidence.extra);
  });
}
