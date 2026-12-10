import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:singbook/application/app_controller.dart';
import 'package:singbook/data/library_repository.dart';
import 'package:singbook/domain/models.dart';
import 'package:singbook/l10n/generated/app_localizations.dart';
import 'package:singbook/providers/core/service.dart';
import 'package:singbook/providers/extra/cdcat.dart';
import 'package:singbook/providers/provider.dart';
import 'package:singbook/ui/app_controller_adapter.dart';
import 'package:singbook/ui/library_actions.dart';
import 'package:singbook/ui/verse_ui_state.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _ObservedAdapter extends AppControllerAdapter {
  _ObservedAdapter(super.app);

  Completer<void> hydrated = Completer<void>.sync();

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
  testWidgets('CDCat release credits survive real save and reopen', (
    tester,
  ) async {
    final transport = ProviderTransport(
      hostInterval: Duration.zero,
      maxRetries: 0,
      client: MockClient((request) async {
        final id = int.parse(request.url.pathSegments.last);
        final second = id == 43;
        return http.Response(
          jsonEncode({
            'success': true,
            'data': {
              'id': id,
              'title': 'A Song',
              'album_id': second ? 10 : 9,
              'album': {'title': second ? 'Second Release' : 'First Release'},
              'credits': [
                {
                  'role': 'artist',
                  'artist': {'id': 1, 'name': 'A Performer'},
                },
                {
                  'role': 'composer',
                  'artist': {
                    'name': second ? 'Other Composer' : 'First Composer',
                  },
                },
                {
                  'role': 'lyricist',
                  'artist': {'name': 'A Lyricist'},
                },
                {
                  'role': 'arranger',
                  'artist': {'name': 'An Arranger'},
                },
              ],
              'lyrics': 'EXCLUDED_LYRICS_SENTINEL',
              'image_url': 'https://excluded.example/cover.png',
            },
          }),
          200,
        );
      }),
    );
    addTearDown(transport.close);
    final provider = CdcatProvider(transport, interval: Duration.zero);
    final sources = await tester.runAsync(
      () async => [
        for (final id in ['42', '43'])
          await provider.resolve(
            SongCandidate(
              providerId: 'cdcat',
              id: id,
              title: 'A Song',
              artist: 'A Performer',
            ),
          ),
      ],
    );
    expect(sources, isNotNull);
    // A cached source that falsely claims another track must not donate credits.
    final forged =
        jsonDecode(jsonEncode(sources!.first.toJson())) as Map<String, dynamic>;
    final forgedCandidate = forged['candidate'] as Map<String, dynamic>;
    forgedCandidate['id'] = '44';
    forgedCandidate['url'] = 'https://untrusted.example/track/44';
    forged['attribution'] = 'UNTRUSTED ATTRIBUTION';
    ((forgedCandidate['metadata'] as Map)['cdcat'] as Map)['trackId'] = '999';
    (((forged['metadata'] as Map)['cdcat'] as Map)['credits']
            as List)[1]['name'] =
        'FORGED COMPOSER';
    ((forged['metadata'] as Map)['cdcat'] as Map)['trackId'] = '999';
    (forged['rights'] as Map)['sourceId'] = '44';
    sources.add(SourceResult.fromJson(forged));
    final dir = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('cdcat-info-'),
    ))!;
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    final path = '${dir.path}/library.sqlite';
    final setup = (await tester.runAsync(() async {
      var repo = await LibraryRepository.open(
        path: path,
        factory: databaseFactoryFfi,
      );
      var app = AppController(
        repository: repo,
        discovery: SourceDiscoveryService([provider]),
      );
      await app.initialize();
      final saved = await app.saveSong(
        SongDocument(
          id: 'test',
          title: 'A Song',
          artist: 'A Performer',
          body: 'Local body',
          sources: sources,
        ),
      );
      if (!saved) throw StateError('save failed');
      app.dispose();
      await repo.close();
      repo = await LibraryRepository.open(
        path: path,
        factory: databaseFactoryFfi,
      );
      app = AppController(
        repository: repo,
        discovery: SourceDiscoveryService([provider]),
      );
      await app.initialize();
      return (app: app, repo: repo);
    }))!;
    final controller = _ObservedAdapter(setup.app);
    addTearDown(() async {
      controller.dispose();
      setup.app.dispose();
      await setup.repo.close();
    });
    final projected = (await tester.runAsync(
      () => controller.loadSongInfo('test'),
    ))!.sources;
    final first = projected.singleWhere((s) => s.cdcatTrackId == '42');
    final second = projected.singleWhere((s) => s.cdcatTrackId == '43');
    expect(
      first.cdcatCredits.where((c) => c.role == 'composer').single.name,
      'First Composer',
    );
    expect(
      second.cdcatCredits.where((c) => c.role == 'composer').single.name,
      'Other Composer',
    );
    expect(projected.any((s) => s.cdcatTrackId == '44'), isFalse);
    final restored = (await tester.runAsync(
      () => setup.repo.getSongWithEvidence('test'),
    ))!;
    expect(restored.sources.map((s) => s.candidate.id), ['42', '43', '44']);
    for (final source in restored.sources) {
      expect(source.body, isEmpty);
      expect(source.metadata['identityScope'], 'releaseTrack');
      expect(
        (source.extra['rights'] as Map)['scope'],
        'catalog metadata; excludes lyrics and artwork',
      );
      expect(
        jsonEncode(source.toJson()),
        isNot(contains('EXCLUDED_LYRICS_SENTINEL')),
      );
      expect(jsonEncode(source.toJson()), isNot(contains('excluded.example')));
    }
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
    controller.hydrated = Completer<void>.sync();
    await tester.runAsync(() async {
      await tester.tap(find.text('Open details'));
      await controller.hydrated.future;
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('First Composer'), findsOneWidget);
    await tester.drag(find.byType(ListView).last, const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(find.textContaining('Other Composer'), findsOneWidget);
    expect(find.textContaining('A Lyricist'), findsWidgets);
    expect(find.textContaining('An Arranger'), findsWidgets);
    expect(find.textContaining('CDCat release track'), findsWidgets);
    expect(
      find.textContaining('Recording identity is not verified'),
      findsWidgets,
    );
    expect(find.textContaining('CC BY-SA 4.0'), findsWidgets);
    expect(find.textContaining('FORGED COMPOSER'), findsNothing);
    expect(find.textContaining('EXCLUDED_LYRICS_SENTINEL'), findsNothing);
    expect(find.textContaining('excluded.example'), findsNothing);
    expect(tester.takeException(), isNull);

    // Reopen in an unsupported locale: basic trusted source attribution must
    // survive, without untranslated details or a forged source URL.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('de'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showSongInfo(context, controller, 'test'),
              child: const Text('Open German details'),
            ),
          ),
        ),
      ),
    );
    controller.hydrated = Completer<void>.sync();
    await tester.runAsync(() async {
      await tester.tap(find.text('Open German details'));
      await controller.hydrated.future;
    });
    await tester.pumpAndSettle();
    expect(
      find.textContaining('CDCat contributors', skipOffstage: false),
      findsNWidgets(3),
    );
    // Only the two provenance-validated records receive the license notice.
    expect(
      find.textContaining('CC BY-SA 4.0', skipOffstage: false),
      findsNWidgets(2),
    );
    expect(
      find.textContaining(
        'https://creativecommons.org/licenses/by-sa/4.0/',
        skipOffstage: false,
      ),
      findsNWidgets(2),
    );
    expect(
      find.textContaining('First Composer', skipOffstage: false),
      findsNothing,
    );
    expect(
      find.textContaining('Other Composer', skipOffstage: false),
      findsNothing,
    );
    expect(
      find.textContaining('FORGED COMPOSER', skipOffstage: false),
      findsNothing,
    );
    expect(
      find.textContaining('UNTRUSTED ATTRIBUTION', skipOffstage: false),
      findsNothing,
    );
    expect(
      find.textContaining('untrusted.example', skipOffstage: false),
      findsNothing,
    );
    expect(
      find.byIcon(Icons.open_in_new_rounded, skipOffstage: false),
      findsNWidgets(2),
    );
    expect(tester.takeException(), isNull);
  });
}
