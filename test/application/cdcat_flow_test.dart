import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:singbook/application/app_controller.dart';
import 'package:singbook/data/library_repository.dart';
import 'package:singbook/domain/chordpro.dart';
import 'package:singbook/providers/core/service.dart';
import 'package:singbook/providers/extra/cdcat.dart';
import 'package:singbook/providers/provider.dart';

const selected = SongCandidate(
  providerId: 'fixture',
  id: 'one',
  title: 'Lantern Map',
  artist: 'June Harbor',
  album: 'Paper Moons',
  durationSeconds: 214,
);

const selectedCdcat = SongCandidate(
  providerId: 'cdcat',
  id: '42',
  title: 'Lantern Map',
  artist: 'June Harbor',
  album: 'Paper Moons',
  durationSeconds: 214,
);

class FixtureProvider implements LyricsProvider {
  @override
  final definition = const ProviderDefinition(
    id: 'fixture',
    name: 'Fixture',
    capabilities: {'catalog', 'lyrics'},
  );
  @override
  Future<List<SongCandidate>> search(
    String query, {
    CancellationToken? cancel,
  }) async => [selected];
  @override
  Future<SourceResult> resolve(
    SongCandidate candidate, {
    CancellationToken? cancel,
  }) async => const SourceResult(
    candidate: selected,
    body:
        'Paper boats drift across the lake\nLanterns light the evening sky\nWe follow all the quiet roads\nUntil the morning birds arrive',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  test(
    'controller rejects foreign CDCat lookup and preserves explicit track credit on save and export',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'cdcat-controller-',
      );
      final path = '${directory.path}/library.sqlite';
      var repo = await LibraryRepository.open(
        path: path,
        factory: databaseFactoryFfi,
      );
      final requests = <Uri>[];
      final transport = ProviderTransport(
        hostInterval: Duration.zero,
        maxRetries: 0,
        client: MockClient((req) async {
          requests.add(req.url);
          expect(req.url.host, 'api.cdcat.net');
          final data = req.url.path.endsWith('/search')
              ? {
                  'results': [
                    {
                      'type': 'track',
                      'id': 42,
                      'title': 'Lantern Map',
                      'image_url': 'https://excluded.example/art',
                    },
                  ],
                }
              : {
                  'id': 42,
                  'title': 'Lantern Map',
                  'album_id': 9,
                  'duration': 214,
                  'album': {'title': 'Paper Moons'},
                  'lyrics': 'excluded source lyrics',
                  'image_url': 'https://excluded.example/art',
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
                };
          return http.Response(
            jsonEncode({'success': true, 'data': data}),
            200,
          );
        }),
      );
      final app = AppController(
        repository: repo,
        discovery: SourceDiscoveryService([
          FixtureProvider(),
          CdcatProvider(transport, interval: Duration.zero),
        ]),
      );
      var disposed = false;
      try {
        await app.initialize();
        app.settings['providers'] = {'fixture': true, 'cdcat': true};
        await app.selectCandidate(selected);
        expect(
          app.results.any((s) => s.candidate.providerId == 'cdcat'),
          false,
        );
        expect(requests, isEmpty);
        await app.selectCandidate(selectedCdcat);
        expect(requests.map((u) => u.path), ['/v1/tracks/42']);
        final source = app.results.singleWhere(
          (s) => s.candidate.providerId == 'cdcat',
        );
        expect(source.extra['metadataOnly'], true);
        expect(source.attribution, contains('CDCat'));
        expect(jsonEncode(source.toJson()), contains('CC BY-SA 4.0'));
        final saved = await app.saveResult();
        final stored = saved.sources.singleWhere(
          (s) => s.candidate.providerId == 'cdcat',
        );
        expect(stored.toJson(), source.toJson());
        final portable = ChordProCodec().decode(ChordProCodec().encode(saved));
        expect(
          portable.sources
              .singleWhere((s) => s.candidate.providerId == 'cdcat')
              .toJson(),
          source.toJson(),
        );
        app.dispose();
        disposed = true;
        await repo.close();
        repo = await LibraryRepository.open(
          path: path,
          factory: databaseFactoryFfi,
        );
        final reopened = (await repo.listSongs()).single;
        final encoded = jsonEncode(reopened.toJson());
        expect(
          reopened.sources
              .singleWhere((s) => s.candidate.providerId == 'cdcat')
              .toJson(),
          source.toJson(),
        );
        expect(encoded, contains('CC BY-SA 4.0'));
        expect(encoded, isNot(contains('excluded source lyrics')));
        expect(encoded, isNot(contains('excluded.example')));
      } finally {
        if (!disposed) app.dispose();
        await transport.close();
        await repo.close();
        await directory.delete(recursive: true);
      }
    },
  );
}
