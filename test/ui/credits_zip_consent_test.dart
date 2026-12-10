import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:ui' show SemanticsAction;
import 'package:flutter_test/flutter_test.dart';
import 'package:singbook/l10n/generated/app_localizations.dart';
import 'package:singbook/ui/library_actions.dart';
import 'package:singbook/ui/verse_ui_state.dart';
import 'support/fake_controller.dart';

class _CreditsController extends FakeUiController {
  _CreditsController() : super((_) => const VerseUiState());
  final token = PreparedCreditsShare();
  int prepared = 0, shared = 0, discarded = 0;
  Completer<PreparedCreditsShare?>? gate;
  @override
  Future<PreparedCreditsShare?> prepareSongWithCredits(String id) async {
    prepared++;
    return gate == null ? token : gate!.future;
  }

  @override
  Future<void> sharePreparedCredits(PreparedCreditsShare value) async {
    expect(identical(value, token), true);
    shared++;
  }

  @override
  void discardPreparedCredits(PreparedCreditsShare value) {
    expect(identical(value, token), true);
    discarded++;
  }
}

void main() {
  for (final config in [('en', 1.0), ('uk', 1.8), ('bg', 1.8)]) {
    testWidgets('ZIP disclosure cancel and confirmation ${config.$1}', (
      tester,
    ) async {
      if (const bool.fromEnvironment('CAPTURE_CREDITS_CONSENT')) {
        for (final family in ['Roboto', 'sans-serif']) {
          await (FontLoader(family)
                ..addFont(rootBundle.load('assets/fonts/NotoSans-Regular.ttf')))
              .load();
        }
        await (FontLoader('NotoSansArabic')..addFont(
              rootBundle.load('assets/fonts/NotoSansArabic-Regular.ttf'),
            ))
            .load();
        await (FontLoader(
          'MaterialIcons',
        )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
      }
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = _CreditsController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: Locale(config.$1),
          theme: ThemeData(
            fontFamily: 'Roboto',
            textTheme: ThemeData().textTheme.apply(
              fontFamily: 'Roboto',
              fontFamilyFallback: const ['NotoSansArabic'],
            ),
          ),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(config.$2)),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () =>
                    confirmShareSongWithCredits(context, controller, 'id'),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      final dialog = find.byType(Dialog);
      final l10n = AppLocalizations.of(tester.element(dialog));
      expect(find.text(l10n.shareCreditsZipDisclosure), findsOneWidget);
      if (const bool.fromEnvironment('CAPTURE_CREDITS_CONSENT')) {
        await expectLater(
          find.byType(Overlay).first,
          matchesGoldenFile(
            '../../artifacts/orchestrator-credits-consent/${config.$1}.png',
          ),
        );
      }
      expect(controller.prepared, 1);
      expect(controller.shared, 0);
      await tester.tap(find.text(l10n.actionCancel));
      await tester.pumpAndSettle();
      expect(controller.shared, 0);
      expect(controller.discarded, 1);
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      final confirm = find.byKey(const ValueKey('credits-consent-confirm'));
      final st = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byKey(const ValueKey('credits-disclosure-scroll')),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      if (st.position.maxScrollExtent > 1) {
        expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
        final semantics = tester.ensureSemantics();
        expect(
          tester
              .getSemantics(confirm)
              .getSemanticsData()
              .flagsCollection
              .isEnabled
              .toBoolOrNull(),
          false,
        );
        final scrollSemantics = tester.getSemantics(
          find
              .descendant(
                of: find.byKey(const ValueKey('credits-disclosure-scroll')),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        expect(
          scrollSemantics.getSemanticsData().hasAction(
            SemanticsAction.scrollUp,
          ),
          true,
        );
        expect(
          scrollSemantics.getSemanticsData().hasAction(
            SemanticsAction.scrollDown,
          ),
          true,
        );
        // The widget test view uses its own pipeline owner.
        // ignore: deprecated_member_use
        tester.binding.pipelineOwner.semanticsOwner!.performAction(
          scrollSemantics.id,
          SemanticsAction.scrollUp,
        );
        await tester.pumpAndSettle();
        if (st.position.maxScrollExtent > 1) {
          expect(st.position.pixels, greaterThan(0));
        } else {
          // Removing the scroll hint can make a tiny overflow fit entirely.
          expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
        }
        while (st.position.extentAfter > 1) {
          await tester.drag(
            find.byKey(const ValueKey('credits-disclosure-scroll')),
            const Offset(0, -500),
          );
          await tester.pumpAndSettle();
        }
        semantics.dispose();
      }
      expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
      if (const bool.fromEnvironment('CAPTURE_CREDITS_CONSENT')) {
        await expectLater(
          find.byType(Overlay).first,
          matchesGoldenFile(
            '../../artifacts/orchestrator-credits-consent/${config.$1}-complete.png',
          ),
        );
      }
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(controller.shared, 1);
      expect(controller.discarded, 2);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets(
    'unmounted preparation discards token without dialog or sharing',
    (tester) async {
      final controller = _CreditsController()
        ..gate = Completer<PreparedCreditsShare?>();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () =>
                    confirmShareSongWithCredits(context, controller, 'id'),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpWidget(const SizedBox.shrink());
      controller.gate!.complete(controller.token);
      await tester.pump();
      expect(controller.discarded, 1);
      expect(controller.shared, 0);
      expect(find.byType(Dialog), findsNothing);
    },
  );
  testWidgets('dismissing the dialog discards prepared bytes', (tester) async {
    final controller = _CreditsController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  confirmShareSongWithCredits(context, controller, 'id'),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(controller.discarded, 1);
    expect(controller.shared, 0);
  });
  testWidgets('menu retains ordinary share and offers separate ZIP', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => PopupMenuButton<String>(
              itemBuilder: (_) => buildLibraryActionMenu(
                AppLocalizations.of(context),
                actions: songLibraryActions,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    expect(find.text('Share chart with credits (ZIP)'), findsOneWidget);
    expect(find.textContaining('ChordPro'), findsOneWidget);
  });
  testWidgets('unsupported locale cannot expose or invoke credits action', (
    tester,
  ) async {
    final controller = _CreditsController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ar'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(
              children: [
                PopupMenuButton<String>(
                  itemBuilder: (_) => buildLibraryActionMenu(
                    AppLocalizations.of(context),
                    actions: songLibraryActions,
                  ),
                ),
                TextButton(
                  onPressed: () =>
                      confirmShareSongWithCredits(context, controller, 'id'),
                  child: const Text('Direct'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(PopupMenuButton<String>));
    await tester.pumpAndSettle();
    expect(find.text('Share chart with credits (ZIP)'), findsNothing);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Direct'));
    await tester.pumpAndSettle();
    expect(controller.prepared, 0);
    expect(controller.shared, 0);
    expect(find.byType(Dialog), findsNothing);
  });
  testWidgets('short disclosure at large viewport is immediately confirmable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = _CreditsController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  confirmShareSongWithCredits(context, controller, 'id'),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final scroll = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byKey(const ValueKey('credits-disclosure-scroll')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(scroll.position.maxScrollExtent, 0);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('credits-consent-confirm')),
          )
          .onPressed,
      isNotNull,
    );
  });
  for (final next in ['uk', 'ar']) {
    testWidgets('locale changes to $next during preparation discard token', (
      tester,
    ) async {
      final controller = _CreditsController()
        ..gate = Completer<PreparedCreditsShare?>();
      final locale = ValueNotifier(const Locale('en'));
      addTearDown(controller.dispose);
      addTearDown(locale.dispose);
      await tester.pumpWidget(
        ValueListenableBuilder<Locale>(
          valueListenable: locale,
          builder: (context, current, _) => MaterialApp(
            locale: current,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () =>
                      confirmShareSongWithCredits(context, controller, 'id'),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      locale.value = Locale(next);
      await tester.pumpAndSettle();
      controller.gate!.complete(controller.token);
      await tester.pumpAndSettle();
      expect(controller.discarded, 1);
      expect(controller.shared, 0);
      expect(find.byType(Dialog), findsNothing);
    });
    testWidgets(
      'locale changes to $next while notice open invalidate consent',
      (tester) async {
        final controller = _CreditsController();
        final locale = ValueNotifier(const Locale('en'));
        addTearDown(controller.dispose);
        addTearDown(locale.dispose);
        await tester.pumpWidget(
          ValueListenableBuilder<Locale>(
            valueListenable: locale,
            builder: (context, current, _) => MaterialApp(
              locale: current,
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () =>
                        confirmShareSongWithCredits(context, controller, 'id'),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        expect(find.byType(Dialog), findsOneWidget);
        locale.value = Locale(next);
        await tester.pumpAndSettle();
        expect(find.byType(Dialog), findsNothing);
        expect(controller.discarded, 1);
        expect(controller.shared, 0);
      },
    );
  }
}
