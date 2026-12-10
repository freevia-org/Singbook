import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:singbook/application/app_controller.dart';
import 'package:singbook/application/file_actions.dart';
import 'package:singbook/data/library_repository.dart';
import 'package:singbook/domain/chordpro.dart';
import 'package:singbook/l10n/generated/app_localizations.dart';
import 'package:singbook/providers/core/service.dart';
import 'package:singbook/providers/extra/orchestrator.dart';
import 'package:singbook/providers/provider.dart';
import 'package:singbook/ui/app_controller_adapter.dart';
import 'package:singbook/ui/library_actions.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  testWidgets(
    'real provider discovery survives SQLite and consent-gated ZIP share',
    (tester) async {
      final urls = <Uri>[];
      final index = {
        'artists': [
          {
            'name': 'Test Artist',
            'dir': 'test',
            'status': 'draft',
            'note': 'Guide only',
            'songs': [
              {'title': 'Test Song', 'file': 'song.pro', 'status': 'draft'},
            ],
          },
        ],
      };
      final transport = ProviderTransport(
        hostInterval: Duration.zero,
        maxRetries: 0,
        client: MockClient((req) async {
          urls.add(req.url);
          if (req.url.host != 'raw.githubusercontent.com') {
            throw StateError('unexpected host');
          }
          return http.Response(
            req.url.path.endsWith('/index.json')
                ? jsonEncode(index)
                : '{title: Test Song}\n{artist: Test Artist}\n\n[C]Synthetic words\n',
            200,
          );
        }),
      );
      final provider = OrchestratorProvider(transport);
      final discovery = SourceDiscoveryService([provider]);
      final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('credits-integration-'),
      ))!;
      final path = '${dir.path}/library.sqlite';
      final setup = (await tester.runAsync(() async {
        final candidate = (await provider.search('Test Song')).single;
        var repo = await LibraryRepository.open(
          path: path,
          factory: databaseFactoryFfi,
        );
        final initialApp = AppController(
          repository: repo,
          discovery: discovery,
        );
        await initialApp.initialize();
        initialApp.settings['providers'] = {'orchestrator': true};
        await initialApp.selectCandidate(candidate);
        if (initialApp.results.length != 1) {
          throw StateError(
            'controller discovery returned ${initialApp.results.length} results',
          );
        }
        final combined = await initialApp.saveResult();
        final id = combined.id;
        initialApp.dispose();
        const privateEvidence = SourceResult(
          candidate: SongCandidate(
            providerId: 'other',
            id: 'private',
            title: 'Test Song',
            artist: 'Test Artist',
            url: 'https://private.example/path?token=synthetic-secret',
          ),
          body: '',
        );
        await repo.saveSong(
          combined.copyWith(sources: [...combined.sources, privateEvidence]),
        );
        await repo.close();
        repo = await LibraryRepository.open(
          path: path,
          factory: databaseFactoryFfi,
        );
        final reopened = await repo.getSongWithEvidence(id);
        if (reopened == null) throw StateError('missing persisted song');
        final app = AppController(repository: repo, discovery: discovery);
        await app.initialize();
        return (app: app, repo: repo, id: id, reopened: reopened);
      }))!;
      final saved = <Uint8List>[];
      final files = VerseFileActions(
        platform: TargetPlatform.windows,
        saveFile:
            ({required fileName, required bytes, required mimeType}) async {
              expect(mimeType, 'application/zip');
              saved.add(Uint8List.fromList(bytes));
              return Uri.file('C:/fixture/credits.zip');
            },
      );
      final ui = AppControllerAdapter(
        setup.app,
        onSharePreparedCredits: files.sharePreparedCreditsZip,
      );
      addTearDown(() async {
        ui.dispose();
        setup.app.dispose();
        await setup.repo.close();
        await transport.close();
        await dir.delete(recursive: true);
      });
      expect(
        setup.reopened.sources.first.attribution,
        contains('per-work rights unverified'),
      );
      expect(setup.reopened.body, contains('[C]Synthetic words'));
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () =>
                    confirmShareSongWithCredits(context, ui, setup.id),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      Future<void> open() async {
        await tester.runAsync(() async {
          await tester.tap(find.text('Open'));
          await tester.pump();
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pumpAndSettle();
      }

      await open();
      expect(find.textContaining('private or signed URLs'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(saved, isEmpty);
      await open();
      final button = find.byKey(const ValueKey('credits-consent-confirm'));
      final scroll = find.byKey(const ValueKey('credits-disclosure-scroll'));
      await tester.drag(scroll, const Offset(0, -600));
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(button).onPressed, isNotNull);
      await tester.runAsync(() async {
        await tester.tap(button);
        await tester.pumpAndSettle();
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pumpAndSettle();
      expect(saved, hasLength(1));
      final zip = ZipDecoder().decodeBytes(saved.single);
      final credits = utf8.decode(
        zip.findFile('CREDITS.txt')!.content as List<int>,
      );
      expect(credits, contains('Shaka Lei Kaumaka & the AI ʻohana'));
      expect(credits, contains('Catalog artist: Test Artist'));
      expect(credits, contains('Per-work rights are unverified'));
      expect(
        credits,
        contains(
          'https://raw.githubusercontent.com/ShakaLei/open-source-orchestrator/',
        ),
      );
      expect(credits, isNot(contains('synthetic-secret')));
      expect(credits, isNot(contains('private.example')));
      final chart = ChordProCodec().decode(
        utf8.decode(zip.findFile('chart.cho')!.content as List<int>),
      );
      expect(chart.body, setup.reopened.body);
      expect(
        chart.sources.map((s) => s.toJson()).toList(),
        setup.reopened.sources.map((s) => s.toJson()).toList(),
      );
      expect(chart.sources.last.candidate.url, contains('synthetic-secret'));
      expect(urls.every((u) => u.host == 'raw.githubusercontent.com'), isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
