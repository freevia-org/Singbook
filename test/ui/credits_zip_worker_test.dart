import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:singbook/application/app_controller.dart';
import 'package:singbook/application/orchestrator_credits_zip.dart';
import 'package:singbook/data/library_repository.dart';
import 'package:singbook/domain/models.dart';
import 'package:singbook/providers/core/service.dart';
import 'package:singbook/ui/app_controller_adapter.dart';
import 'package:singbook/ui/verse_ui_state.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const revision = 'ef8a5447a7610e9d4d7efcc4fb390032a29db8f7';
const sourceUrl =
    'https://raw.githubusercontent.com/ShakaLei/open-source-orchestrator/$revision/catalog/artist/song.pro';
SongDocument _song({String body = '[C]Original'}) {
  const candidate = SongCandidate(
    providerId: 'orchestrator',
    id: 'artist/song.pro',
    title: 'Song',
    artist: 'Artist',
    url: sourceUrl,
    metadata: {'repositoryRevision': revision},
  );
  final source = SourceResult(
    candidate: candidate,
    body: body,
    extra: {
      'sourceDocumentId': candidate.identity,
      'revision': revision,
      'rights': {
        'source': 'orchestrator',
        'sourceId': candidate.id,
        'sourceUrl': sourceUrl,
        'license': 'CC BY-SA 4.0 (project statement)',
      },
    },
  );
  return SongDocument(
    id: 'test',
    title: 'Song',
    artist: 'Artist',
    body: body,
    sources: [source],
    extra: {'selectedSourceId': source.id},
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late LibraryRepository repo;
  late AppController app;
  late AppControllerAdapter ui;
  late Future<Uint8List> Function(SongDocument) worker;
  late List<Uint8List> shares;
  late List<UiNotice> notices;
  var disposed = false;

  setUp(() async {
    disposed = false;
    repo = await LibraryRepository.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    await repo.saveSong(_song());
    app = AppController(
      repository: repo,
      discovery: SourceDiscoveryService([]),
    );
    await app.initialize();
    shares = [];
    notices = [];
    ui = AppControllerAdapter(
      app,
      creditsZipWorker: (song) => worker(song),
      onSharePreparedCredits: (bytes, _) async =>
          shares.add(Uint8List.fromList(bytes)),
    );
    ui.notices.listen(notices.add);
  });
  tearDown(() async {
    if (!disposed) ui.dispose();
    app.dispose();
    await repo.close();
  });

  test(
    'only one preparation is admitted; rejection has no queue or failure notice',
    () async {
      final started = Completer<void>();
      final gate = Completer<Uint8List>();
      var calls = 0;
      worker = (song) {
        calls++;
        started.complete();
        return gate.future;
      };
      final first = ui.prepareSongWithCredits('test');
      await started.future;
      final second = await ui.prepareSongWithCredits('test');
      expect(second, isNull);
      expect(calls, 1);
      var eventLoopAdvanced = false;
      await Future<void>.delayed(Duration.zero, () => eventLoopAdvanced = true);
      expect(eventLoopAdvanced, isTrue);
      expect(notices, isEmpty);
      final bytes = Uint8List.fromList([1, 2, 3]);
      gate.complete(bytes);
      final token = await first;
      expect(token, isNotNull);
      await ui.sharePreparedCredits(token!);
      await ui.sharePreparedCredits(token);
      expect(shares, hasLength(1));
      expect(shares.single, bytes);
    },
  );

  test(
    'disposal during worker discards completion and blocks later requests',
    () async {
      final started = Completer<void>();
      final gate = Completer<Uint8List>();
      worker = (song) {
        started.complete();
        return gate.future;
      };
      final pending = ui.prepareSongWithCredits('test');
      await started.future;
      ui.dispose();
      disposed = true;
      gate.complete(Uint8List.fromList([1]));
      expect(await pending, isNull);
      expect(await ui.prepareSongWithCredits('test'), isNull);
      expect(shares, isEmpty);
    },
  );

  test('worker failure releases admission and reports safe notice', () async {
    var calls = 0;
    worker = (song) async {
      calls++;
      if (calls == 1) throw StateError('sensitive');
      return Uint8List.fromList([7]);
    };
    expect(await ui.prepareSongWithCredits('test'), isNull);
    await Future<void>.delayed(Duration.zero);
    expect(notices, contains(UiNotice.exportFailed));
    final next = await ui.prepareSongWithCredits('test');
    expect(next, isNotNull);
    expect(calls, 2);
    await ui.sharePreparedCredits(next!);
    expect(shares.single, [7]);
  });

  test(
    'default isolate worker preserves exact composed bytes and snapshot',
    () async {
      ui.dispose();
      ui = AppControllerAdapter(
        app,
        onSharePreparedCredits: (bytes, _) async =>
            shares.add(Uint8List.fromList(bytes)),
      );
      final snapshot = await repo.getSongWithEvidence('test');
      final expected = composeOrchestratorCreditsZip(snapshot!);
      final token = await ui.prepareSongWithCredits('test');
      expect(token, isNotNull);
      await repo.saveSong(_song(body: '[D]Changed'));
      await ui.sharePreparedCredits(token!);
      expect(shares.single, expected);
    },
  );

  testWidgets('a frame can advance while controlled worker is pending', (
    tester,
  ) async {
    final started = Completer<void>();
    final gate = Completer<Uint8List>();
    worker = (song) {
      started.complete();
      return gate.future;
    };
    late Future<PreparedCreditsShare?> pending;
    await tester.runAsync(() async {
      pending = ui.prepareSongWithCredits('test');
      for (var i = 0; i < 200 && !started.isCompleted; i++) {
        await tester.pump();
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      if (!started.isCompleted) throw StateError('worker did not start');
    });
    var builds = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (_) {
            builds++;
            return const Text('Ready');
          },
        ),
      ),
    );
    expect(find.text('Ready'), findsOneWidget);
    expect(builds, 1);
    final token = await tester.runAsync(() async {
      gate.complete(Uint8List.fromList([9]));
      return pending;
    });
    expect(token, isNotNull);
  });
}
