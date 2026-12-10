import 'dart:collection';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:singbook/providers/configurable_provider.dart';
import 'package:singbook/providers/core/service.dart';
import 'package:singbook/providers/extra/cdcat.dart';
import 'package:singbook/providers/provider.dart';
import 'package:singbook/providers/source_catalog.dart';
import 'package:singbook/providers/source_catalog_client.dart';

class _SpoofCdcat extends CdcatProvider {
  _SpoofCdcat(super.transport) : super(interval: Duration.zero);
}

class _CountingList extends ListBase<Object?> {
  _CountingList(this.child, this.counter);
  final Object? child;
  final List<int> counter;
  @override
  int get length => 20;
  @override
  set length(int value) => throw UnsupportedError('immutable fixture');
  @override
  Object? operator [](int index) {
    if (++counter[0] > 2500) throw StateError('traversal was not bounded');
    return child;
  }

  @override
  void operator []=(int index, Object? value) =>
      throw UnsupportedError('immutable fixture');
}

class _Ordinary implements LyricsProvider {
  @override
  final definition = const ProviderDefinition(
    id: 'ordinary',
    name: 'Ordinary',
    capabilities: {'catalog', 'lyrics'},
    enabledByDefault: true,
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
  }) async => SourceResult(candidate: candidate, body: 'A normal lyric line');
}

