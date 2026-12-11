import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:singbook/l10n/generated/app_localizations.dart';
import 'package:singbook/ui/library_actions.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:singbook/application/app_controller.dart';
import 'package:singbook/data/library_repository.dart';
import 'package:singbook/domain/models.dart' show SongDocument;
import 'package:singbook/providers/core/service.dart';
import 'package:singbook/providers/extra/cdcat.dart';
import 'package:singbook/providers/provider.dart';
import 'package:singbook/providers/source_catalog.dart';
import 'package:singbook/providers/source_catalog_client.dart';
import 'package:singbook/ui/app_controller_adapter.dart';
import 'package:singbook/ui/verse_ui_state.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const selection = SongCandidate(
  providerId: 'fixture',
  id: 'song',
  title: 'Lantern Map',
  artist: 'June Harbor',
  album: 'Paper Moons',
  durationSeconds: 214,
);

class FixtureProvider implements LyricsProvider {
  @override
  final definition = const ProviderDefinition(
    id: 'fixture',
    name: 'Fixture',
    capabilities: {'catalog', 'lyrics'},
  );
  @override
  Future<List<SongCandidate>> search(
    String query, {
    CancellationToken? cancel,
  }) async => [selection];
  @override
  Future<SourceResult> resolve(
    SongCandidate candidate, {
    CancellationToken? cancel,
  }) async => const SourceResult(
    candidate: selection,
    body:
        'Paper boats drift across the lake\nLanterns light the evening sky\nWe follow all the quiet roads\nUntil the morning birds arrive',
  );
}

