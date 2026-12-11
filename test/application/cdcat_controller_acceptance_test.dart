import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:singbook/application/app_controller.dart';
import 'package:singbook/data/library_repository.dart';
import 'package:singbook/providers/core/service.dart';
import 'package:singbook/providers/extra/cdcat.dart';
import 'package:singbook/providers/provider.dart';
import 'package:singbook/providers/source_catalog.dart';
import 'package:singbook/providers/source_catalog_client.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const selected = SongCandidate(
  providerId: 'cdcat',
  id: '42',
  title: 'Fixture song',
  artist: 'Fixture artist',
  album: 'Fixture album',
  durationSeconds: 180,
);
SourceCatalog catalog(int revision) => SourceCatalog.fromJson({
  'schemaVersion': 1,
  'extractionSchemaVersion': 1,
  'revision': revision,
  'publishedAt': '2026-12-10T00:00:00Z',
  'sources': [
    {
      'id': 'cdcat',
      'name': 'CDCat',
      'adapter': 'builtin',
      'status': 'active',
      'revision': revision,
      'capabilities': ['catalog', 'metadata'],
      'enabledByDefault': true,
      'accessMode': 'publicApi',
      'website': 'https://cdcat.net/',
      'hosts': ['api.cdcat.net'],
    },
  ],
});

SourceCatalog catalogWithDelayedProvider(int revision) =>
    SourceCatalog.fromJson({
      'schemaVersion': 1,
      'extractionSchemaVersion': 1,
      'revision': revision,
      'publishedAt': '2026-12-10T00:00:00Z',
      'sources': [
        {
          'id': 'cdcat',
          'name': 'CDCat',
          'adapter': 'builtin',
          'status': 'active',
          'revision': revision,
          'capabilities': ['catalog', 'metadata'],
          'enabledByDefault': true,
          'accessMode': 'publicApi',
          'website': 'https://cdcat.net/',
          'hosts': ['api.cdcat.net'],
        },
        {
          'id': 'delayed',
          'name': 'Delayed fixture',
          'adapter': 'builtin',
          'status': 'active',
          'revision': revision,
          'capabilities': ['catalog'],
          'enabledByDefault': true,
          'accessMode': 'publicApi',
          'website': 'https://github.com/',
          'hosts': ['api.github.com'],
        },
      ],
    });

class DelayedEmptyProvider implements LyricsProvider {
  final entered = Completer<void>();
  final release = Completer<void>();

  @override
  final definition = const ProviderDefinition(
    id: 'delayed',
    name: 'Delayed fixture',
    capabilities: {'catalog'},
  );

  @override
  Future<List<SongCandidate>> search(
    String query, {
    CancellationToken? cancel,
  }) async {
    if (!entered.isCompleted) entered.complete();
    await release.future;
    cancel?.throwIfCancelled();
    return [];
  }

  @override
  Future<SourceResult> resolve(
    SongCandidate candidate, {
    CancellationToken? cancel,
  }) async => throw StateError('search returned no candidates');
}

