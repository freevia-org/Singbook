import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:singbook/application/app_controller.dart';
import 'package:singbook/data/library_repository.dart';
import 'package:singbook/domain/chordpro.dart';
import 'package:singbook/domain/cdcat_release_track_metadata.dart';
import 'package:singbook/providers/core/service.dart';
import 'package:singbook/providers/extra/cdcat.dart';
import 'package:singbook/providers/provider.dart';
import 'package:singbook/providers/source_catalog.dart';
import 'package:singbook/providers/source_catalog_client.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'cdcat_controller_acceptance_test.dart' as acceptance;
import 'cdcat_flow_test.dart' as flow;

const _key = 'cdcatReleaseTrackMetadata';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  test(
    'accepted track persists across a selection change and SQLite reopen',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'cdcat-metadata-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final path = '${directory.path}/library.sqlite';
      final repository = await LibraryRepository.open(
        path: path,
        factory: databaseFactoryFfi,
      );
      final transport = ProviderTransport(
        hostInterval: Duration.zero,
        maxRetries: 0,
        client: MockClient((req) async {
          expect(req.url.host, 'api.cdcat.net');
          expect(req.url.path, '/v1/tracks/42');
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {
                'id': 42,
                'title': 'Lantern Map',
                'album_id': 9,
                'duration': 214,
                'album': {'title': 'Paper Moons'},
                'credits': [
                  {
                    'role': 'artist',
                    'artist': {'id': 8, 'name': 'June Harbor'},
                  },
                  {
                    'role': 'composer',
                    'artist': {'id': 9, 'name': 'J. Composer'},
                  },
                ],
                'lyrics': 'excluded lyrics',
                'image_url': 'https://excluded.example/art',
              },
            }),
            200,
          );
        }),
      );
      final provider = CdcatProvider(transport, interval: Duration.zero);
      final donor = flow.FixtureProvider();
      final baseCatalog = acceptance.catalog(1).toJson();
      final runtime =
          SourceCatalogRuntime(
            builtins: [provider, donor],
            createProvider: (_) => throw StateError('unexpected'),
          )..apply(
            SourceCatalog.fromJson({
              ...baseCatalog,
              'sources': [
                ...(baseCatalog['sources'] as List),
                {
                  'id': 'fixture',
                  'name': 'Fixture',
                  'adapter': 'builtin',
                  'status': 'active',
                  'revision': 1,
                  'capabilities': ['catalog', 'lyrics'],
                  'enabledByDefault': true,
                  'accessMode': 'publicApi',
                  'website': 'https://example.com/',
                  'hosts': ['example.com'],
                },
              ],
            }),
          );
      final service = SourceDiscoveryService([provider, donor]);
      final app = AppController(repository: repository, discovery: service);
      late final Map<String, Object> expected;
      try {
        await app.initialize();
        service.catalogClient = SourceCatalogClient(
          runtime: runtime,
          transport: transport,
          loadBundled: () async => '',
          readCache: () async => null,
          writeCache: (_) async {},
        );
        app.settings['providers'] = {'cdcat': true, 'fixture': true};
        await app.selectCandidate(flow.selectedCdcat);
        final acceptance = app.captureCdcatAcceptance();
        expect(acceptance, isNotNull);
        expected = {
          'version': 1,
          'verification': 'unverified',
          'projectionJson': acceptance!.projectionJson,
          'projectionSha256': acceptance.projectionSha256,
        };
        final donorSource = app.results.singleWhere(
          (r) => r.candidate.providerId == 'fixture',
        );
        final explicitDonor = await app.saveResult(source: donorSource);
        expect(explicitDonor.extra, isNot(contains(_key)));

        final save = app.saveResult();
        final newSelection = app.selectCandidate(flow.selected);
        expect(app.captureCdcatAcceptance(), isNull);
        final saved = await save;
        await newSelection;
        expect(saved.selectedRecording?.identity, flow.selectedCdcat.identity);
        expect(saved.extra[_key], expected);
        final parsed = CdcatReleaseTrackMetadata.tryParse(saved.extra[_key]);
        expect(parsed, isNotNull);
        expect(parsed!.matchesSelection(saved.selectedRecording), isTrue);
        expect(parsed.credits.any((credit) => credit.name == 'J. Composer'), isTrue);
        expect(
          ChordProCodec().decode(ChordProCodec().encode(saved)).extra[_key],
          expected,
        );
        expect(acceptance.projectionJson, contains('J. Composer'));
        expect(acceptance.projectionJson, isNot(contains('excluded')));
      } finally {
        app.dispose();
        await transport.close();
        await repository.close();
      }

      final reopened = await LibraryRepository.open(
        path: path,
        factory: databaseFactoryFfi,
      );
      try {
        final song = (await reopened.listSongs()).single;
        expect(song.extra[_key], expected);
      } finally {
        await reopened.close();
      }
    },
  );
}
