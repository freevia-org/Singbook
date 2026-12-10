import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:singbook/application/app_controller.dart';
import 'package:singbook/data/library_repository.dart';
import 'package:singbook/providers/configurable_provider.dart';
import 'package:singbook/providers/core/core_providers.dart';
import 'package:singbook/providers/extra/extra_providers.dart';
import 'package:singbook/providers/extra/openopus.dart';
import 'package:singbook/providers/provider.dart';
import 'package:singbook/providers/source_catalog.dart';
import 'package:singbook/providers/source_catalog_client.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  test(
    'injected no-client controller retains its separate direct capability',
    () async {
      var requests = 0;
      final transport = ProviderTransport(
        hostInterval: Duration.zero,
        maxRetries: 0,
        client: MockClient((req) async {
          requests++;
          expect(req.url.host, 'api.openopus.org');
          return http.Response(
            jsonEncode({
              'status': {'success': 'true'},
              'results': [
                {
                  'composer': {'id': '129', 'complete_name': 'Robert Schumann'},
                  'work': {
                    'id': '15076',
                    'title': 'Fixture fantasy',
                    'subtitle': '',
                  },
                },
              ],
            }),
            200,
          );
        }),
      );
      final provider = OpenOpusProvider(transport, interval: Duration.zero);
      final discovery = SourceDiscoveryService([provider]);
      final app = AppController(discovery: discovery);
      app.settings = {
        'providers': {'openopus': true},
        'catalog': 'openopus',
      };
      try {
        expect(discovery.catalogClient, isNull);
        expect(app.providerEnabled('openopus'), isTrue);
        expect(await app.searchOpenOpusWorks('Fixture fantasy'), hasLength(1));
        expect(requests, 1);
      } finally {
        app.dispose();
        await transport.close();
      }
    },
  );

  for (final (catalogKind, savedEnabled) in [
    ('failed', false),
    ('failed', true),
    ('v11', true),
    ('disabled', true),
    ('active', true),
  ]) {
    test('catalog=$catalogKind with saved enabled=$savedEnabled', () async {
      var catalogAttempts = 0;
      var opusSearches = 0;
      final transport = ProviderTransport(
        hostInterval: Duration.zero,
        maxRetries: 0,
        client: MockClient((req) async {
          if (req.url.host == 'api.openopus.org') {
            opusSearches++;
            return http.Response(
              jsonEncode({
                'status': {'success': 'true'},
                'results': [
                  {
                    'composer': {
                      'id': '129',
                      'complete_name': 'Robert Schumann',
                    },
                    'work': {
                      'id': '15076',
                      'title': 'Fixture fantasy',
                      'subtitle': '',
                    },
                  },
                ],
              }),
              200,
            );
          }
          catalogAttempts++;
          return http.Response('', 503);
        }),
      );
      final repo = await LibraryRepository.open(
        path: inMemoryDatabasePath,
        factory: databaseFactoryFfi,
      );
      if (savedEnabled) {
        await repo.setSetting('app', {
          'catalog': 'openopus',
          'providers': {'openopus': true},
        });
      }
      final builtins = [
        ...createCoreProviders(transport: transport),
        ...createExtraProviders(transport: transport),
        OpenOpusProvider(transport, interval: Duration.zero),
      ];
      final runtime = SourceCatalogRuntime(
        builtins: builtins,
        createProvider: (entry) => ConfigurableProvider(entry, transport),
      );
      final base =
          jsonDecode(
                await File('config/source-catalog-v11.json').readAsString(),
              )
              as Map<String, dynamic>;
      if (catalogKind == 'disabled' || catalogKind == 'active') {
        base['revision'] = (base['revision'] as int) + 1;
        (base['sources'] as List).add({
          'id': 'openopus',
          'name': 'Open Opus',
          'adapter': 'builtin',
          'status': catalogKind,
          'revision': 1,
          'enabledByDefault': false,
          'accessMode': 'publicApi',
          'website': 'https://openopus.org/',
          'hosts': ['api.openopus.org'],
          'capabilities': ['catalog', 'metadata'],
        });
      }
      final client = SourceCatalogClient(
        runtime: runtime,
        transport: transport,
        loadBundled: () async => catalogKind == 'failed'
            ? throw const FormatException('unavailable')
            : jsonEncode(base),
        readCache: () async => null,
        writeCache: (_) async =>
            throw StateError('must not save invalid catalog'),
      );
      final app = AppController(
        repository: repo,
        discovery: SourceDiscoveryService(builtins, catalogClient: client),
      );
      try {
        await app.initialize();
        await app.refreshSources(silent: true);
        expect(runtime.catalog == null, catalogKind == 'failed');
        expect(client.lastErrorCode, isNotNull);
        expect(
          runtime.providers.any((p) => p.definition.id == 'openopus'),
          catalogKind == 'failed' || catalogKind == 'active',
        );
        final canSearch = savedEnabled && catalogKind == 'active';
        expect(app.providerEnabled('openopus'), canSearch);
        expect(app.searchCatalogs.any((p) => p.id == 'openopus'), canSearch);
        if (canSearch) {
          expect(app.searchCatalogId, 'openopus');
          expect(
            await app.searchOpenOpusWorks('Fixture fantasy'),
            hasLength(1),
          );
          expect(opusSearches, 1);
          await expectLater(
            app.discovery.search('Fixture fantasy', providerId: 'openopus'),
            throwsA(isA<ProviderException>()),
          );
          await expectLater(
            app.discovery.searchAcrossCatalogs(
              'Fixture fantasy',
              primaryProviderId: 'openopus',
              enabledIds: {'openopus'},
            ),
            throwsA(isA<ProviderException>()),
          );
          expect(opusSearches, 1);
        } else {
          await expectLater(
            app.searchOpenOpusWorks('Fixture fantasy'),
            throwsA(isA<ProviderException>()),
          );
          expect(opusSearches, 0);
          if (catalogKind == 'failed' && savedEnabled) {
            // Generic service search is separate from the dedicated work API.
            await expectLater(
              app.discovery.search('Fixture fantasy', providerId: 'openopus'),
              throwsA(isA<ProviderException>()),
            );
            expect(opusSearches, 0);
          }
        }
        if (savedEnabled) {
          final persisted = await repo.getSetting('app') as Map;
          expect((persisted['providers'] as Map)['openopus'], true);
        }
        expect(catalogAttempts, greaterThan(0));
      } finally {
        app.dispose();
        await transport.close();
        await repo.close();
      }
    });
  }
}