class OverrideDiscovery extends SourceDiscoveryService {
  OverrideDiscovery(super.providers);
  int calls = 0;
  @override
  Future<List<SourceResult>> discover(
    SongCandidate selection, {
    Set<String>? enabledIds,
    void Function(ProviderCheck)? onProgress,
    CancellationToken? cancel,
    Map<String, CancellationToken> providerCancellation = const {},
    Duration alternativeTimeout = const Duration(seconds: 30),
  }) async {
    calls++;
    return [];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late LibraryRepository repo;
  late ProviderTransport transport;
  late CdcatProvider provider;
  late SourceCatalogRuntime runtime;
  late SourceDiscoveryService service;
  late AppController app;
  setUp(() async {
    repo = await LibraryRepository.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    transport = ProviderTransport(
      hostInterval: Duration.zero,
      maxRetries: 0,
      client: MockClient(
        (req) async => http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'id': 42,
              'title': 'Fixture song',
              'album_id': 9,
              'duration': 180,
              'album': {'title': 'Fixture album'},
              'credits': [
                {
                  'role': 'artist',
                  'artist': {'id': 7, 'name': 'Fixture artist'},
                },
                {
                  'role': 'composer',
                  'artist': {'id': 8, 'name': 'Fixture composer'},
                },
              ],
            },
          }),
          200,
        ),
      ),
    );
    provider = CdcatProvider(transport, interval: Duration.zero);
    runtime = SourceCatalogRuntime(
      builtins: [provider],
      createProvider: (_) => throw StateError('unexpected'),
    )..apply(catalog(1));
    final client = SourceCatalogClient(
      runtime: runtime,
      transport: transport,
      loadBundled: () async => '',
      readCache: () async => null,
      writeCache: (_) async {},
    );
    service = SourceDiscoveryService([provider]);
    app = AppController(repository: repo, discovery: service);
    await app.initialize();
    service.catalogClient = client;
    app.settings = {
      ...app.settings,
      'providers': {'cdcat': true},
    };
  });
  tearDown(() async {
    app.dispose();
    await transport.close();
    await repo.close();
  });
  test(
    'only accepted exact result yields immutable projection; mutation fails closed',
    () async {
      await app.selectCandidate(selected);
      final proof = app.captureCdcatAcceptance();
      expect(proof, isNotNull);
      expect(proof!.sourceId, 'cdcat:42');
      expect(proof.projectionJson, contains('Fixture composer'));
      final result = app.results.singleWhere(
        (r) => r.candidate.providerId == 'cdcat',
      );
      ((result.candidate.metadata['cdcat'] as Map)['credits']
              as List)[1]['name'] =
          'Changed';
      expect(app.captureCdcatAcceptance(), isNull);
      expect(proof.projectionJson, contains('Fixture composer'));
    },
  );
  test(
    'real CDCat acceptance is withheld until another provider settles',
    () async {
      final delayed = DelayedEmptyProvider();
      final delayedRuntime = SourceCatalogRuntime(
        builtins: [provider, delayed],
        createProvider: (_) => throw StateError('unexpected'),
      )..apply(catalogWithDelayedProvider(2));
      final delayedClient = SourceCatalogClient(
        runtime: delayedRuntime,
        transport: transport,
        loadBundled: () async => '',
        readCache: () async => null,
        writeCache: (_) async {},
      );
      service = SourceDiscoveryService(
        [provider, delayed],
        providerTimeout: const Duration(seconds: 5),
      )..catalogClient = delayedClient;
      app.dispose();
      app = AppController(repository: repo, discovery: service);
      await app.initialize();
      app.settings = {
        ...app.settings,
        'providers': {'cdcat': true, 'delayed': true},
      };

      final cdcatVisible = Completer<void>();
      void observe() {
        if (!cdcatVisible.isCompleted &&
            app.results.any((r) => r.candidate.providerId == 'cdcat')) {
          cdcatVisible.complete();
        }
      }

      app.addListener(observe);
      try {
        final discovery = app.selectCandidate(selected);
        await delayed.entered.future;
        await cdcatVisible.future;

        expect(app.discovering, isTrue);
        expect(app.captureCdcatAcceptance(), isNull);

        delayed.release.complete();
        await discovery;

        expect(app.discovering, isFalse);
        expect(app.captureCdcatAcceptance(), isNotNull);
        expect(app.captureCdcatAcceptance()!.sourceId, 'cdcat:42');
      } finally {
        app.removeListener(observe);
        if (!delayed.release.isCompleted) delayed.release.complete();
      }
    },
  );
  test('cancel, disable and catalog replacement revoke capture', () async {
    await app.selectCandidate(selected);
    expect(app.captureCdcatAcceptance(), isNotNull);
    app.cancelDiscovery();
    expect(app.captureCdcatAcceptance(), isNull);
    await app.selectCandidate(selected);
    expect(app.captureCdcatAcceptance(), isNotNull);
    await app.setProviderEnabled('cdcat', false);
    expect(app.captureCdcatAcceptance(), isNull);
    await app.setProviderEnabled('cdcat', true);
    await app.selectCandidate(selected);
    expect(app.captureCdcatAcceptance(), isNotNull);
    runtime.apply(catalog(2));
    expect(app.captureCdcatAcceptance(), isNull);
  });
  test(
    'cached result alone and injected override cannot mint acceptance',
    () async {
      await app.selectCandidate(selected);
      final cached = app.results.singleWhere(
        (r) => r.candidate.providerId == 'cdcat',
      );
      final override = OverrideDiscovery([provider]);
      final other = AppController(repository: repo, discovery: override);
      await other.initialize();
      other.settings = {
        ...other.settings,
        'providers': {'cdcat': true},
      };
      await other.selectCandidate(selected, cachedResults: [cached]);
      expect(override.calls, 1);
      expect(other.captureCdcatAcceptance(), isNull);
      other.dispose();
    },
  );
  test('pending response cannot mint capture after cancellation', () async {
    final entered = Completer<void>();
    final response = Completer<http.Response>();
    final gatedTransport = ProviderTransport(
      hostInterval: Duration.zero,
      maxRetries: 0,
      client: MockClient((_) {
        if (!entered.isCompleted) entered.complete();
        return response.future;
      }),
    );
    final gatedProvider = CdcatProvider(
      gatedTransport,
      interval: Duration.zero,
    );
    final gatedRuntime = SourceCatalogRuntime(
      builtins: [gatedProvider],
      createProvider: (_) => throw StateError('unexpected'),
    )..apply(catalog(1));
    final gatedService = SourceDiscoveryService([gatedProvider]);
    final other = AppController(repository: repo, discovery: gatedService);
    await other.initialize();
    gatedService.catalogClient = SourceCatalogClient(
      runtime: gatedRuntime,
      transport: gatedTransport,
      loadBundled: () async => '',
      readCache: () async => null,
      writeCache: (_) async {},
    );
    other.settings = {
      ...other.settings,
      'providers': {'cdcat': true},
    };
    final pending = other.selectCandidate(selected);
    await entered.future;
    expect(other.captureCdcatAcceptance(), isNull);
    other.cancelDiscovery();
    response.complete(
      http.Response(
        jsonEncode({
          'success': true,
          'data': {
            'id': 42,
            'title': 'Fixture song',
            'album_id': 9,
            'duration': 180,
            'album': {'title': 'Fixture album'},
            'credits': [
              {
                'role': 'artist',
                'artist': {'id': 7, 'name': 'Fixture artist'},
              },
            ],
          },
        }),
        200,
      ),
    );
    await pending;
    expect(other.captureCdcatAcceptance(), isNull);
    other.dispose();
    await gatedTransport.close();
  });
  test(
    'withdrawn result revokes proof even if an old result is restored',
    () async {
      await app.selectCandidate(selected);
      final old = app.results.singleWhere(
        (r) => r.candidate.providerId == 'cdcat',
      );
      expect(app.captureCdcatAcceptance(), isNotNull);
      app.results = [
        SourceResult(
          candidate: old.candidate,
          body: '',
          matchKind: MatchKind.rejected,
        ),
      ];
      expect(app.captureCdcatAcceptance(), isNull);
      app.results = [old];
      expect(app.captureCdcatAcceptance(), isNull);
    },
  );
  test('new selection retires prior acceptance', () async {
    await app.selectCandidate(selected);
    expect(app.captureCdcatAcceptance(), isNotNull);
    await app.selectCandidate(
      const SongCandidate(
        providerId: 'other',
        id: 'x',
        title: 'Other',
        artist: 'Other',
      ),
    );
    expect(app.captureCdcatAcceptance(), isNull);
  });
}
