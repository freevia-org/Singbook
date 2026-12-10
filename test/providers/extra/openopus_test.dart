import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:singbook/data/library_repository.dart';
import 'package:singbook/domain/chordpro.dart';
import 'package:singbook/domain/models.dart' show SongDocument;
import 'package:singbook/providers/extra/openopus.dart';
import 'package:singbook/providers/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late Map<String, dynamic> composer;
  late Map<String, dynamic> work;
  late List<Uri> urls;
  late String success;
  late ProviderTransport transport;
  late OpenOpusProvider provider;
  setUp(() {
    composer = {
      'id': '129',
      'complete_name': 'Robert Schumann',
      'portrait': 'https://excluded.example/portrait',
    };
    work = {
      'id': '15076',
      'title': 'Fantasy in C major, op. 17',
      'subtitle': '',
      'genre': 'Keyboard',
      'lyrics': 'excluded lyrics',
      'image': 'https://excluded.example/image',
    };
    urls = [];
    success = 'true';
    transport = ProviderTransport(
      hostInterval: Duration.zero,
      maxRetries: 0,
      client: MockClient((req) async {
        urls.add(req.url);
        final root = req.url.path.startsWith('/omnisearch/')
            ? {
                'status': {'success': success},
                'results': [
                  {'composer': composer, 'work': work},
                  {'composer': composer, 'work': null},
                ],
              }
            : {
                'status': {'success': success},
                'composer': composer,
                'work': work,
              };
        return http.Response(jsonEncode(root), 200);
      }),
    );
    provider = OpenOpusProvider(transport, interval: Duration.zero);
  });
  tearDown(() async => transport.close());
  test(
    'incomplete composer rows are skipped; all incomplete fails visibly',
    () async {
      final incomplete = {
        'composer': {'id': '145', 'name': 'Beethoven'},
        'work': {'id': '16406', 'title': 'Symphony no. 5'},
      };
      var rows = <Object>[
        incomplete,
        {'composer': composer, 'work': work},
      ];
      final client = ProviderTransport(
        hostInterval: Duration.zero,
        maxRetries: 0,
        client: MockClient(
          (_) async => http.Response(
            jsonEncode({
              'status': {'success': 'true'},
              'results': rows,
            }),
            200,
          ),
        ),
      );
      try {
        final p = OpenOpusProvider(client, interval: Duration.zero);
        final found = await p.search('Symphony');
        expect(found.map((c) => c.id), ['15076']);
        expect(found.single.artist, isEmpty);
        rows = [incomplete];
        await expectLater(
          p.search('Symphony'),
          throwsA(
            isA<ProviderException>()
                .having((e) => e.code, 'code', 'extraction_failed')
                .having(
                  (e) => e.message,
                  'message',
                  'composer_identity_missing',
                ),
          ),
        );
        rows = [
          {
            'composer': {'id': '145', 'complete_name': 42},
            'work': work,
          },
        ];
        await expectLater(
          p.search('Symphony'),
          throwsA(
            isA<ProviderException>().having(
              (e) => e.code,
              'code',
              'invalid_response',
            ),
          ),
        );
        rows = [];
        expect(await p.search('Symphony'), isEmpty);
      } finally {
        await client.close();
      }
    },
  );
  test(
    'composition and composer are not performer, recording, lyrics or portrait',
    () async {
      final result = await provider.resolve(
        (await provider.search('Fantasy in C major')).single,
      );
      expect(provider.definition.enabledByDefault, false);
      expect(result.candidate.artist, isEmpty);
      expect(result.candidate.recordingIds, isEmpty);
      expect(result.candidate.metadata['identityScope'], 'composition');
      expect(result.metadata['composer'], 'Robert Schumann');
      expect(result.metadata['credits'], [
        {'role': 'composer', 'name': 'Robert Schumann'},
      ]);
      expect(result.matchKind, MatchKind.unverified);
      expect(result.body, isEmpty);
      final json = jsonEncode(result.toJson());
      expect(json, isNot(contains('excluded')));
      expect(json, isNot(contains('originalPayload')));
      expect(json, contains('CC0 1.0'));
      expect(urls.every((u) => u.host == 'api.openopus.org'), isTrue);
    },
  );
  test(
    'never enriches a foreign selection and does not search automatically',
    () async {
      const foreign = SongCandidate(
        providerId: 'other',
        id: '1',
        title: 'Fantasy in C major, op. 17',
        artist: 'Robert Schumann',
      );
      expect(
        await provider.searchForSelection(foreign, fallbackQuery: 'Fantasy'),
        isEmpty,
      );
      expect(provider.canReuseSearchForSelection(foreign, []), false);
      await expectLater(
        provider.resolve(foreign),
        throwsA(isA<ProviderException>()),
      );
      expect(urls, isEmpty);
    },
  );
  test(
    'invalid id, URL, query path and forged performer fail before HTTP',
    () async {
      for (final q in ['../evil', '%2e%2e', 'https://evil', r'a\b', '..']) {
        expect(await provider.search(q), isEmpty);
      }
      for (final c in [
        const SongCandidate(
          providerId: 'openopus',
          id: '../1',
          title: 'x',
          artist: '',
        ),
        const SongCandidate(
          providerId: 'openopus',
          id: '1',
          title: 'x',
          artist: 'forged',
        ),
        const SongCandidate(
          providerId: 'openopus',
          id: '1',
          title: 'x',
          artist: '',
          url: 'https://evil.example/',
        ),
      ]) {
        await expectLater(
          provider.resolve(c),
          throwsA(isA<ProviderException>()),
        );
      }
      expect(urls, isEmpty);
    },
  );
  test('HTTP 200 API error is not accepted', () async {
    success = 'false';
    await expectLater(
      provider.search('Fantasy'),
      throwsA(
        isA<ProviderException>().having((e) => e.code, 'code', 'unavailable'),
      ),
    );
  });
  test('oversized result count and rate limiting remain bounded', () async {
    for (final overLimit in [true, false]) {
      var requests = 0;
      final limited = ProviderTransport(
        hostInterval: Duration.zero,
        maxRetries: 0,
        client: MockClient((req) async {
          requests++;
          return overLimit
              ? http.Response(
                  jsonEncode({
                    'status': {'success': 'true'},
                    'results': List.filled(101, {'work': null}),
                  }),
                  200,
                )
              : http.Response('', 429);
        }),
      );
      try {
        await expectLater(
          OpenOpusProvider(limited, interval: Duration.zero).search('Fantasy'),
          throwsA(
            isA<ProviderException>().having(
              (e) => e.code,
              'code',
              overLimit ? 'invalid_response' : 'rate_limited',
            ),
          ),
        );
        expect(requests, 1);
      } finally {
        await limited.close();
      }
    }
  });
  test('detail work and composer identity mismatches fail closed', () async {
    final c = (await provider.search('Fantasy')).single;
    for (final mutation in [
      () => work['id'] = '9',
      () => work['title'] = 'Other',
      () => composer['id'] = '9',
      () => composer['complete_name'] = 'Other',
    ]) {
      mutation();
      await expectLater(provider.resolve(c), throwsA(isA<ProviderException>()));
      work['id'] = '15076';
      work['title'] = 'Fantasy in C major, op. 17';
      composer['id'] = '129';
      composer['complete_name'] = 'Robert Schumann';
    }
  });
  test('cancellation before request prevents HTTP', () async {
    final token = CancellationToken()..cancel();
    await expectLater(
      provider.search('Fantasy', cancel: token),
      throwsA(
        isA<ProviderException>().having((e) => e.code, 'code', 'cancelled'),
      ),
    );
    expect(urls, isEmpty);
  });
  test(
    'attribution and composition provenance survive SQLite and ChordPro',
    () async {
      final result = await provider.resolve(
        (await provider.search('Fantasy')).single,
      );
      final dir = await Directory.systemTemp.createTemp('openopus-fixture-');
      final path = '${dir.path}/test.sqlite';
      var repo = await LibraryRepository.open(
        path: path,
        factory: databaseFactoryFfi,
      );
      try {
        await repo.saveSong(
          SongDocument(
            id: 'test',
            title: result.candidate.title,
            artist: '',
            body: '',
            sources: [result],
          ),
        );
        await repo.close();
        repo = await LibraryRepository.open(
          path: path,
          factory: databaseFactoryFfi,
        );
        final loaded = (await repo.listSongs()).single;
        final exported = ChordProCodec().decode(ChordProCodec().encode(loaded));
        expect(loaded.sources.single.toJson(), result.toJson());
        expect(exported.sources.single.toJson(), result.toJson());
      } finally {
        await repo.close();
        await dir.delete(recursive: true);
      }
    },
  );
  test('cross-host redirect is refused', () async {
    final seen = <Uri>[];
    final blocked = ProviderTransport(
      hostInterval: Duration.zero,
      maxRetries: 0,
      client: MockClient((req) async {
        seen.add(req.url);
        return http.Response(
          '',
          302,
          headers: {'location': 'https://evil.example/'},
        );
      }),
    );
    try {
      await expectLater(
        OpenOpusProvider(blocked, interval: Duration.zero).search('Fantasy'),
        throwsA(isA<ProviderException>()),
      );
      expect(seen, hasLength(1));
    } finally {
      await blocked.close();
    }
  });
  test('same-host redirects cannot leave documented read endpoint', () async {
    final seen = <Uri>[];
    final transport = ProviderTransport(
      hostInterval: Duration.zero,
      maxRetries: 0,
      client: MockClient((req) async {
        seen.add(req.url);
        return http.Response(
          '',
          302,
          headers: {'location': '/different/path?secret=hidden'},
        );
      }),
    );
    addTearDown(transport.close);
    await expectLater(
      OpenOpusProvider(transport, interval: Duration.zero).search('Fantasy'),
      throwsA(
        isA<ProviderException>().having((e) => e.code, 'code', 'redirect'),
      ),
    );
    expect(seen, hasLength(1));
    expect(seen.single.path, startsWith('/omnisearch/'));
  });
}
