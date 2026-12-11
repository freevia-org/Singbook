import 'dart:convert';
import 'dart:io';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:singbook/data/library_repository.dart';
import 'package:singbook/domain/chordpro.dart';
import 'package:singbook/domain/models.dart' show SongDocument;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:singbook/providers/extra/cdcat.dart';
import 'package:singbook/providers/provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late ProviderTransport transport;
  late CdcatProvider provider;
  late List<Uri> requests;
  late List<Map<String, dynamic>> credits;
  setUp(() {
    requests = [];
    credits = [
      {
        'role': 'artist',
        'artist': {'name': 'Artist'},
      },
    ];
    transport = ProviderTransport(
      hostInterval: Duration.zero,
      maxRetries: 0,
      client: MockClient((request) async {
        requests.add(request.url);
        final data = request.url.path.endsWith('/search')
            ? {
                'results': [
                  {
                    'type': 'track',
                    'id': 42,
                    'title': 'Song',
                    'image_url': 'https://excluded.example/art',
                  },
                ],
              }
            : {
                'id': 42,
                'title': 'Song',
                'album_id': 9,
                'duration': 123,
                'album': {
                  'title': 'Album',
                  'byline': {
                    'artists': [
                      {'name': 'Wrong'},
                    ],
                  },
                },
                'credits': credits,
                'lyrics': 'excluded lyric content',
                'image_url': 'https://excluded.example/art',
              };
        return http.Response(jsonEncode({'success': true, 'data': data}), 200);
      }),
    );
    provider = CdcatProvider(transport, interval: Duration.zero);
  });
  tearDown(() async => transport.close());

  test(
    'fallback shares the five-detail budget with rejected primary rows',
    () async {
      final seen = <Uri>[];
      final fixture = ProviderTransport(
        hostInterval: Duration.zero,
        maxRetries: 0,
        client: MockClient((req) async {
          seen.add(req.url);
          final search = req.url.path.endsWith('/search');
          final data = search
              ? {
                  'results': req.url.queryParameters['q'] == 'Song Artist'
                      ? [
                          for (var id = 1; id <= 5; id++)
                            {'type': 'track', 'id': id, 'title': 'Other'},
                        ]
                      : [
                          {'type': 'track', 'id': 6, 'title': 'Song'},
                        ],
                }
              : {
                  'id': int.parse(req.url.pathSegments.last),
                  'title': 'Other',
                  'credits': [],
                };
          return http.Response(
            jsonEncode({'success': true, 'data': data}),
            200,
          );
        }),
      );
      try {
        final p = CdcatProvider(fixture, interval: Duration.zero);
        expect(await p.search('Song Artist'), isEmpty);
        expect(seen.where((u) => u.path.endsWith('/search')), hasLength(2));
        expect(seen.where((u) => !u.path.endsWith('/search')), hasLength(5));
      } finally {
        await fixture.close();
      }
    },
  );

  test(
    'fallback follows unusable primary rows and keeps bounded requests',
    () async {
      for (final pending in [true, false]) {
        final seen = <Uri>[];
        final fixture = ProviderTransport(
          hostInterval: Duration.zero,
          maxRetries: 0,
          client: MockClient((req) async {
            seen.add(req.url);
            final isSearch = req.url.path.endsWith('/search');
            final primary = req.url.queryParameters['q'] == 'Song Artist';
            final data = isSearch
                ? {
                    'results': primary
                        ? [
                            {
                              'type': 'track',
                              'id': 42,
                              'title': 'Other',
                              'is_pending': pending,
                            },
                          ]
                        : [
                            {'type': 'track', 'id': 43, 'title': 'Song'},
                          ],
                  }
                : {
                    'id': req.url.path.endsWith('/42') ? 42 : 43,
                    'title': req.url.path.endsWith('/42') ? 'Other' : 'Song',
                    'credits': req.url.path.endsWith('/42')
                        ? []
                        : [
                            {
                              'role': 'artist',
                              'artist': {'name': 'Artist'},
                            },
                          ],
                  };
            return http.Response(
              jsonEncode({'success': true, 'data': data}),
              200,
            );
          }),
        );
        try {
          final p = CdcatProvider(fixture, interval: Duration.zero);
          expect((await p.search('Song Artist')).single.id, '43');
          expect(seen.where((u) => u.path.endsWith('/search')), hasLength(2));
          expect(seen.length, pending ? 3 : 4);
        } finally {
          await fixture.close();
        }
      }
    },
  );

  test(
    'contextual title lookup does not issue incomplete identity searches',
    () async {
      final seen = <Uri>[];
      final fixture = ProviderTransport(
        hostInterval: Duration.zero,
        maxRetries: 0,
        client: MockClient((req) async {
          seen.add(req.url);
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {'results': []},
            }),
            200,
          );
        }),
      );
      try {
        final p = CdcatProvider(fixture, interval: Duration.zero);
        expect(
          await p.searchForSelection(
            const SongCandidate(
              providerId: 'other',
              id: '1',
              title: 'Unknown Title',
              artist: 'Artist',
            ),
            fallbackQuery: 'Unknown Title Artist',
          ),
          isEmpty,
        );
        expect(seen, isEmpty);
      } finally {
        await fixture.close();
      }
    },
  );

  test(
    'fallback fails closed for a qualified title without proven alias',
    () async {
      final seen = <Uri>[];
      final fixture = ProviderTransport(
        hostInterval: Duration.zero,
        maxRetries: 0,
        client: MockClient((req) async {
          seen.add(req.url);
          return http.Response(
            jsonEncode({
              'success': true,
              'data': {
                'results': [
                  if (req.url.queryParameters['q'] == 'Plastic Stars')
                    {
                      'type': 'track',
                      'id': 1855,
                      'title': 'Plastic Stars(feat. 初音ミク)',
                    },
                ],
              },
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );
      try {
        final p = CdcatProvider(fixture, interval: Duration.zero);
        expect(await p.search('Plastic Stars Tsubusare BOZZ'), isEmpty);
        expect(seen, hasLength(3));
      } finally {
        await fixture.close();
      }
    },
  );

  test(
    'bounded title fallback requires the full track performer identity',
    () async {
      final seen = <Uri>[];
      final fixture = ProviderTransport(
        hostInterval: Duration.zero,
        maxRetries: 0,
        client: MockClient((req) async {
          seen.add(req.url);
          final search = req.url.path.endsWith('/search');
          final title = req.url.queryParameters['q'];
          final data = search
              ? {
                  'results': title == 'Plastic Stars'
                      ? [
                          {
                            'type': 'track',
                            'id': 1855,
                            'title': 'Plastic Stars',
                          },
                        ]
                      : [],
                }
              : {
                  'id': 1855,
                  'title': 'Plastic Stars',
                  'credits': [
                    {
                      'role': 'artist',
                      'artist': {'name': 'Tsubusare BOZZ'},
                    },
                  ],
                };
          return http.Response(
            jsonEncode({'success': true, 'data': data}),
            200,
          );
        }),
      );
      try {
        final p = CdcatProvider(fixture, interval: Duration.zero);
        expect(
          (await p.search('Plastic Stars Tsubusare BOZZ')).single.id,
          '1855',
        );
        expect(
          seen
              .where((u) => u.path.endsWith('/search'))
              .map((u) => u.queryParameters['q']),
          [
            'Plastic Stars Tsubusare BOZZ',
            'Plastic Stars Tsubusare',
            'Plastic Stars',
          ],
        );
        expect(seen.length, 4);
        seen.clear();
        expect(await p.search('Plastic Stars Wrong BOZZ'), isEmpty);
        expect(seen.length, 4);
      } finally {
        await fixture.close();
      }
    },
  );

  test(
    'search resolves explicit track performer and retains only catalog facts',
    () async {
      final found = await provider.search('Song');
      expect(found.single.artist, 'Artist');
      final result = await provider.resolve(found.single);
      expect(result.body, isEmpty);
      expect(result.attribution, contains('CDCat'));
      final serialized = jsonEncode(result.toJson());
      expect(serialized, contains('CC BY-SA 4.0'));
      expect(serialized, isNot(contains('excluded lyric content')));
      expect(serialized, isNot(contains('excluded.example')));
      expect(requests.every((uri) => uri.host == 'api.cdcat.net'), isTrue);
    },
  );
  test('missing performer never borrows album artist', () async {
    credits = [
      {
        'role': 'composer',
        'artist': {'name': 'Composer'},
      },
    ];
    expect(await provider.search('Song'), isEmpty);
  });
  test(
    'cross-provider resolution checks artist and refuses ambiguous identity',
    () async {
      const other = SongCandidate(
        providerId: 'other',
        id: 'a',
        title: 'Song',
        artist: 'Wrong',
      );
      await expectLater(
        provider.resolve(other),
        throwsA(
          isA<ProviderException>().having(
            (e) => e.code,
            'code',
            'identity_mismatch',
          ),
        ),
      );
    },
  );
  test('source URL must be exact and validated before network', () async {
    const c = SongCandidate(
      providerId: 'cdcat',
      id: '42',
      title: 'Song',
      artist: 'Artist',
      url: 'https://evil.example/',
    );
    await expectLater(
      provider.resolve(c),
      throwsA(
        isA<ProviderException>().having(
          (e) => e.code,
          'code',
          'invalid_selection',
        ),
      ),
    );
    expect(requests, isEmpty);
  });

  test(
    'conflicting album or duration never enriches a different edition',
    () async {
      for (final other in [
        const SongCandidate(
          providerId: 'other',
          id: 'a',
          title: 'Song',
          artist: 'Artist',
          album: 'Different Album',
        ),
        const SongCandidate(
          providerId: 'other',
          id: 'a',
          title: 'Song',
          artist: 'Artist',
          durationSeconds: 180,
        ),
      ]) {
        await expectLater(
          provider.resolve(other),
          throwsA(
            isA<ProviderException>().having(
              (e) => e.code,
              'code',
              'identity_mismatch',
            ),
          ),
        );
      }
    },
  );
  test('off-host redirect is refused before requesting target', () async {
    final urls = <Uri>[];
    final blocked = ProviderTransport(
      hostInterval: Duration.zero,
      maxRetries: 0,
      client: MockClient((req) async {
        urls.add(req.url);
        return http.Response(
          '',
          302,
          headers: {'location': 'https://evil.example/track'},
        );
      }),
    );
    try {
      final p = CdcatProvider(blocked, interval: Duration.zero);
      await expectLater(p.search('Song'), throwsA(isA<ProviderException>()));
      expect(urls, hasLength(1));
      expect(urls.single.host, 'api.cdcat.net');
    } finally {
      await blocked.close();
    }
  });
  test(
    'source credit and license survive SQLite and ChordPro round trips',
    () async {
      final result = await provider.resolve(
        (await provider.search('Song')).single,
      );
      final dir = await Directory.systemTemp.createTemp('cdcat-fixture-');
      final path = '${dir.path}/test.sqlite';
      var repo = await LibraryRepository.open(
        path: path,
        factory: databaseFactoryFfi,
      );
      try {
        final song = SongDocument(
          id: 'test-cdcat',
          title: 'Song',
          artist: 'Artist',
          body: 'A fixture lyric',
          sources: [result],
        );
        await repo.saveSong(song);
        await repo.close();
        repo = await LibraryRepository.open(
          path: path,
          factory: databaseFactoryFfi,
        );
        final reopened = (await repo.listSongs()).single;
        expect(reopened.sources.single.toJson(), result.toJson());
        final portable = ChordProCodec().decode(
          ChordProCodec().encode(reopened),
        );
        expect(portable.sources.single.toJson(), result.toJson());
        final encoded = jsonEncode(portable.toJson());
        expect(encoded, contains('CC BY-SA 4.0'));
        expect(encoded, isNot(contains('excluded.example')));
        expect(encoded, isNot(contains('excluded lyric content')));
      } finally {
        await repo.close();
        await dir.delete(recursive: true);
      }
    },
  );
  test('two indistinguishable editions do not resolve arbitrarily', () async {
    final ambiguous = ProviderTransport(
      hostInterval: Duration.zero,
      maxRetries: 0,
      client: MockClient((req) async {
        final isSearch = req.url.path.endsWith('/search');
        final id = isSearch ? 0 : int.parse(req.url.pathSegments.last);
        final data = isSearch
            ? {
                'results': [
                  {'type': 'track', 'id': 42, 'title': 'Song'},
                  {'type': 'track', 'id': 43, 'title': 'Song'},
                ],
              }
            : {
                'id': id,
                'title': 'Song',
                'album_id': 9,
                'duration': 123,
                'album': {'title': 'Album'},
                'credits': [
                  {
                    'role': 'artist',
                    'artist': {'name': 'Artist'},
                  },
                ],
              };
        return http.Response(jsonEncode({'success': true, 'data': data}), 200);
      }),
    );
    try {
      final p = CdcatProvider(ambiguous, interval: Duration.zero);
      const selection = SongCandidate(
        providerId: 'other',
        id: 'a',
        title: 'Song',
        artist: 'Artist',
      );
      await expectLater(
        p.resolve(selection),
        throwsA(
          isA<ProviderException>().having(
            (e) => e.code,
            'code',
            'identity_mismatch',
          ),
        ),
      );
    } finally {
      await ambiguous.close();
    }
  });
  test('same performer credited in two roles is deduplicated by ID', () async {
    credits = [
      {
        'role': 'artist',
        'artist': {'id': 12, 'name': 'Artist'},
      },
      {
        'role': 'vocals',
        'artist': {'id': 12, 'name': 'Artist'},
      },
    ];
    final result = await provider.resolve(
      (await provider.search('Song')).single,
    );
    expect(result.candidate.artist, 'Artist');
    final entries = ((result.metadata['cdcat'] as Map)['credits'] as List);
    expect(entries.map((e) => e['role']), ['artist', 'vocals']);
  });
  test('distinct IDs with equal names are not collapsed', () async {
    credits = [
      {
        'role': 'artist',
        'artist': {'id': 12, 'name': 'Artist'},
      },
      {
        'role': 'vocals',
        'artist': {'id': 13, 'name': 'Artist'},
      },
    ];
    expect(await provider.search('Song'), isEmpty);
  });
}
