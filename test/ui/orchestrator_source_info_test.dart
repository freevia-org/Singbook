import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:singbook/l10n/generated/app_localizations.dart';
import 'package:singbook/providers/extra/orchestrator.dart';
import 'package:singbook/providers/provider.dart';
import 'package:singbook/ui/library_actions.dart';
import 'package:singbook/ui/verse_ui_state.dart';
import 'support/fake_controller.dart';

class _Controller extends FakeUiController {
  _Controller(this.attribution) : super((_) => const VerseUiState());
  final String attribution;
  @override
  SongInfoData songInfo(String id) => SongInfoData(
    title: 'Test Song',
    artist: 'Test Artist',
    fields: const {},
    sources: [
      SongInfoSourceData(
        providerName: 'Open Source Orchestrator',
        attribution: attribution,
      ),
    ],
  );
}

void main() {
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
    final controller = _Controller(result!.attribution!);
    addTearDown(controller.dispose);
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
    await tester.tap(find.text('Open details'));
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
    expect(tester.takeException(), isNull);
  });
}
