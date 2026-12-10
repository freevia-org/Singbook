import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:singbook/l10n/generated/app_localizations.dart';
import 'package:singbook/ui/composition_work_details_state.dart';
import 'package:singbook/ui/composition_work_details_view.dart';

void main() {
  const work = CompositionWorkDetails(
    title: 'Fantasy in C major',
    composer: 'Robert Schumann',
    source: 'Open Opus',
    attribution: 'Open Opus — CC0 1.0',
    subtitle: 'Op. 17',
  );
  for (final scale in [1.0, 1.8]) {
    testWidgets('composition details remain read only at text scale $scale', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: const Scaffold(
            body: CompositionWorkDetailsView(
              state: CompositionWorkDetailsState.ready(work),
            ),
          ),
        ),
      );
      expect(find.text('Composition details only.'), findsOneWidget);
      expect(find.text('Composer'), findsOneWidget);
      expect(find.text('Robert Schumann'), findsOneWidget);
      expect(find.text('Fantasy in C major'), findsOneWidget);
      expect(find.text('Open Opus — CC0 1.0'), findsOneWidget);
      expect(find.text('Artist'), findsNothing);
      expect(find.text('Save'), findsNothing);
      expect(find.text('Selected recording'), findsNothing);
      expect(find.byType(FilledButton), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('loading and unavailable do not display old data', (
    tester,
  ) async {
    Future<void> render(CompositionWorkDetailsState state) => tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: CompositionWorkDetailsView(state: state)),
      ),
    );
    await render(const CompositionWorkDetailsState.ready(work));
    expect(find.text('Robert Schumann'), findsOneWidget);
    await render(const CompositionWorkDetailsState.loading());
    expect(find.text('Robert Schumann'), findsNothing);
    await render(const CompositionWorkDetailsState.unavailable());
    expect(find.text('Robert Schumann'), findsNothing);
    expect(find.text('Save'), findsNothing);
  });
}
