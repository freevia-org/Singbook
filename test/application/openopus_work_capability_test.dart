import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:singbook/application/app_controller.dart';
import 'package:singbook/data/library_repository.dart';
import 'package:singbook/providers/core/service.dart';
import 'package:singbook/providers/extra/openopus.dart';
import 'package:singbook/providers/provider.dart';

class _SpoofProvider implements LyricsProvider {
  @override
  final definition = const ProviderDefinition(
    id: 'openopus',
    name: 'Fake',
    capabilities: {'catalog', 'metadata'},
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
  }) async => throw StateError('must not run');
}

void main() {
  sqfliteFfiInit();
  late LibraryRepository repo;
  late ProviderTransport transport;
  late OpenOpusProvider provider;
  late AppController app;
  late List<Uri> urls;
  late Completer<http.Response>? gate;
  final composer = {'id': '129', 'complete_name': 'Robert Schumann'};
  final work = {
    'id': '15076',
    'title': 'Fantasy',
    'subtitle': '',
    'genre': 'Keyboard',
  };
  setUp(() async {
    repo = await LibraryRepository.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    urls = [];
    gate = null;
    transport = ProviderTransport(
      hostInterval: Duration.zero,
      maxRetries: 0,
      client: MockClient((req) async {
        urls.add(req.url);
        if (gate != null) return gate!.future;
        final data = req.url.path.startsWith('/omnisearch/')
            ? {
                'status': {'success': 'true'},
                'results': [
                  {'composer': composer, 'work': work},
                ],
              }
            : {
                'status': {'success': 'true'},
                'composer': composer,
                'work': work,
              };
        return http.Response(jsonEncode(data), 200);
      }),
    );
    provider = OpenOpusProvider(transport, interval: Duration.zero);
    app = AppController(
      repository: repo,
      discovery: SourceDiscoveryService([provider]),
    );
    await app.initialize();
    app.settings = {
      ...app.settings,
      'providers': {'openopus': true},
    };
  });
  tearDown(() async {
    app.dispose();
    await transport.close();
    await repo.close();
  });
  test(
    'choice is single-use, issuer-bound, immutable and stays outside recording flows',
    () async {
      final choices = await app.searchOpenOpusWorks('Fantasy');
      expect(choices, hasLength(1));
      expect(() => choices.clear(), throwsUnsupportedError);
      final choice = choices.single;
      expect(choice.composer, 'Robert Schumann');
      final other = AppController(
        repository: repo,
        discovery: SourceDiscoveryService([provider]),
      );
      await other.initialize();
      other.settings = {
        ...other.settings,
        'providers': {'openopus': true},
      };
      try {
        await expectLater(
          other.resolveOpenOpusWork(choice),
          throwsA(
            isA<ProviderException>().having(
              (e) => e.code,
              'code',
              'invalid_selection',
            ),
          ),
        );
      } finally {
        other.dispose();
      }
      final detail = await app.resolveOpenOpusWork(choice);
      expect(detail.id, '15076');
      expect(detail.composer, 'Robert Schumann');
      expect(
        detail.sourceUrl,
        'https://api.openopus.org/work/detail/15076.json',
      );
      await expectLater(
        app.resolveOpenOpusWork(choice),
        throwsA(
          isA<ProviderException>().having(
            (e) => e.code,
            'code',
            'invalid_selection',
          ),
        ),
      );
      expect(app.selection, isNull);
      expect(app.results, isEmpty);
      expect(app.combined, isNull);
      expect(await repo.database.query('discovery_sessions'), isEmpty);
      expect(await repo.listSongs(), isEmpty);
      await expectLater(app.saveResult(), throwsA(anything));
    },
  );
  test('new query or explicit cancel invalidates old choices', () async {
    final old = (await app.searchOpenOpusWorks('Fantasy')).single;
    await app.searchOpenOpusWorks('Other');
    await expectLater(
      app.resolveOpenOpusWork(old),
      throwsA(isA<ProviderException>()),
    );
    final current = (await app.searchOpenOpusWorks('Again')).single;
    app.cancelOpenOpusWork();
    await expectLater(
      app.resolveOpenOpusWork(current),
      throwsA(isA<ProviderException>()),
    );
  });
  test('ordinary recording search invalidates issued work choices', () async {
    final old = (await app.searchOpenOpusWorks('Fantasy')).single;
    await app.search('');
    await expectLater(
      app.resolveOpenOpusWork(old),
      throwsA(
        isA<ProviderException>().having(
          (e) => e.code,
          'code',
          'invalid_selection',
        ),
      ),
    );
  });
  test('disable invalidates choices before resolving', () async {
    final choice = (await app.searchOpenOpusWorks('Fantasy')).single;
    await app.setProviderEnabled('openopus', false);
    final count = urls.length;
    await expectLater(
      app.resolveOpenOpusWork(choice),
      throwsA(isA<ProviderException>()),
    );
    expect(urls.length, count);
    await app.setProviderEnabled('openopus', true);
    await expectLater(
      app.resolveOpenOpusWork(choice),
      throwsA(
        isA<ProviderException>().having(
          (e) => e.code,
          'code',
          'invalid_selection',
        ),
      ),
    );
  });
  test(
    'explicit cancellation interrupts in-flight details and consumes choice',
    () async {
      final choice = (await app.searchOpenOpusWorks('Fantasy')).single;
      gate = Completer<http.Response>();
      final previous = urls.length;
      final pending = app.resolveOpenOpusWork(choice);
      final cancelled = expectLater(pending, throwsA(isA<ProviderException>()));
      while (urls.length == previous) {
        await Future<void>.delayed(Duration.zero);
      }
      app.cancelOpenOpusWork();
      gate!.complete(
        http.Response(
          jsonEncode({
            'status': {'success': 'true'},
            'composer': composer,
            'work': work,
          }),
          200,
        ),
      );
      await cancelled;
      await expectLater(
        app.resolveOpenOpusWork(choice),
        throwsA(isA<ProviderException>()),
      );
      expect(app.selection, isNull);
    },
  );
  test(
    'disabling during in-flight search cancels and ignores late result',
    () async {
      gate = Completer<http.Response>();
      final pending = app.searchOpenOpusWorks('Fantasy');
      final cancelled = expectLater(pending, throwsA(isA<ProviderException>()));
      while (urls.isEmpty) {
        await Future<void>.delayed(Duration.zero);
      }
      final disabled = app.setProviderEnabled('openopus', false);
      gate!.complete(
        http.Response(
          jsonEncode({
            'status': {'success': 'true'},
            'results': [
              {'composer': composer, 'work': work},
            ],
          }),
          200,
        ),
      );
      await disabled;
      await cancelled;
    },
  );
  test('provider with spoofed ID cannot issue choices', () async {
    final other = AppController(
      repository: repo,
      discovery: SourceDiscoveryService([_SpoofProvider()]),
    );
    await other.initialize();
    try {
      await expectLater(
        other.searchOpenOpusWorks('Fantasy'),
        throwsA(
          isA<ProviderException>().having(
            (e) => e.code,
            'code',
            'not_configured',
          ),
        ),
      );
    } finally {
      other.dispose();
    }
  });
}