void main() {
  const selection = SongCandidate(
    providerId: 'cdcat',
    id: '42',
    title: 'Fixture song',
    artist: 'Fixture artist',
    album: 'Fixture album',
    durationSeconds: 180,
  );
  late ProviderTransport transport;
  late CdcatProvider provider;
  late SourceCatalogRuntime runtime;
  late SourceDiscoveryService service;
  late List<Uri> urls;
  late String composer;
  late bool extraSensitive;
  SourceCatalog catalog(int revision, {String status = 'active'}) =>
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
            'status': status,
            'revision': revision,
            'capabilities': ['catalog', 'metadata'],
            'enabledByDefault': true,
            'accessMode': 'publicApi',
            'website': 'https://cdcat.net/',
            'hosts': ['api.cdcat.net'],
          },
        ],
      });
  SourceDiscoveryService configured(LyricsProvider builtin) {
    final r = SourceCatalogRuntime(
      builtins: [builtin],
      createProvider: (e) => ConfigurableProvider(e, transport),
    )..apply(catalog(1));
    runtime = r;
    return SourceDiscoveryService(
      [builtin],
      catalogClient: SourceCatalogClient(
        runtime: r,
        transport: transport,
        loadBundled: () async => '',
        readCache: () async => null,
        writeCache: (_) async {},
      ),
    );
  }

  setUp(() {
    urls = [];
    composer = 'Fixture composer';
    extraSensitive = false;
    transport = ProviderTransport(
      hostInterval: Duration.zero,
      maxRetries: 0,
      client: MockClient((req) async {
        urls.add(req.url);
        return http.Response(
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
                  'artist': {'id': 8, 'name': composer},
                },
              ],
              if (extraSensitive) 'lyrics': 'excluded source document',
              if (extraSensitive) 'image_url': 'https://excluded.example/image',
            },
          }),
          200,
        );
      }),
    );
    provider = CdcatProvider(transport, interval: Duration.zero);
    service = configured(provider);
  });
  tearDown(() async => transport.close());

  test(
    'active wrapper issues bounded projection before final result exposure',
    () async {
      CdcatAcceptedCapability? proof;
      SourceResult? published;
      var resultBeforeProof = false;
      extraSensitive = true;
      final result = await service.discoverWithCdcatAcceptance(
        selection,
        enabledIds: {'cdcat'},
        onCdcatAcceptance: (value) => proof = value,
        onProgress: (check) {
          if (check.result != null) {
            if (proof == null) resultBeforeProof = true;
            published = check.result;
          }
        },
      );
      expect(resultBeforeProof, isFalse);
      expect(proof, isNotNull);
      expect(result, hasLength(1));
      expect(urls, hasLength(1));
      expect(proof!.sourceId, 'cdcat:42');
      expect(proof!.projectionJson, contains('Fixture composer'));
      expect(
        proof!.projectionJson,
        isNot(contains('excluded source document')),
      );
      expect(proof!.projectionJson, isNot(contains('excluded.example')));
      expect(proof!.appliesTo(service, selection, published!), isTrue);
      ((published!.candidate.metadata['cdcat'] as Map)['credits']
              as List)[1]['name'] =
          'Changed';
      expect(proof!.appliesTo(service, selection, published!), isFalse);
      expect(proof!.projectionJson, contains('Fixture composer'));
    },
  );

  test(
    'unsafe credit data, fake delegate and no catalog cannot mint proof',
    () async {
      composer = 'https://private.example/secret';
      var count = 0;
      await service.discoverWithCdcatAcceptance(
        selection,
        enabledIds: {'cdcat'},
        onCdcatAcceptance: (_) => count++,
      );
      expect(count, 0);
      composer = 'Fixture composer';
      final spoof = _SpoofCdcat(transport);
      final spoofService = configured(spoof);
      await spoofService.discoverWithCdcatAcceptance(
        selection,
        enabledIds: {'cdcat'},
        onCdcatAcceptance: (_) => count++,
      );
      expect(count, 0);
      final injected = SourceDiscoveryService([provider]);
      await injected.discoverWithCdcatAcceptance(
        selection,
        enabledIds: {'cdcat'},
        onCdcatAcceptance: (_) => count++,
      );
      expect(count, 0);
    },
  );

  test(
    'cyclic and repeatedly shared accepted graphs fail within budget',
    () async {
      CdcatAcceptedCapability? proof;
      final results = await service.discoverWithCdcatAcceptance(
        selection,
        enabledIds: {'cdcat'},
        onCdcatAcceptance: (value) => proof = value,
      );
      final result = results.single;
      expect(proof!.appliesTo(service, selection, result), isTrue);
      final envelope = result.extra['discoveryEvidence'] as Map;
      final accepted = envelope['acceptedPayloads'] as List;
      final original = Map<String, dynamic>.from(accepted.single as Map);

      final cycle = <Object?>[];
      cycle.add(cycle);
      accepted[0] = {...original, 'unexpected': cycle};
      expect(proof!.appliesTo(service, selection, result), isFalse);

      final counter = [0];
      Object? shared = 'fixture';
      for (var depth = 0; depth < 6; depth++) {
        shared = _CountingList(shared, counter);
      }
      accepted[0] = {...original, 'unexpected': shared};
      expect(proof!.appliesTo(service, selection, result), isFalse);
      expect(counter.single, lessThanOrEqualTo(2048));
    },
  );

  test(
    'catalog replacement and provider cancellation invalidate issued proof',
    () async {
      CdcatAcceptedCapability? proof;
      final token = CancellationToken();
      final result = await service.discoverWithCdcatAcceptance(
        selection,
        enabledIds: {'cdcat'},
        providerCancellation: {'cdcat': token},
        onCdcatAcceptance: (value) => proof = value,
      );
      expect(proof!.appliesTo(service, selection, result.single), isTrue);
      runtime.apply(catalog(2));
      expect(proof!.appliesTo(service, selection, result.single), isFalse);
      final fresh = configured(provider);
      CdcatAcceptedCapability? second;
      final newToken = CancellationToken();
      final newer = await fresh.discoverWithCdcatAcceptance(
        selection,
        enabledIds: {'cdcat'},
        providerCancellation: {'cdcat': newToken},
        onCdcatAcceptance: (value) => second = value,
      );
      expect(second!.appliesTo(fresh, selection, newer.single), isTrue);
      newToken.cancel();
      expect(second!.appliesTo(fresh, selection, newer.single), isFalse);
    },
  );

  test(
    'ordinary provider progress continues when capability is requested',
    () async {
      final ordinary = SourceDiscoveryService([_Ordinary()]);
      const song = SongCandidate(
        providerId: 'ordinary',
        id: 'one',
        title: 'Song',
        artist: 'Artist',
      );
      var progress = 0;
      var proofCount = 0;
      final found = await ordinary.discoverWithCdcatAcceptance(
        song,
        enabledIds: {'ordinary'},
        onProgress: (check) {
          if (check.result != null) progress++;
        },
        onCdcatAcceptance: (_) => proofCount++,
      );
      expect(found, hasLength(1));
      expect(progress, greaterThan(0));
      expect(proofCount, 0);
    },
  );
}
