import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:singbook/application/app_controller.dart';
import 'package:singbook/data/library_repository.dart';
import 'package:singbook/l10n/generated/app_localizations.dart';
import 'package:singbook/providers/core/service.dart';
import 'package:singbook/providers/extra/openopus.dart';
import 'package:singbook/providers/provider.dart';
import 'package:singbook/providers/source_catalog.dart';
import 'package:singbook/providers/source_catalog_client.dart';
import 'package:singbook/ui/app_controller_adapter.dart';
import 'package:singbook/ui/home/home_screen.dart';
import 'package:singbook/ui/verse_ui_state.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  testWidgets('catalog-wrapped Open Opus search and tap stays read-only', (
    tester,
  ) async {
    sqfliteFfiInit();
    final repo = (await tester.runAsync(
      () => LibraryRepository.open(
        path: inMemoryDatabasePath,
        factory: databaseFactoryFfi,
      ),
    ))!;
    final requests = <Uri>[];
    final composer = {'id': '129', 'complete_name': 'Robert Schumann'};
    final work = {
      'id': '15076',
      'title': 'Fantasy in C major, op. 17',
      'subtitle': '',
      'genre': 'Keyboard',
    };
    final transport = ProviderTransport(
      hostInterval: Duration.zero,
      maxRetries: 0,
      client: MockClient((request) async {
        requests.add(request.url);
        final body = request.url.path.startsWith('/omnisearch/')
            ? {
                'status': {'success': 'true'},
                'results': [
                  {'composer': composer, 'work': work},
                ],
              }
            : request.url.path == '/work/detail/15076.json'
            ? {
                'status': {'success': 'true'},
                'composer': composer,
                'work': work,
              }
            : throw StateError(
                'Unexpected fixture request: ${request.url.path}',
              );
        return http.Response(jsonEncode(body), 200);
      }),
    );
    final provider = OpenOpusProvider(transport, interval: Duration.zero);
    final runtime = SourceCatalogRuntime(
      builtins: [provider],
      createProvider: (_) => throw StateError('unexpected adapter'),
    );
    runtime.apply(
      SourceCatalog.fromJson({
        'schemaVersion': 1,
        'extractionSchemaVersion': 1,
        'revision': 1,
        'publishedAt': '2026-12-10T00:00:00Z',
        'sources': [
          {
            'id': 'openopus',
            'name': 'Open Opus',
            'adapter': 'builtin',
            'status': 'active',
            'revision': 1,
            'capabilities': ['catalog', 'metadata'],
            'enabledByDefault': true,
            'accessMode': 'publicApi',
            'website': 'https://openopus.org/',
            'hosts': <String>[],
          },
        ],
      }),
    );
    expect(runtime.providers.single, isA<ConfiguredBuiltinProvider>());
    final client = SourceCatalogClient(
      runtime: runtime,
      transport: transport,
      loadBundled: () async => '',
      readCache: () async => null,
      writeCache: (_) async {},
    );
    final app = AppController(
      repository: repo,
      discovery: SourceDiscoveryService([provider]),
    );
    await tester.runAsync(() => app.initialize());
    app.discovery.catalogClient = client;
    app.settings = {
      ...app.settings,
      'catalog': 'openopus',
      'providers': {'openopus': true},
    };
    final ui = AppControllerAdapter(app);
    addTearDown(() async {
      ui.dispose();
      app.dispose();
      await transport.close();
      await repo.close();
    });
    ui.setHomeListMode(HomeListMode.online);
    ui.setQuery('Fantasy in C major');
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: AnimatedBuilder(
            animation: ui,
            builder: (_, _) => VerseHomeScreen(controller: ui, state: ui.state),
          ),
        ),
      ),
    );
    await tester.runAsync(() => ui.submitSearch());
    await tester.pumpAndSettle();
    expect(requests, hasLength(1));
    expect(find.text('Fantasy in C major, op. 17'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.text('Fantasy in C major, op. 17'));
      await tester.pump();
    });
    await tester.pumpAndSettle();
    expect(requests, hasLength(2));
    expect(requests.last.path, '/work/detail/15076.json');
    expect(find.text('Robert Schumann'), findsOneWidget);
    expect(find.text('Composition details only.'), findsOneWidget);
    expect(find.text('Save'), findsNothing);
    expect(ui.state.comparison, isNull);
    expect(app.selection, isNull);
    expect(app.results, isEmpty);
    expect(app.combined, isNull);
    expect(
      await tester.runAsync(() => repo.database.query('discovery_sessions')),
      isEmpty,
    );
    await ui.saveSelectedVersion();
    expect(await tester.runAsync(() => repo.listSongs()), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
