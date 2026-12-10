import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:singbook/application/app_controller.dart';
import 'package:singbook/data/library_repository.dart';
import 'package:singbook/domain/models.dart';
import 'package:singbook/providers/core/service.dart';
import 'package:singbook/providers/provider.dart';

class _Provider implements LyricsProvider {
  int resolutions = 0;
  @override
  final definition = const ProviderDefinition(
    id: 'catalog',
    name: 'Catalog',
    capabilities: {'catalog', 'lyrics'},
  );
  @override
  Future<List<SongCandidate>> search(
    String query, {
    CancellationToken? cancel,
  }) async => [];
  @override
  Future<SourceResult> resolve(
    SongCandidate candidate, {
    CancellationToken? cancel,
  }) async {
    resolutions++;
    return SourceResult(
      candidate: candidate,
      body: 'Synthetic lyrics\nSecond line',
      matchKind: MatchKind.sameSong,
    );
  }
}

void main() {
  sqfliteFfiInit();
  late LibraryRepository repo;
  late AppController app;
  late _Provider provider;
  const work = SongCandidate(
    providerId: 'openopus',
    id: '15076',
    title: 'Fantasy',
    artist: '',
  );
  const song = SongCandidate(
    providerId: 'catalog',
    id: '1',
    title: 'Song',
    artist: 'Artist',
  );
  setUp(() async {
    repo = await LibraryRepository.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    provider = _Provider();
    app = AppController(
      repository: repo,
      discovery: SourceDiscoveryService([provider]),
    );
    await app.initialize();
  });
  tearDown(() async {
    app.dispose();
    await repo.close();
  });
  Future<void> expectNoWorkStage() async {
    final rows = await repo.database.query(
      'discovery_sessions',
      where: 'candidate_identity = ?',
      whereArgs: ['openopus:15076'],
    );
    expect(rows, isEmpty);
  }

  test(
    'composition selection rejects forged cached recording before discovery or save',
    () async {
      const cached = SourceResult(
        candidate: song,
        body: '[C]Foreign lyric',
        matchKind: MatchKind.sameRecording,
      );
      await expectLater(
        app.selectCandidate(work, cachedResults: [cached]),
        throwsA(
          isA<ProviderException>().having(
            (e) => e.code,
            'code',
            'invalid_selection',
          ),
        ),
      );
      expect(provider.resolutions, 0);
      expect(app.selection, isNull);
      expect(app.results, isEmpty);
      expect(app.combined, isNull);
      expect(app.discovering, false);
      await expectNoWorkStage();
      await expectLater(app.saveResult(), throwsA(anything));
      expect(await repo.listSongs(), isEmpty);
    },
  );
  test('composition refusal preserves existing normal song state', () async {
    await app.selectCandidate(song);
    await app.flushCombine();
    expect(provider.resolutions, 1);
    final oldSources = List<SourceResult>.of(app.results);
    final oldCombined = app.combined;
    await expectLater(
      app.selectCandidate(work),
      throwsA(isA<ProviderException>()),
    );
    expect(app.selection?.identity, song.identity);
    expect(app.results, oldSources);
    expect(app.combined, same(oldCombined));
    expect(provider.resolutions, 1);
    final saved = await app.saveResult();
    expect(saved.title, 'Song');
    expect(saved.body, contains('Synthetic lyrics'));
  });
  test(
    'saved composition reference cannot enter compare or stage cached sources',
    () async {
      const cached = SourceResult(
        candidate: song,
        body: '[C]Foreign lyric',
        matchKind: MatchKind.sameRecording,
      );
      await repo.saveSong(
        SongDocument(
          id: 'saved',
          title: 'Fantasy',
          artist: '',
          body: '[C]Foreign lyric',
          selectedRecording: work,
          sources: [cached],
          extra: {'combinedSelection': 'openopus:15076'},
        ),
      );
      await expectLater(
        app.compareSavedSong('saved', expectedReference: work),
        throwsA(
          isA<ProviderException>().having(
            (e) => e.code,
            'code',
            'invalid_selection',
          ),
        ),
      );
      expect(provider.resolutions, 0);
      expect(app.selection, isNull);
      expect(app.results, isEmpty);
      expect(app.combined, isNull);
      await expectNoWorkStage();
      expect((await repo.listSongs()).single.id, 'saved');
    },
  );
  test(
    'saved composition with a foreign expected reference is rejected',
    () async {
      await repo.saveSong(
        SongDocument(
          id: 'saved-work',
          title: 'Fantasy',
          artist: '',
          body: '[C]Foreign lyric',
          selectedRecording: work,
          sources: const [
            SourceResult(candidate: song, body: '[C]Foreign lyric'),
          ],
          extra: {'combinedSelection': 'openopus:15076'},
        ),
      );
      await app.compareSavedSong('saved-work', expectedReference: song);
      expect(app.errorCode, 'invalid_local_data');
      expect(provider.resolutions, 0);
      expect(app.selection, isNull);
      expect(app.results, isEmpty);
      expect(app.combined, isNull);
      await expectNoWorkStage();
      expect((await repo.listSongs()).single.id, 'saved-work');
    },
  );
  test(
    'recording rejects cached composition before discovery and staging',
    () async {
      const opus = SourceResult(
        candidate: work,
        body: '',
        metadata: {'composer': 'Composer'},
      );
      await expectLater(
        app.selectCandidate(song, cachedResults: [opus]),
        throwsA(
          isA<ProviderException>().having(
            (e) => e.code,
            'code',
            'invalid_selection',
          ),
        ),
      );
      expect(provider.resolutions, 0);
      expect(app.selection, isNull);
      expect(app.results, isEmpty);
      expect(await repo.database.query('discovery_sessions'), isEmpty);
      await expectLater(app.saveResult(), throwsA(anything));
      expect(await repo.listSongs(), isEmpty);
    },
  );
  test(
    'saved recording with composition provenance fails closed without data loss',
    () async {
      const opus = SourceResult(
        candidate: work,
        body: '',
        metadata: {'composer': 'Composer'},
      );
      final stored = SongDocument(
        id: 'mixed',
        title: 'Song',
        artist: 'Artist',
        body: 'Old lyric',
        selectedRecording: song,
        sources: const [opus],
        extra: {'combinedSelection': 'catalog:1'},
      );
      await repo.saveSong(stored);
      await app.compareSavedSong('mixed', expectedReference: song);
      expect(app.errorCode, 'invalid_local_data');
      expect(provider.resolutions, 0);
      expect(app.selection, isNull);
      expect(app.results, isEmpty);
      expect(app.combined, isNull);
      expect(await repo.database.query('discovery_sessions'), isEmpty);
      await expectLater(app.saveResult(), throwsA(anything));
      final reopened = (await repo.listSongs()).single;
      expect(reopened.body, 'Old lyric');
      expect(reopened.sources.single.candidate.identity, work.identity);
    },
  );
  test(
    'save rejects a known composition injected after a recording selection',
    () async {
      await app.selectCandidate(song);
      await app.flushCombine();
      app.results = [
        ...app.results,
        const SourceResult(candidate: work, body: ''),
      ];
      await expectLater(app.saveResult(), throwsA(isA<StateError>()));
      expect(await repo.listSongs(), isEmpty);
    },
  );
}
