import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:singbook/application/app_controller.dart';
import 'package:singbook/data/library_repository.dart';
import 'package:singbook/domain/models.dart';
import 'package:singbook/providers/core/service.dart';
import 'package:singbook/providers/provider.dart';
import 'package:singbook/providers/source_catalog.dart';
import 'package:singbook/providers/source_catalog_client.dart';

class _Catalog implements LyricsProvider {
  _Catalog(this.id);
  final String id;
  @override
  ProviderDefinition get definition =>
      ProviderDefinition(id: id, name: id, capabilities: {'catalog', 'lyrics'});
  @override
  Future<List<SongCandidate>> search(
    String query, {
    CancellationToken? cancel,
  }) async => [];
  @override
  Future<SourceResult> resolve(
    SongCandidate song, {
    CancellationToken? cancel,
  }) async => SourceResult(candidate: song, body: 'Original words');
}

String _catalog(int revision, {bool retired = false}) => jsonEncode({
  'schemaVersion': 1,
  'extractionSchemaVersion': 1,
  'revision': revision,
  'publishedAt': '2026-10-15T00:00:00Z',
  'sources': [
    for (final id in ['genius', 'other'])
      {
        'id': id,
        'name': id,
        'adapter': 'builtin',
        'status': retired && id == 'genius' ? 'retired' : 'active',
        'revision': revision,
        'capabilities': ['catalog', 'lyrics'],
        'enabledByDefault': true,
        'accessMode': 'public',
        'website': 'https://music.example.org/',
        'hosts': <String>[],
      },
  ],
});

void main() {
  sqfliteFfiInit();
  tearDown(() => AppController.remoteSourceCatalogOverride = null);

  test(
    'Apple builds keep the bundled catalog and never download one',
    () async {
      AppController.remoteSourceCatalogOverride = false;
      final repo = await LibraryRepository.open(
        path: inMemoryDatabasePath,
        factory: databaseFactoryFfi,
      );
      addTearDown(repo.close);
      var requests = 0;
      final transport = ProviderTransport(
        client: MockClient((_) async {
          requests++;
          return http.Response(_catalog(2, retired: true), 200);
        }),
      );
      addTearDown(transport.close);
      final genius = _Catalog('genius'), other = _Catalog('other');
      final client = SourceCatalogClient(
        runtime: SourceCatalogRuntime(
          builtins: [genius, other],
          createProvider: (_) => throw StateError('unused'),
        ),
        transport: transport,
        loadBundled: () async => _catalog(1),
        readCache: () async => null,
        writeCache: (_) async {},
      );
      final app = AppController(
        repository: repo,
        discovery: SourceDiscoveryService([
          genius,
          other,
        ], catalogClient: client),
      );
      addTearDown(app.dispose);
      expect(app.remoteSourceCatalog, isFalse);
      await app.initialize();
      expect(await app.refreshSources(), isFalse);
      await Future<void>.delayed(Duration.zero);
      expect(requests, 0);
      expect(client.runtime.catalog!.revision, 1);
      expect(app.providers.map((p) => p.id), containsAll(['genius', 'other']));
    },
  );
}
