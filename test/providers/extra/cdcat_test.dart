import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:singbook/providers/extra/cdcat.dart';
import 'package:singbook/providers/provider.dart';

void main() {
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
}
