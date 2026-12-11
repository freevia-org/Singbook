import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:singbook/l10n/generated/app_localizations.dart';
import 'package:singbook/ui/home/comparison_details.dart';
import 'package:singbook/ui/home/home_screen.dart';
import 'package:singbook/ui/home/source_version_browser.dart';
import 'package:singbook/ui/verse_ui_state.dart';
import 'support/fake_controller.dart';

void main() {
  testWidgets('online work result shows composer and work role', (
    tester,
  ) async {
    const reference = SearchReferenceData(
      id: 'openopus:15076',
      providerName: 'Open Opus',
      title: 'Fantasy',
      artist: '',
      isComposition: true,
      composer: 'Robert Schumann',
    );
    final controller = FakeUiController(
      (_) => const VerseUiState(
        homeListMode: HomeListMode.online,
        query: 'Fantasy',
        searchState: LoadState.loaded,
        autocomplete: [reference],
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: VerseHomeScreen(
            controller: controller,
            state: controller.state,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Composer: Robert Schumann'), findsOneWidget);
    expect(find.text('Composition details only.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('composition preview hides foreign recording capabilities', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    if (const bool.fromEnvironment('CAPTURE_OPENOPUS')) {
      for (final family in ['Roboto', 'sans-serif']) {
        await (FontLoader(family)
              ..addFont(rootBundle.load('assets/fonts/NotoSans-Regular.ttf')))
            .load();
      }
      await (FontLoader(
        'MaterialIcons',
      )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    }
    const reference = SearchReferenceData(
      id: 'openopus:1',
      title: 'Fantasy',
      artist: '',
      isComposition: true,
      composer: 'Schumann',
    );
    const version = SourceVersionData(
      id: 'v',
      providerId: 'other',
      providerName: 'Fixture',
      title: 'Fantasy',
      artist: 'False Performer',
      album: 'False Album',
      durationSeconds: 100,
      hasLyrics: true,
      hasChords: true,
      hasTiming: true,
      sameRecording: true,
      isUsableVersion: true,
      canSave: true,
    );
    final controller = FakeUiController(
      (_) => const VerseUiState(
        comparison: SearchComparisonData(
          reference: reference,
          suggested: version,
        ),
      ),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: SourceVersionBrowser(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Composition details only.'), findsOneWidget);
    expect(find.text('Lyrics'), findsNothing);
    expect(find.text('Chords'), findsNothing);
    expect(find.text('Timed lyrics'), findsNothing);
    expect(find.textContaining('1:40'), findsNothing);
    expect(find.text('False Album'), findsNothing);
    expect(find.text('False Performer'), findsNothing);
    final save = find.byKey(const ValueKey('save-open-lyrics'));
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    if (const bool.fromEnvironment('CAPTURE_OPENOPUS')) {
      await expectLater(
        find.byType(Overlay).first,
        matchesGoldenFile(
          '../../artifacts/openopus-ui/preview-save-disabled.png',
        ),
      );
    }
    await tester.tap(save);
    await tester.pump();
    expect(controller.calls, isNot(contains('saveSelectedVersion')));
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'open composition details remain conservative as selection changes',
    (tester) async {
      const reference = SearchReferenceData(
        id: 'openopus:1',
        title: 'Fantasy',
        artist: '',
        isComposition: true,
        composer: 'Schumann',
      );
      const version = SourceVersionData(
        id: 'v',
        providerId: 'other',
        providerName: 'Fixture',
        title: 'Fantasy',
        artist: 'False Performer',
        album: 'False Album',
        durationSeconds: 100,
        hasLyrics: true,
        hasChords: true,
        hasTiming: true,
        sameRecording: true,
        metadata: {'year': 'False Year'},
      );
      var phase = 0;
      final controller = FakeUiController(
        (_) => VerseUiState(
          comparison: phase == 2
              ? null
              : SearchComparisonData(
                  reference: phase == 0
                      ? reference
                      : const SearchReferenceData(
                          id: 'different',
                          title: 'Other',
                          artist: 'Someone',
                        ),
                  suggested: version,
                ),
        ),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showComparisonVersionInfo(
                  context,
                  controller: controller,
                  version: version,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      for (final next in [1, 2]) {
        phase = next;
        controller.refresh();
        await tester.pumpAndSettle();
        expect(find.text('False Performer'), findsNothing);
        expect(find.text('False Album'), findsNothing);
        expect(find.text('False Year'), findsNothing);
        expect(find.text('Lyrics'), findsNothing);
        expect(find.text('Chords'), findsNothing);
        expect(find.text('Timed lyrics'), findsNothing);
        expect(find.text('Same recording'), findsNothing);
      }
      expect(tester.takeException(), isNull);
    },
  );
  for (final scale in [1.0, 1.8]) {
    testWidgets('composition details identify composer at scale $scale', (
      tester,
    ) async {
      if (const bool.fromEnvironment('CAPTURE_OPENOPUS')) {
        for (final family in ['Roboto', 'sans-serif']) {
          await (FontLoader(family)
                ..addFont(rootBundle.load('assets/fonts/NotoSans-Regular.ttf')))
              .load();
        }
        await (FontLoader(
          'MaterialIcons',
        )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
      }
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const reference = SearchReferenceData(
        id: 'openopus:15076',
        title: 'Fantasy',
        artist: '',
        isComposition: true,
        composer: 'Robert Schumann',
      );
      const version = SourceVersionData(
        id: 'openopus:15076',
        providerId: 'openopus',
        providerName: 'Open Opus',
        title: 'Fantasy',
        artist: 'False Performer',
        album: 'False Album',
        durationSeconds: 100,
        hasLyrics: true,
        hasChords: true,
        hasTiming: true,
        metadata: {'year': 'False Year', 'composer': 'False Composer'},
        sameRecording: true,
      );
      final controller = FakeUiController(
        (_) => const VerseUiState(
          comparison: SearchComparisonData(
            reference: reference,
            suggested: version,
          ),
        ),
      );
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showComparisonVersionInfo(
                  context,
                  controller: controller,
                  version: version,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Composition details only.'), findsOneWidget);
      expect(find.text('Artist'), findsNothing);
      expect(find.text('False Performer'), findsNothing);
      expect(find.text('False Album'), findsNothing);
      expect(find.text('False Year'), findsNothing);
      expect(find.text('False Composer'), findsNothing);
      expect(find.text('Lyrics'), findsNothing);
      expect(find.text('Chords'), findsNothing);
      expect(find.text('Timed lyrics'), findsNothing);
      expect(find.text('Same recording'), findsNothing);
      if (const bool.fromEnvironment('CAPTURE_OPENOPUS')) {
        await expectLater(
          find.byType(Overlay).first,
          matchesGoldenFile(
            '../../artifacts/openopus-ui/details-${scale == 1.0 ? 'compact' : 'large-text'}.png',
          ),
        );
      }
      await tester.scrollUntilVisible(
        find.text('Composer'),
        80,
        scrollable: find
            .descendant(
              of: find.byKey(const ValueKey('version-info-sheet')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      if (const bool.fromEnvironment('CAPTURE_OPENOPUS')) {
        await expectLater(
          find.byType(Overlay).first,
          matchesGoldenFile(
            '../../artifacts/openopus-ui/scrolled-${scale == 1.0 ? 'compact' : 'large-text'}.png',
          ),
        );
      }
      expect(find.text('Composer'), findsOneWidget);
      expect(find.text('Robert Schumann'), findsOneWidget);
      expect(find.text('Selected recording'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
