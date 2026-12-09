import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:singbook/providers/configurable_provider.dart';
import 'package:singbook/providers/core/core_providers.dart';
import 'package:singbook/providers/extra/extra_providers.dart';
import 'package:singbook/providers/provider.dart';
import 'package:singbook/providers/source_catalog.dart';
import 'package:singbook/providers/source_catalog_client.dart';
import 'package:singbook/providers/source_maintenance.dart';

void main() {
  test(
    'candidate channel preserves prior rows and gates CDCat offline',
    () async {
      var requests = 0;
      final transport = ProviderTransport(
        client: MockClient((_) async {
          requests++;
          throw StateError('offline');
        }),
      );
      addTearDown(transport.close);
      final previous =
          jsonDecode(File('config/source-catalog-v11.json').readAsStringSync())
              as Map;
      final text = File('config/source-catalog-v12.json').readAsStringSync();
      final next = jsonDecode(text) as Map;
      final rows = next['sources'] as List;
      expect(
        rows.take((previous['sources'] as List).length).toList(),
        previous['sources'],
      );
      expect(
        rows
            .skip((previous['sources'] as List).length)
            .map((r) => (r as Map)['id'])
            .toSet(),
        {'cdcat', 'orchestrator'},
      );
      expect(next['revision'], greaterThan(previous['revision'] as int));
      final row = rows.cast<Map>().singleWhere((r) => r['id'] == 'cdcat');
      expect(row['id'], 'cdcat');
      expect(row['status'], 'disabled');
      expect(row['enabledByDefault'], false);
      expect((row['probes'] as List).map((p) => (p as Map)['id']), [
        '1855',
        '3098',
        'search-3098',
      ]);
      expect(
        SourceCatalogClient.bundledAsset,
        'config/source-catalog-v12.json',
      );
      expect(SourceCatalogClient.cacheKey, 'sourceCatalog:v12');
      expect(SourceCatalogClient.channel11CacheKey, 'sourceCatalog:v11');
      final compiled = [
        ...createCoreProviders(transport: transport),
        ...createExtraProviders(transport: transport),
      ];
      final catalog = SourceCatalog.parse(text);
      expect(
        catalog.sources
            .where((s) => s.adapter == 'builtin')
            .map((s) => s.id)
            .toSet(),
        compiled.map((p) => p.definition.id).toSet(),
      );
      final runtime = SourceCatalogRuntime(
        builtins: compiled,
        createProvider: (e) => ConfigurableProvider(e, transport),
      )..apply(catalog);
      expect(runtime.providers.any((p) => p.definition.id == 'cdcat'), false);
      final report = await SourceMaintenanceHarness(
        providers: [...compiled, ...runtime.providers],
      ).run(catalog, offline: true);
      final reports = (report['sources'] as List).cast<Map>();
      expect(reports, hasLength(catalog.sources.length));
      expect(reports.where((r) => r['status'] == 'coverage_gap'), isEmpty);
      expect(
        reports.singleWhere((r) => r['id'] == 'cdcat')['status'],
        'disabled',
      );
      expect(requests, 0);
    },
  );
  test('v11 runtime rejects unknown v12 native ID without mutation', () {
    final transport = ProviderTransport();
    addTearDown(transport.close);
    final compiled =
        [
              ...createCoreProviders(transport: transport),
              ...createExtraProviders(transport: transport),
            ]
            .where((p) => !{'cdcat', 'orchestrator'}.contains(p.definition.id))
            .toList();
    final runtime = SourceCatalogRuntime(
      builtins: compiled,
      createProvider: (e) => ConfigurableProvider(e, transport),
    );
    runtime.apply(
      SourceCatalog.parse(
        File('config/source-catalog-v11.json').readAsStringSync(),
      ),
    );
    final before = runtime.providers.map((p) => p.definition.id).toList();
    expect(
      () => runtime.apply(
        SourceCatalog.parse(
          File('config/source-catalog-v12.json').readAsStringSync(),
        ),
      ),
      throwsA(anything),
    );
    expect(runtime.providers.map((p) => p.definition.id).toList(), before);
  });
}
