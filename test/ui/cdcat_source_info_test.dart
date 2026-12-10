import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:singbook/application/app_controller.dart';
import 'package:singbook/data/library_repository.dart';
import 'package:singbook/domain/cdcat_release_track_metadata.dart';
import 'package:singbook/domain/models.dart';
import 'package:singbook/l10n/generated/app_localizations.dart';
import 'package:singbook/providers/core/service.dart';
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

const _url = 'https://api.cdcat.net/v1/tracks/42';
const _track = SongCandidate(
  providerId: 'cdcat',
  id: '42',
  title: 'A Song',
  artist: 'A Performer',
  url: _url,
);
const _otherTrack = SongCandidate(
  providerId: 'cdcat',
  id: '43',
  title: 'A Song',
  artist: 'A Performer',
);
const _aliasTrack = SongCandidate(
  providerId: 'cdcat',
  id: '42',
  title: 'Синя’Луна (Blue Moon)',
  artist: 'A Performer',
  url: _url,
);
const _ordinarySource = SourceResult(
  candidate: SongCandidate(
    providerId: 'fixture',
    id: 'ordinary',
    title: 'A Song',
    artist: 'A Performer',
    url: 'https://fixture.example/chart/ordinary',
  ),
  body: 'Local body',
  attribution: 'Ordinary attribution',
);
const _rawSource = SourceResult(
  candidate: _track,
  body: '',
  attribution: 'UNTRUSTED ATTRIBUTION',
);

Map<String, Object> _envelope({String title = 'A Song', bool forged = false}) {
  final projection = jsonEncode({
    'version': 1,
    'providerId': 'cdcat',
    'sourceId': 'cdcat:42',
    'candidate': {
      'id': '42',
      'title': title,
      'artist': 'A Performer',
      'url': forged ? 'https://untrusted.example/track/42' : _url,
    },
    'metadata': {
      'identityScope': 'releaseTrack',
      'metadataOnly': true,
      'cdcat': {
        'trackId': '42',
        'credits': [
          {'role': 'artist', 'name': 'A Performer'},
          {
            'role': 'composer',
            'name': forged ? 'FORGED COMPOSER' : 'A Composer',
          },
        ],
      },
    },
    'rights': {
      'source': 'cdcat',
      'sourceId': '42',
      'sourceUrl': _url,
      'license': 'CC BY-SA 4.0',
      'licenseUrl': 'https://creativecommons.org/licenses/by-sa/4.0/',
      'attribution': 'CDCat contributors',
      'scope': 'catalog metadata; excludes lyrics and artwork',
    },
    'attribution': 'CDCat contributors — $_url',
    'retrievedAt': '2026-12-10T00:00:00.000Z',
    'matchKind': 'sameSong',
    'matchReason': 'same_song',
  });
  return {
    'version': 1,
    'verification': 'unverified',
    'projectionJson': projection,
    'projectionSha256': sha256.convert(utf8.encode(projection)).toString(),
  };
}

void main() {
  sqfliteFfiInit();

  testWidgets(
    'Song Info shows one scoped CDCat projection from the saved chart',
    (tester) async {
      final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('cdcat-info-'),
      ))!;
      addTearDown(() => dir.delete(recursive: true));
      final path = '${dir.path}/library.sqlite';
      final setup = (await tester.runAsync(() async {
        final writer = await LibraryRepository.open(
          path: path,
          factory: databaseFactoryFfi,
        );
        try {
          for (final (id, selection, envelope) in [
            ('valid', _track, _envelope()),
            ('alias', _aliasTrack, _envelope(title: 'Синя-Луна (Blue Moon)')),
            ('edited', _track, _envelope()),
            ('other-release', _otherTrack, _envelope()),
            ('forged', _track, _envelope(forged: true)),
            ('raw-only', _track, null),
          ]) {
            await writer.saveSong(
              SongDocument(
                id: id,
                title: selection.title,
                artist: selection.artist,
                body: 'Local body',
                selectedRecording: selection,
                sources: const [_ordinarySource, _rawSource, _rawSource],
                extra: {CdcatReleaseTrackMetadata.extraKey: ?envelope},
              ),
            );
          }
        } finally {
          await writer.close();
        }
        final repo = await LibraryRepository.open(
          path: path,
          factory: databaseFactoryFfi,
        );
        final app = AppController(
          repository: repo,
          discovery: SourceDiscoveryService([]),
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

      final valid = (await tester.runAsync(
        () => controller.loadSongInfo('valid'),
      ))!.sources;
      expect(valid, hasLength(2));
      final ordinary = valid.singleWhere((s) => !s.isCdcat);
      expect(ordinary.attribution, 'Ordinary attribution');
      expect(ordinary.url, _ordinarySource.candidate.url);
      final cdcat = valid.singleWhere((s) => s.isCdcat);
      expect(cdcat.cdcatTrackId, '42');
      expect(cdcat.url, _url);
      expect(cdcat.attribution, 'CDCat contributors');
      expect(cdcat.cdcatMetadataUnverified, isTrue);
      expect(cdcat.matchReason, isNull);
      expect(cdcat.cdcatCredits, [
        (role: 'artist', name: 'A Performer'),
        (role: 'composer', name: 'A Composer'),
      ]);

      final alias = (await tester.runAsync(
        () => controller.loadSongInfo('alias'),
      ))!.sources.singleWhere((s) => s.isCdcat);
      expect(alias.cdcatTrackId, cdcat.cdcatTrackId);
      expect(alias.cdcatCredits, cdcat.cdcatCredits);
      expect(alias.cdcatMetadataUnverified, isTrue);

      for (final id in ['other-release', 'forged', 'raw-only']) {
        final info = (await tester.runAsync(
          () => controller.loadSongInfo(id),
        ))!;
        expect(info.sources, hasLength(1), reason: id);
        expect(info.sources.single.isCdcat, isFalse, reason: id);
      }

      await tester.runAsync(() async {
        Future<void> edit(String title, String artist) async {
          await controller.editSong('edited');
          await controller.saveLyricsEdit(
            '{title: $title}\n{artist: $artist}\n\nLocal body',
          );
          final updated = setup.app.findSong('edited')!;
          expect(updated.title, title);
          expect(updated.artist, artist);
          expect(updated.selectedRecording?.identity, _track.identity);
          expect(updated.extra[CdcatReleaseTrackMetadata.extraKey], isNotNull);
        }

        await edit('A SONG!', 'A Performer');
        expect(
          (await controller.loadSongInfo(
            'edited',
          ))!.sources.where((s) => s.isCdcat),
          hasLength(1),
        );
        await edit('A Different Song', 'A Performer');
        expect(
          (await controller.loadSongInfo(
            'edited',
          ))!.sources.where((s) => s.isCdcat),
          isEmpty,
        );
        await edit('A Song', 'A Different Performer');
        expect(
          (await controller.loadSongInfo(
            'edited',
          ))!.sources.where((s) => s.isCdcat),
          isEmpty,
        );
      });

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showSongInfo(context, controller, 'valid'),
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
      expect(find.text('A Composer'), findsOneWidget);
      expect(find.textContaining('CDCat release track'), findsOneWidget);
      expect(
        find.textContaining('Recording identity is not verified'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Release-track metadata is unverified'),
        findsOneWidget,
      );
      expect(find.textContaining('UNTRUSTED ATTRIBUTION'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
