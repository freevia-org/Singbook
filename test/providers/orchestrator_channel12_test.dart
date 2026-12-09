import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:singbook/providers/configurable_provider.dart';
import 'package:singbook/providers/core/core_providers.dart';
import 'package:singbook/providers/extra/extra_providers.dart';
import 'package:singbook/providers/provider.dart';
import 'package:singbook/providers/source_catalog.dart';
import 'package:singbook/providers/source_maintenance.dart';

void main() {
  test(
    'both v12 candidates remain disabled and offline registry matches',
    () async {
      var requests = 0;
      final transport = ProviderTransport(
        client: MockClient((_) async {
          requests++;
          throw StateError('offline');
        }),
      );
      addTearDown(transport.close);
      final text = File('config/source-catalog-v12.json').readAsStringSync();
      final root = jsonDecode(text) as Map;
      final rows = root['sources'] as List;
      final prior =
          jsonDecode(File('config/source-catalog-v11.json').readAsStringSync())
              as Map;
      expect(
        rows.take((prior['sources'] as List).length).toList(),
        prior['sources'],
      );
      expect(rows.length, (prior['sources'] as List).length + 2);
      expect(root['revision'], 27);
      for (final id in ['cdcat', 'orchestrator']) {
        final row = rows.cast<Map>().singleWhere((r) => r['id'] == id);
        expect(row['status'], 'disabled');
        expect(row['enabledByDefault'], false);
      }
      final row = rows.cast<Map>().singleWhere(
        (r) => r['id'] == 'orchestrator',
      );
      expect((row['probes'] as List).map((p) => (p as Map)['expectedTitle']), [
        'Todo Es Posible',
        'A Planet We Share As One',
      ]);
      expect(
        (row['probes'] as List).every(
          (p) => (p as Map)['expectedArtist'] == 'Shaka Lei Kaumaka',
        ),
        isTrue,
      );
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
      expect(
        runtime.providers.any(
          (p) =>
              p.definition.id == 'orchestrator' || p.definition.id == 'cdcat',
        ),
        false,
      );
      final report = await SourceMaintenanceHarness(
        providers: [...compiled, ...runtime.providers],
      ).run(catalog, offline: true);
      final sources = (report['sources'] as List).cast<Map>();
      expect(sources, hasLength(catalog.sources.length));
      expect(sources.where((r) => r['status'] == 'coverage_gap'), isEmpty);
      expect(
        sources.singleWhere((r) => r['id'] == 'orchestrator')['status'],
        'disabled',
      );
      expect(
        sources.singleWhere((r) => r['id'] == 'cdcat')['status'],
        'disabled',
      );
      expect(requests, 0);
    },
  );
  test('runtime without Orchestrator rejects v12 without mutation', () {
    final transport = ProviderTransport();
    addTearDown(transport.close);
    final compiled = [
      ...createCoreProviders(transport: transport),
      ...createExtraProviders(transport: transport),
    ].where((p) => p.definition.id != 'orchestrator').toList();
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