class _InfoController extends VerseUiController {
  @override
  SongInfoData? songInfo(String id) => const SongInfoData(
    title: 'Song',
    artist: 'Artist',
    linkedEvidenceOmitted: true,
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  test(
    'catalog-wrapped CDCat controller save retains scoped credits not other edition',
    () async {
      final directory = await Directory.systemTemp.createTemp('cdcat-e2e-');
      final path = '${directory.path}/library.sqlite';
      final requests = <Uri>[];
      final transport = ProviderTransport(
        hostInterval: Duration.zero,
        maxRetries: 0,
        client: MockClient((req) async {
          requests.add(req.url);
          if (req.url.host != 'api.cdcat.net') {
            throw StateError('unexpected host');
          }
          final isSearch = req.url.path == '/v1/search';
          final id = isSearch ? 0 : int.parse(req.url.pathSegments.last);
          if (!isSearch && id != 42 && id != 43) {
            throw StateError('unexpected track');
          }
          final data = isSearch
              ? {
                  'results': [
                    {'type': 'track', 'id': 42, 'title': 'Lantern Map'},
                    {'type': 'track', 'id': 43, 'title': 'Lantern Map'},
                  ],
                }
              : {
                  'id': id,
                  'title': 'Lantern Map',
                  'album_id': id == 42 ? 9 : 10,
                  'duration': id == 42 ? 214 : 300,
                  'album': {
                    'title': id == 42 ? 'Paper Moons' : 'Other Edition',
                  },
                  'lyrics': 'EXCLUDED_LYRICS_SENTINEL',
                  'image_url': 'https://excluded.example/art',
                  'credits': [
                    {
                      'role': 'artist',
                      'artist': {'id': 8, 'name': 'June Harbor'},
                    },
                    {
                      'role': 'composer',
                      'artist': {
                        'id': 9,
                        'name': id == 42 ? 'J. Composer' : 'Different Composer',
                      },
                    },
                  ],
                };
          return http.Response(
            jsonEncode({'success': true, 'data': data}),
            200,
          );
        }),
      );
      final fixture = FixtureProvider();
      final cdcat = CdcatProvider(transport, interval: Duration.zero);
      final runtime = SourceCatalogRuntime(
        builtins: [fixture, cdcat],
        createProvider: (_) => throw StateError('unexpected adapter'),
      );
      runtime.apply(
        SourceCatalog.fromJson({
          'schemaVersion': 1,
          'extractionSchemaVersion': 1,
          'revision': 1,
          'publishedAt': '2026-12-10T00:00:00Z',
          'sources': [
            for (final (id, name, capabilities) in [
              ('fixture', 'Fixture', ['catalog', 'lyrics']),
              ('cdcat', 'CDCat', ['catalog', 'metadata']),
            ])
              {
                'id': id,
                'name': name,
                'adapter': 'builtin',
                'status': 'active',
                'revision': 1,
                'enabledByDefault': true,
                'accessMode': 'publicApi',
                'website': 'https://example.org/',
                'hosts': <String>[],
                'capabilities': capabilities,
              },
          ],
        }),
      );
      final client = SourceCatalogClient(
        runtime: runtime,
        transport: transport,
        loadBundled: () async => '',
        readCache: () async => null,
        writeCache: (_) async {},
      );
      var repo = await LibraryRepository.open(
        path: path,
        factory: databaseFactoryFfi,
      );
      var app = AppController(
        repository: repo,
        discovery: SourceDiscoveryService([fixture, cdcat]),
      );
      AppControllerAdapter? ui;
      try {
        await app.initialize();
        app.discovery.catalogClient = client;
        app.settings = {
          ...app.settings,
          'catalog': 'fixture',
          'providers': {'fixture': true, 'cdcat': true},
        };
        expect(
          runtime.providers.singleWhere((p) => p.definition.id == 'cdcat'),
          isA<ConfiguredBuiltinProvider>(),
        );
        await app.search('Lantern Map');
        expect(
          app.suggestions
              .where((s) => s.providerId == 'cdcat')
              .map((s) => s.id)
              .toSet(),
          {'42', '43'},
        );
        await app.selectCandidate(
          app.suggestions.singleWhere(
            (s) => s.providerId == 'cdcat' && s.id == '42',
          ),
        );
        final source = app.results.singleWhere(
          (s) => s.candidate.providerId == 'cdcat',
        );
        expect(source.candidate.id, '42');
        expect(source.matchKind, isNot(MatchKind.sameRecording));
        final saved = await app.saveResult();
        final id = saved.id;
        app.dispose();
        await repo.close();
        repo = await LibraryRepository.open(
          path: path,
          factory: databaseFactoryFfi,
        );
        final reopened = (await repo.getSongWithEvidence(id))!;
        final persisted = reopened.sources.singleWhere(
          (s) => s.candidate.providerId == 'cdcat',
        );
        expect(persisted.candidate.id, '42');
        expect(persisted.matchKind, isNot(MatchKind.sameRecording));
        expect(persisted.candidate.recordingIds, isEmpty);
        expect(persisted.body, isEmpty);
        expect(
          jsonEncode(persisted.toJson()),
          isNot(contains('EXCLUDED_LYRICS_SENTINEL')),
        );
        expect(
          jsonEncode(persisted.toJson()),
          isNot(contains('excluded.example')),
        );
        app = AppController(
          repository: repo,
          discovery: SourceDiscoveryService([fixture, cdcat]),
        );
        await app.initialize();
        app.discovery.catalogClient = client;
        ui = AppControllerAdapter(app);
        final info = (await ui.loadSongInfo(id))!;
        expect(info.linkedEvidenceOmitted, isTrue);
        final track = info.sources.singleWhere((s) => s.isCdcat);
        expect(track.cdcatTrackId, '42');
        expect(track.cdcatMetadataUnverified, isTrue);
        expect(track.cdcatCredits.any((credit) => credit.name == 'J. Composer'), isTrue);
        final earlier = ui.loadSongInfo(id);
        final later = ui.loadSongInfo(id);
        expect(await earlier, isNull);
        expect(await later, isNotNull);
        final stale = ui.loadSongInfo(id);
        expect(await ui.loadSongInfo('missing'), isNull);
        expect(await stale, isNull);
        final beforeDelete = ui.loadSongInfo(id);
        final savedProjection = app.songs;
        app.songs = [];
        expect(await beforeDelete, isNull);
        app.songs = savedProjection;
        final navigatedLoad = ui.loadSongInfo(id);
        ui.setTab(VerseTab.songs);
        expect(await navigatedLoad, isNull);
        // A write outside the controller's cache must fail closed.
        await repo.saveSong(reopened.copyWith(title: 'Newer database title'));
        expect(await ui.loadSongInfo(id), isNull);
        final disposedLoad = ui.loadSongInfo(id);
        ui.dispose();
        ui = null;
        expect(await disposedLoad, isNull);
        expect(requests.every((u) => u.host == 'api.cdcat.net'), isTrue);
      } finally {
        ui?.dispose();
        app.dispose();
        await repo.close();
        await transport.close();
        await directory.delete(recursive: true);
      }
    },
  );
  test(
    'linked generations are omitted without presenting history as current',
    () async {
      final repo = await LibraryRepository.open(
        path: inMemoryDatabasePath,
        factory: databaseFactoryFfi,
      );
      const candidate = SongCandidate(
        providerId: 'cdcat',
        id: '42',
        title: 'Song',
        artist: 'Artist',
        url: 'https://api.cdcat.net/v1/tracks/42',
        metadata: {
          'identityScope': 'releaseTrack',
          'cdcat': {
            'trackId': '42',
            'credits': [
              {'role': 'composer', 'name': 'Old Composer'},
            ],
          },
        },
      );
      SourceResult version(
        String composer, {
        MatchKind kind = MatchKind.unverified,
      }) {
        final c = SongCandidate(
          providerId: candidate.providerId,
          id: candidate.id,
          title: candidate.title,
          artist: candidate.artist,
          url: candidate.url,
          metadata: {
            'identityScope': 'releaseTrack',
            'cdcat': {
              'trackId': '42',
              'credits': [
                {'role': 'composer', 'name': composer},
              ],
            },
          },
        );
        return SourceResult(
          candidate: c,
          body: '',
          matchKind: kind,
          extra: {
            'rights': {
              'source': 'cdcat',
              'sourceId': '42',
              'sourceUrl': c.url,
              'license': 'CC BY-SA 4.0',
              'licenseUrl': 'https://creativecommons.org/licenses/by-sa/4.0/',
            },
          },
        );
      }

      Future<void> stage(int generation, SourceResult source) async {
        await repo.beginDiscoverySession(
          candidateIdentity: candidate.identity,
          generation: generation,
        );
        await repo.stageDiscoverySources(
          candidateIdentity: candidate.identity,
          generation: generation,
          sources: [source],
        );
      }

      final old = version('Old Composer');
      await stage(1, old);
      var receipt = await repo.saveChosenSongFast(
        SongDocument(
          id: 'history',
          title: 'Song',
          artist: 'Artist',
          body: 'Words',
          selectedRecording: candidate,
          sources: [old],
          extra: {'selectedSourceId': old.id},
        ),
        candidateIdentity: candidate.identity,
        discoveryGeneration: 1,
        existingSongId: null,
        expectedExistingHash: null,
      );
      await stage(2, version('New Composer'));
      receipt = await repo.saveChosenSongFast(
        receipt.song,
        candidateIdentity: candidate.identity,
        discoveryGeneration: 2,
        existingSongId: receipt.song.id,
        existingSnapshot: receipt.song,
        expectedExistingHash: receipt.contentHash,
      );
      var app = AppController(
        repository: repo,
        discovery: SourceDiscoveryService([]),
      );
      await app.initialize();
      var ui = AppControllerAdapter(app);
      final info = await ui.loadSongInfo('history');
      expect(info, isNotNull);
      expect(info!.linkedEvidenceOmitted, isTrue);
      expect(info.sources.where((s) => s.isCdcat), isEmpty);
      final full = (await repo.getSongWithEvidence('history'))!;
      expect(jsonEncode(full.toJson()), contains('Old Composer'));
      ui.dispose();
      app.dispose();
      await stage(3, version('Rejected Composer', kind: MatchKind.rejected));
      await repo.saveChosenSongFast(
        receipt.song,
        candidateIdentity: candidate.identity,
        discoveryGeneration: 3,
        existingSongId: receipt.song.id,
        existingSnapshot: receipt.song,
        expectedExistingHash: receipt.contentHash,
      );
      app = AppController(
        repository: repo,
        discovery: SourceDiscoveryService([]),
      );
      await app.initialize();
      ui = AppControllerAdapter(app);
      final rejected = await ui.loadSongInfo('history');
      expect(rejected, isNotNull);
      expect(rejected!.linkedEvidenceOmitted, isTrue);
      expect(rejected.sources.where((s) => s.isCdcat), isEmpty);
      expect(
        jsonEncode((await repo.getSongWithEvidence('history'))!.toJson()),
        contains('Old Composer'),
      );
      ui.dispose();
      app.dispose();
      await repo.close();
    },
  );
  testWidgets('song info explains that linked source evidence is omitted', (
    tester,
  ) async {
    final controller = _InfoController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showSongInfo(context, controller, 'id'),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('song-info-evidence-omitted')),
      findsOneWidget,
    );
    expect(
      find.text('Additional saved source evidence is not shown here.'),
      findsOneWidget,
    );
  });
  test(
    'evidence-only change after snapshot suppresses stale omission state',
    () async {
      final repo = await LibraryRepository.open(
        path: inMemoryDatabasePath,
        factory: databaseFactoryFfi,
      );
      const candidate = SongCandidate(
        providerId: 'fixture',
        id: 'one',
        title: 'Song',
        artist: 'Artist',
      );
      const initial = SourceResult(candidate: candidate, body: 'Initial');
      await repo.beginDiscoverySession(
        candidateIdentity: candidate.identity,
        generation: 1,
      );
      await repo.stageDiscoverySources(
        candidateIdentity: candidate.identity,
        generation: 1,
        sources: [initial],
      );
      await repo.saveChosenSongFast(
        SongDocument(
          id: 'race',
          title: 'Song',
          artist: 'Artist',
          body: 'Words',
          selectedRecording: candidate,
          extra: {'selectedSourceId': candidate.identity},
        ),
        candidateIdentity: candidate.identity,
        discoveryGeneration: 1,
        existingSongId: null,
        expectedExistingHash: null,
      );
      final app = AppController(
        repository: repo,
        discovery: SourceDiscoveryService([]),
      );
      await app.initialize();
      final editBefore = await repo.getSongEditHash('race');
      final hashBefore = await repo.getSongHash('race');
      var mutated = false;
      final ui = AppControllerAdapter(
        app,
        songInfoAfterSnapshot: () async {
          if (mutated) return;
          mutated = true;
          await repo.stageDiscoverySources(
            candidateIdentity: candidate.identity,
            generation: 1,
            sources: [
              const SourceResult(
                candidate: candidate,
                body: 'Changed evidence',
              ),
            ],
          );
        },
      );
      expect(await ui.loadSongInfo('race'), isNull);
      expect(await repo.getSongEditHash('race'), editBefore);
      expect(await repo.getSongHash('race'), isNot(hashBefore));
      final fresh = await ui.loadSongInfo('race');
      expect(fresh, isNotNull);
      expect(fresh!.linkedEvidenceOmitted, isTrue);
      ui.dispose();
      app.dispose();
      await repo.close();
    },
  );
}
