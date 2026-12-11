import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:singbook/providers/extra/ndl_bundled_snapshot.dart';
import 'package:singbook/ui/ndl_archive_browser_screen.dart';
import 'package:singbook/ui/verse_ui_state.dart';

import 'support/fake_controller.dart';

final _archiveTile = find.byKey(const ValueKey('settings-menu-ndl-archive'));
const _launcherChannel = MethodChannel('plugins.flutter.io/url_launcher');

Future<void> _openArchive(WidgetTester tester) async {
  await tester.scrollUntilVisible(
    _archiveTile,
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
  await tester.tap(_archiveTile.hitTestable());
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'Settings archive reads only on search and opens explicit links',
    (tester) async {
      final controller = FakeUiController(
        (_) => const VerseUiState(activeTab: VerseTab.settings),
      );
      addTearDown(controller.dispose);
      final messenger = tester.binding.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(_launcherChannel, (call) async {
        calls.add(call);
        if (calls.length == 1) return false;
        if (calls.length == 2) throw PlatformException(code: 'no_browser');
        return true;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(_launcherChannel, null),
      );
      const assetChannel = 'flutter/assets';
      final snapshotBytes = await tester.runAsync(
        () => rootBundle.load(NdlBundledSnapshot.assetPath),
      );
      expect(snapshotBytes, isNotNull);
      var snapshotReads = 0;
      messenger.setMockMessageHandler(assetChannel, (message) {
        final path = utf8.decode(
          message!.buffer.asUint8List(
            message.offsetInBytes,
            message.lengthInBytes,
          ),
        );
        if (path == NdlBundledSnapshot.assetPath) {
          snapshotReads++;
          return Future.value(snapshotBytes);
        }
        return messenger.delegate.send(assetChannel, message);
      });
      addTearDown(() => messenger.setMockMessageHandler(assetChannel, null));

      await pumpShell(tester, controller, size: const Size(650, 850));
      final l10n = l10nOf(tester);
      await _openArchive(tester);
      expect(find.byType(NdlArchiveBrowserScreen), findsOneWidget);
      expect(find.text(l10n.ndlArchiveMetadataNotice), findsOneWidget);
      expect(snapshotReads, 0);
      expect(calls, isEmpty);

      final documentation = find.text(l10n.ndlArchiveDocumentation);
      await tester.tap(documentation);
      await tester.pumpAndSettle();
      expect(find.text(l10n.ndlArchiveLinkError), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.tap(documentation);
      await tester.pumpAndSettle();
      expect(find.text(l10n.ndlArchiveLinkError), findsOneWidget);
      expect(snapshotReads, 0);
      for (final call in calls) {
        expect(call.method, 'launch');
        expect(
          call.arguments['url'],
          'https://www.ndl.go.jp/en/dlib/standards/opendataset/',
        );
        expect(call.arguments['useWebView'], false);
      }
      expect(calls, hasLength(2));
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), '産業報国歌');
      expect(snapshotReads, 0);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      const pid = 'info:ndljp/pid/8266886';
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      final resultCount = find.text(l10n.ndlArchiveResultCount(2));
      while (resultCount.evaluate().isEmpty &&
          DateTime.now().isBefore(deadline)) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(snapshotReads, 1);
      expect(resultCount, findsOneWidget);
      expect(calls, hasLength(2));
      final itemLink = find.text(l10n.ndlArchiveOpenItem(pid));
      await tester.scrollUntilVisible(
        itemLink,
        250,
        scrollable: find
            .descendant(
              of: find.byType(ListView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(itemLink.hitTestable());
      await tester.pumpAndSettle();
      expect(calls, hasLength(3));
      expect(calls.last.arguments['url'], 'https://dl.ndl.go.jp/pid/8266886');

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(_archiveTile, findsOneWidget);
      expect(find.byType(NdlArchiveBrowserScreen), findsNothing);
      expect(controller.state.activeTab, VerseTab.settings);
      expect(controller.calls, isEmpty);
    },
    skip: kIsWeb,
  );

  testWidgets('localized archive route follows the shell at large text', (
    tester,
  ) async {
    var state = const VerseUiState(activeTab: VerseTab.settings);
    final controller = FakeUiController((_) => state);
    addTearDown(controller.dispose);
    await pumpShell(
      tester,
      controller,
      locale: const Locale('uk'),
      textScale: 2,
      size: const Size(340, 620),
    );
    await _openArchive(tester);
    expect(find.text('Архів звукозаписів NDL'), findsOneWidget);
    expect(find.byType(BackButton), findsOneWidget);
    expect(tester.takeException(), isNull);

    state = const VerseUiState(activeTab: VerseTab.songs);
    controller.refresh();
    await tester.pumpAndSettle();
    expect(find.byType(NdlArchiveBrowserScreen), findsNothing);
    expect(find.byType(BackButton), findsNothing);
  }, skip: kIsWeb);

  testWidgets('Japanese archive explains the rights scope in Japanese', (
    tester,
  ) async {
    final controller = FakeUiController(
      (_) => const VerseUiState(activeTab: VerseTab.settings),
    );
    addTearDown(controller.dispose);
    await pumpShell(tester, controller, locale: const Locale('ja'));
    await _openArchive(tester);

    expect(find.text('国立国会図書館の歴史的音源'), findsOneWidget);
    expect(find.text('音源のタイトル'), findsOneWidget);
    expect(find.text('アーカイブを検索'), findsOneWidget);
    expect(find.textContaining('パブリックドメインの書誌メタデータ'), findsOneWidget);
    expect(find.textContaining('現在のアクセスや再利用を許諾するものではありません'), findsOneWidget);
  }, skip: kIsWeb);
}
