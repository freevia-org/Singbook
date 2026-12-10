import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:singbook/l10n/generated/app_localizations.dart';
import 'package:singbook/application/app_controller.dart';
import 'package:singbook/data/library_repository.dart';
import 'package:singbook/domain/models.dart' show SongDocument;
import 'package:singbook/providers/extra/orchestrator.dart';
import 'package:singbook/providers/provider.dart';
import 'package:singbook/providers/core/service.dart';
import 'package:singbook/ui/app_controller_adapter.dart';
import 'package:singbook/ui/library_actions.dart';
import 'package:singbook/ui/verse_ui_state.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _ObservedAdapter extends AppControllerAdapter {
  _ObservedAdapter(super.app);

  final hydrated = Completer<void>.sync();

  @override
  Future<SongInfoData?> loadSongInfo(String id) async {
    try {
      return await super.loadSongInfo(id);
    } finally {
      if (!hydrated.isCompleted) hydrated.complete();
    }
  }
}

void main() {
  sqfliteFfiInit();
  testWidgets('source details render project license and unverified rights', (
    tester,
  ) async {
    final index = {
      'artists': [
        {
          'name': 'Test Artist',
          'dir': 'test',
          'status': 'draft',
          'note': 'Placement guide',
          'songs': [
            {'title': 'Test Song', 'file': 'song.pro', 'status': 'draft'},
          ],
        },
      ],
    };
    final transport = ProviderTransport(
      hostInterval: Duration.zero,
      maxRetries: 0,
      client: MockClient(
        (request) async => http.Response(
          request.url.path.endsWith('/index.json')
              ? jsonEncode(index)
              : '{title: Test Song}\n{artist: Test Artist}\n\n[C]Synthetic words',
          200,
          headers: {'content-type': 'text/plain; charset=utf-8'},
        ),
      ),
    );
    addTearDown(transport.close);
    final provider = OrchestratorProvider(transport);
    final result = await tester.runAsync(
      () async => provider.resolve((await provider.search('Test Song')).single),
    );
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('orchestrator-ui-'),
    );
    final path = '${dir!.path}/library.sqlite';
    final setup = await tester.runAsync(() async {
      var repository = await LibraryRepository.open(
        path: path,
        factory: databaseFactoryFfi,
      );
      var app = AppController(
        repository: repository,
        discovery: SourceDiscoveryService([provider]),
      );
      await app.initialize();
      final saved = await app.saveSong(
        SongDocument(
          id: 'test',
          title: 'Test Song',
          artist: 'Test Artist',
          body: result!.body,
          sources: [result],
        ),
      );
      if (!saved) throw StateError('save failed');
      app.dispose();
      await repository.close();
      repository = await LibraryRepository.open(
        path: path,
        factory: databaseFactoryFfi,
      );
      app = AppController(
        repository: repository,
        discovery: SourceDiscoveryService([provider]),
      );
      await app.initialize();
      return (app: app, repository: repository);
    });
    final controller = _ObservedAdapter(setup!.app);
    addTearDown(() async {
      controller.dispose();
      setup.app.dispose();
      await setup.repository.close();
      await dir.delete(recursive: true);
    });
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showSongInfo(context, controller, 'test'),
              child: const Text('Open details'),
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(() async {
      await tester.tap(find.text('Open details'));
      await controller.hydrated.future;
    });
    await tester.pumpAndSettle();
    expect(
      find.textContaining(
        'project states CC BY-SA 4.0, per-work rights unverified',
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining('review draft status and chord placement'),
      findsOneWidget,
    );
    expect(find.text('Open Source Orchestrator'), findsOneWidget);
    expect(
      find.textContaining('Shaka Lei Kaumaka & the AI ʻohana'),
      findsOneWidget,
    );
    expect(find.textContaining('Test Artist;'), findsOneWidget);
    expect(
      find.textContaining('raw.githubusercontent.com/ShakaLei/'),
      findsNothing,
    );
    expect(find.byIcon(Icons.open_in_new_rounded), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
