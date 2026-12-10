import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:singbook/application/app_controller.dart';
import 'package:singbook/data/library_repository.dart';
import 'package:singbook/domain/chordpro.dart';
import 'package:singbook/domain/models.dart';
import 'package:singbook/providers/core/service.dart';
import 'package:singbook/ui/app_controller_adapter.dart';
import 'package:singbook/ui/verse_ui_state.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const revision = 'ef8a5447a7610e9d4d7efcc4fb390032a29db8f7';
const url =
    'https://raw.githubusercontent.com/ShakaLei/open-source-orchestrator/$revision/catalog/artist/song.pro';
SongDocument fixture({bool valid = true, String body = '[C]Original'}) {
  const candidate = SongCandidate(
    providerId: 'orchestrator',
    id: 'artist/song.pro',
    title: 'Song',
    artist: 'Artist',
    url: url,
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
        'sourceUrl': url,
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
    extra: {
      'selectedSourceId': valid ? source.id : 'orchestrator:missing/song.pro',
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late LibraryRepository repo;
  late AppController app;
  late AppControllerAdapter ui;
  late List<Uint8List> shares;
  late List<UiNotice> notices;
  late bool failShare, disposed;
  setUp(() async {
    repo = await LibraryRepository.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    await repo.saveSong(fixture());
    app = AppController(
      repository: repo,
      discovery: SourceDiscoveryService([]),
    );
    await app.initialize();
    // Deliberately model a lightweight/stale in-memory projection with no sources.
    app.songs = [
      SongDocument(
        id: 'test',
        title: 'Lightweight',
        artist: 'Artist',
        body: 'Old',
      ),
    ];
    shares = [];
    notices = [];
    failShare = false;
    disposed = false;
    ui = AppControllerAdapter(
      app,
      onSharePreparedCredits: (bytes, title) async {
        if (failShare) throw StateError('sensitive platform error');
        shares.add(Uint8List.fromList(bytes));
      },
    );
    ui.notices.listen(notices.add);
  });
  tearDown(() async {
    if (!disposed) ui.dispose();
    app.dispose();
    await repo.close();
  });
  test(
    'full repository snapshot is prepared once and survives later changes',
    () async {
      final token = await ui.prepareSongWithCredits('test');
      expect(token, isNotNull);
      await repo.saveSong(fixture(body: '[D]Changed'));
      await ui.sharePreparedCredits(token!);
      expect(shares, hasLength(1));
      final zip = ZipDecoder().decodeBytes(shares.single);
      final document = utf8.decode(
        zip.findFile('chart.cho')!.content as List<int>,
      );
      expect(ChordProCodec().decode(document).body, '[C]Original');
      expect(
        utf8.decode(zip.findFile('CREDITS.txt')!.content as List<int>),
        contains('Catalog artist: Artist'),
      );
      await ui.sharePreparedCredits(token);
      expect(shares, hasLength(1));
    },
  );
  test('discard and dispose invalidate prepared choices', () async {
    final a = (await ui.prepareSongWithCredits('test'))!;
    ui.discardPreparedCredits(a);
    await ui.sharePreparedCredits(a);
    final b = (await ui.prepareSongWithCredits('test'))!;
    ui.dispose();
    disposed = true;
    await ui.sharePreparedCredits(b);
    expect(shares, isEmpty);
  });
  test(
    'missing and inconsistent evidence never shares and signals unavailable',
    () async {
      expect(await ui.prepareSongWithCredits('missing'), isNull);
      await repo.saveSong(fixture(valid: false));
      expect(await ui.prepareSongWithCredits('test'), isNull);
      await Future<void>.delayed(Duration.zero);
      expect(notices, contains(UiNotice.creditsUnavailable));
      expect(shares, isEmpty);
    },
  );
  test('a second preparation invalidates the first token', () async {
    final first = (await ui.prepareSongWithCredits('test'))!;
    final second = (await ui.prepareSongWithCredits('test'))!;
    await ui.sharePreparedCredits(first);
    expect(shares, isEmpty);
    await ui.sharePreparedCredits(second);
    expect(shares, hasLength(1));
  });
  test('failed callback emits safe failure and consumes token', () async {
    final token = (await ui.prepareSongWithCredits('test'))!;
    failShare = true;
    await ui.sharePreparedCredits(token);
    await Future<void>.delayed(Duration.zero);
    expect(notices, contains(UiNotice.exportFailed));
    failShare = false;
    await ui.sharePreparedCredits(token);
    expect(shares, isEmpty);
  });
}
