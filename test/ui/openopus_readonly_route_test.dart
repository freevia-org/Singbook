import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:singbook/application/app_controller.dart';
import 'package:singbook/data/library_repository.dart';
import 'package:singbook/providers/core/service.dart';
import 'package:singbook/providers/extra/openopus.dart';
import 'package:singbook/providers/provider.dart';
import 'package:singbook/providers/source_catalog.dart';
import 'package:singbook/providers/source_catalog_client.dart';
import 'package:singbook/ui/app_controller_adapter.dart';
import 'package:singbook/ui/verse_ui_state.dart';
import 'package:singbook/ui/home/home_screen.dart';
import 'package:singbook/ui/verse_app.dart';
import 'package:singbook/l10n/generated/app_localizations.dart';

class _RecordingProvider implements LyricsProvider {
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
  }) async => SourceResult(
    candidate: candidate,
    body: 'Old recording lyric',
    matchKind: MatchKind.sameSong,
  );
}

void main() {
  sqfliteFfiInit();
  late LibraryRepository repo;
  late ProviderTransport transport;
  late AppController app;
  late AppControllerAdapter ui;
  late List<Uri> urls;
  late Completer<http.Response>? gate;
  late bool failDetail;
  late bool disposed;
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
    failDetail = false;
    disposed = false;
    transport = ProviderTransport(
      hostInterval: Duration.zero,
      maxRetries: 0,
      client: MockClient((req) async {
        urls.add(req.url);
        if (gate != null) return gate!.future;
        if (failDetail && req.url.path.startsWith('/work/detail/')) {
          failDetail = false;
          return http.Response('', 404);
        }
        return http.Response(
          jsonEncode(
            req.url.path.startsWith('/omnisearch/')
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
                  },
          ),
          200,
        );
      }),
    );
    final provider = OpenOpusProvider(transport, interval: Duration.zero);
    app = AppController(
      repository: repo,
      discovery: SourceDiscoveryService([provider, _RecordingProvider()]),
    );
    await app.initialize();
    app.settings = {
      ...app.settings,
      'catalog': 'openopus',
      'providers': {'openopus': true},
    };
    ui = AppControllerAdapter(app);
    ui.setHomeListMode(HomeListMode.online);
    ui.setQuery('Fantasy');
  });
  tearDown(() async {
    if (!disposed) ui.dispose();
    app.dispose();
    await transport.close();
    await repo.close();
  });
  test(
    'dedicated search issues one request and displays read-only details without recording flows',
    () async {
      await ui.submitSearch();
      expect(
        urls.where((u) => u.path.startsWith('/omnisearch/')),
        hasLength(1),
      );
      final reference = ui.state.autocomplete.single;
      expect(reference.composer, 'Robert Schumann');
      await ui.selectReference(reference);
      expect(urls, hasLength(2));
      expect(
        ui.state.compositionWorkDetails?.details?.composer,
        'Robert Schumann',
      );
      expect(ui.state.comparison, isNull);
      expect(app.selection, isNull);
      expect(app.results, isEmpty);
      expect(app.combined, isNull);
      expect(await repo.database.query('discovery_sessions'), isEmpty);
      await ui.saveSelectedVersion();
      expect(await repo.listSongs(), isEmpty);
    },
  );
  test(
    'query change cancels pending details and suppresses late response',
    () async {
      await ui.submitSearch();
      final reference = ui.state.autocomplete.single;
      gate = Completer<http.Response>();
      final pending = ui.selectReference(reference);
      while (urls.length < 2) {
        await Future<void>.delayed(Duration.zero);
      }
      ui.setQuery('Different');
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
      await pending;
      expect(ui.state.compositionWorkDetails, isNull);
      expect(app.selection, isNull);
      expect(await repo.listSongs(), isEmpty);
    },
  );
  test(
    'disabled provider clears pending work and forbids stale choice',
    () async {
      await ui.submitSearch();
      final reference = ui.state.autocomplete.single;
      await app.setProviderEnabled('openopus', false);
      final count = urls.length;
      await ui.selectReference(reference);
      expect(urls.length, count);
      expect(ui.state.compositionWorkDetails, isNull);
      expect(app.selection, isNull);
    },
  );
  test(
    'failed detail retries with a fresh search and fresh capability',
    () async {
      await ui.submitSearch();
      failDetail = true;
      await ui.selectReference(ui.state.autocomplete.single);
      expect(ui.state.compositionWorkDetails?.details, isNull);
      expect(ui.state.compositionWorkDetails?.isLoading, false);
      await ui.retryCompositionWork();
      expect(
        ui.state.compositionWorkDetails?.details?.composer,
        'Robert Schumann',
      );
      expect(
        urls.where((u) => u.path.startsWith('/omnisearch/')),
        hasLength(2),
      );
      expect(
        urls.where((u) => u.path.startsWith('/work/detail/')),
        hasLength(2),
      );
      expect(app.selection, isNull);
    },
  );
  test('old recording comparison remains hidden while work is shown', () async {
    app.selection = const SongCandidate(
      providerId: 'other',
      id: 'song',
      title: 'Old',
      artist: 'Artist',
    );
    await ui.submitSearch();
    await ui.selectReference(ui.state.autocomplete.single);
    expect(ui.state.comparison, isNull);
    expect(ui.state.compositionWorkDetails?.details?.title, 'Fantasy');
    expect(app.selection?.id, 'song');
    await ui.saveSelectedVersion();
    await ui.retrySelectedSongDiscovery();
    expect(app.selection?.id, 'song');
    expect(await repo.database.query('discovery_sessions'), isEmpty);
  });
  test('back and tab navigation clear work without saving', () async {
    await ui.submitSearch();
    await ui.selectReference(ui.state.autocomplete.single);
    await ui.back();
    expect(ui.state.compositionWorkDetails, isNull);
    while (ui.state.searchState == LoadState.loading) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(ui.state.autocomplete, hasLength(1));
    expect(urls.where((u) => u.path.startsWith('/omnisearch/')), hasLength(2));
    await ui.selectReference(ui.state.autocomplete.single);
    ui.setTab(VerseTab.settings);
    expect(ui.state.compositionWorkDetails, isNull);
    expect(await repo.listSongs(), isEmpty);
  });
  test('work search invalidates old recording comparison intent', () async {
    app.settings = {
      ...app.settings,
      'catalog': 'catalog',
      'providers': {'openopus': true, 'catalog': true},
    };
    const old = SongCandidate(
      providerId: 'catalog',
      id: 'song',
      title: 'Fantasy',
      artist: 'Artist',
    );
    app.query = 'Fantasy';
    app.suggestions = [old];
    final ref = ui.state.autocomplete.single;
    await ui.selectReference(ref);
    expect(ui.state.comparison, isNotNull);
    app.settings = {...app.settings, 'catalog': 'openopus'};
    await ui.submitSearch();
    await ui.selectReference(ui.state.autocomplete.single);
    await app.setProviderEnabled('openopus', false);
    expect(ui.state.comparison, isNull);
    expect(app.selection?.identity, old.identity);
  });
  test('disable during details cancels and hides the late response', () async {
    await ui.submitSearch();
    gate = Completer<http.Response>();
    final pending = ui.selectReference(ui.state.autocomplete.single);
    while (urls.length < 2) {
      await Future<void>.delayed(Duration.zero);
    }
    final disabled = app.setProviderEnabled('openopus', false);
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
    await disabled;
    await pending;
    expect(ui.state.compositionWorkDetails, isNull);
    expect(app.selection, isNull);
  });
  test('dispose cancels an outstanding details request', () async {
    await ui.submitSearch();
    gate = Completer<http.Response>();
    final pending = ui.selectReference(ui.state.autocomplete.single);
    while (urls.length < 2) {
      await Future<void>.delayed(Duration.zero);
    }
    ui.dispose();
    disposed = true;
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
    await pending;
    expect(app.selection, isNull);
    expect(await repo.listSongs(), isEmpty);
  });
  test(
    'catalog revision change clears displayed work even when provider stays enabled',
    () async {
      await ui.submitSearch();
      await ui.selectReference(ui.state.autocomplete.single);
      expect(ui.state.compositionWorkDetails?.details?.title, 'Fantasy');
      final provider = app.discovery.providers.singleWhere(
        (p) => p.definition.id == 'openopus',
      );
      final runtime = SourceCatalogRuntime(
        builtins: [provider],
        createProvider: (_) => throw StateError('unexpected'),
      );
      runtime.apply(
        SourceCatalog.parse(
          jsonEncode({
            'schemaVersion': 1,
            'extractionSchemaVersion': 1,
            'revision': 1,
            'publishedAt': '2026-01-01T00:00:00Z',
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
        ),
      );
      app.discovery.catalogClient = SourceCatalogClient(
        runtime: runtime,
        transport: transport,
        loadBundled: () async => '',
        readCache: () async => null,
        writeCache: (_) async {},
      );
      await app.setSetting('testRefreshSignal', true);
      expect(app.providerEnabled('openopus'), true);
      expect(app.searchCatalogId, 'openopus');
      expect(ui.state.compositionWorkDetails, isNull);
      expect(ui.state.autocomplete, isEmpty);
    },
  );
  testWidgets('dedicated results open a read-only work view', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    if (const bool.fromEnvironment('CAPTURE_OPENOPUS_CONNECTED')) {
      for (final family in ['Roboto', 'sans-serif']) {
        await (FontLoader(family)
              ..addFont(rootBundle.load('assets/fonts/NotoSans-Regular.ttf')))
            .load();
      }
      await (FontLoader(
        'MaterialIcons',
      )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    }
    await tester.runAsync(() => ui.submitSearch());
    Widget appView(ThemeData theme, double scale) => MaterialApp(
      theme: theme,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(
        body: AnimatedBuilder(
          animation: ui,
          builder: (_, _) => VerseHomeScreen(controller: ui, state: ui.state),
        ),
      ),
    );
    await tester.pumpWidget(appView(ThemeData.light(), 1));
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => ui.selectReference(ui.state.autocomplete.single),
    );
    await tester.pumpAndSettle();
    expect(find.text('Robert Schumann'), findsOneWidget);
    expect(find.text('Composition details only.'), findsOneWidget);
    expect(find.text('Save'), findsNothing);
    expect(app.selection, isNull);
    if (const bool.fromEnvironment('CAPTURE_OPENOPUS_CONNECTED')) {
      await expectLater(
        find.byType(Overlay).first,
        matchesGoldenFile('../../artifacts/openopus-ui/connected-light.png'),
      );
      await tester.pumpWidget(appView(ThemeData.dark(), 1.8));
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(Overlay).first,
        matchesGoldenFile(
          '../../artifacts/openopus-ui/connected-dark-large.png',
        ),
      );
    }
  });
  testWidgets('VerseApp platform back closes work and reloads choices', (
    tester,
  ) async {
    ui.dispose();
    disposed = true;
    final cachePath =
        '${Directory.systemTemp.path}${Platform.pathSeparator}openopus-test-${DateTime.now().microsecondsSinceEpoch}';
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'getTemporaryDirectory') return cachePath;
      throw MissingPluginException();
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    await tester.runAsync(() async {
      await tester.pumpWidget(VerseApp(controller: app));
      for (
        var i = 0;
        i < 100 && find.byType(VerseAppShell).evaluate().isEmpty;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump();
      }
    });
    await tester.pumpAndSettle();
    final controller = tester
        .widget<VerseAppShell>(find.byType(VerseAppShell))
        .controller;
    controller.setHomeListMode(HomeListMode.online);
    controller.setQuery('Fantasy');
    await tester.runAsync(() => controller.submitSearch());
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => controller.selectReference(controller.state.autocomplete.single),
    );
    await tester.pumpAndSettle();
    expect(controller.state.compositionWorkDetails?.details?.title, 'Fantasy');
    await tester.runAsync(() async {
      unawaited(tester.binding.handlePopRoute());
      await tester.pump();
      for (
        var i = 0;
        i < 100 && controller.state.searchState == LoadState.loading;
        i++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        await tester.pump();
      }
    });
    expect(controller.state.compositionWorkDetails, isNull);
    expect(find.text('Press back again to exit'), findsNothing);
    await tester.pumpAndSettle();
    expect(controller.state.autocomplete, hasLength(1));
    expect(urls.where((u) => u.path.startsWith('/omnisearch/')), hasLength(2));
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
