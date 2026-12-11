import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:singbook/providers/extra/open_catalogs.dart';
import 'package:singbook/providers/provider.dart';

void main() {
  SongCandidate candidate({
    String id = '/songs/example/',
    String title = 'Example',
    String artist = 'Sean McGrath',
    String url = 'https://seanmcgrathmusic.com/songs/example/',
  }) => SongCandidate(
    providerId: 'seanmcgrathmusic',
    id: id,
    title: title,
    artist: artist,
    url: url,
  );

  test('rejects saved ID and URL disagreement before fetching', () async {
    var calls = 0;
    final transport = ProviderTransport(
      client: MockClient((_) async {
        calls++;
        return http.Response('', 200);
      }),
      hostInterval: Duration.zero,
    );
    addTearDown(transport.close);
    await expectLater(
      SeanMcGrathProvider(transport).resolve(candidate(id: '/songs/other/')),
      throwsA(
        isA<ProviderException>().having(
          (e) => e.code,
          'code',
          'identity_mismatch',
        ),
      ),
    );
    expect(calls, 0);
  });
  test('rejects conflicting page title before reading the file', () async {
    var calls = 0;
    final transport = ProviderTransport(
      client: MockClient((_) async {
        calls++;
        return http.Response(
          '<h1>Other</h1><a href="/assets/chordpro/example.pro">ChordPro</a>',
          200,
        );
      }),
      hostInterval: Duration.zero,
    );
    addTearDown(transport.close);
    await expectLater(
      SeanMcGrathProvider(transport).resolve(candidate()),
      throwsA(
        isA<ProviderException>().having(
          (e) => e.code,
          'code',
          'identity_mismatch',
        ),
      ),
    );
    expect(calls, 1);
  });
  test('rejects a linked file with a different explicit title', () async {
    final transport = ProviderTransport(
      client: MockClient(
        (r) async => r.url.path.endsWith('.pro')
            ? http.Response('{title:Other}\n[C]Synthetic words', 200)
            : http.Response(
                '<h1>Example</h1><a href="/assets/chordpro/other.pro">ChordPro</a>',
                200,
              ),
      ),
      hostInterval: Duration.zero,
    );
    addTearDown(transport.close);
    await expectLater(
      SeanMcGrathProvider(transport).resolve(candidate()),
      throwsA(
        isA<ProviderException>().having(
          (e) => e.code,
          'code',
          'identity_mismatch',
        ),
      ),
    );
  });
  test('requires either page or file title as identity evidence', () async {
    final transport = ProviderTransport(
      client: MockClient(
        (r) async => r.url.path.endsWith('.pro')
            ? http.Response('[C]Synthetic words', 200)
            : http.Response(
                '<a href="/assets/chordpro/example.pro">ChordPro</a>',
                200,
              ),
      ),
      hostInterval: Duration.zero,
    );
    addTearDown(transport.close);
    await expectLater(
      SeanMcGrathProvider(transport).resolve(candidate()),
      throwsA(
        isA<ProviderException>().having(
          (e) => e.code,
          'code',
          'identity_mismatch',
        ),
      ),
    );
  });
  test(
    'keeps legacy identity when a page supplies the title and file omits it',
    () async {
      final paths = <String>[];
      final transport = ProviderTransport(
        client: MockClient((r) async {
          paths.add(r.url.path);
          return r.url.path.endsWith('.pro')
              ? http.Response('[C]Synthetic words', 200)
              : http.Response(
                  '<h1>Example</h1><a href="/assets/chordpro/example.pro">ChordPro</a>',
                  200,
                );
        }),
        hostInterval: Duration.zero,
      );
      addTearDown(transport.close);
      final result = await SeanMcGrathProvider(transport).resolve(candidate());
      expect(result.candidate.id, '/songs/example/');
      expect(result.extra['rights']['license'], 'CC BY 4.0');
      expect(paths, [
        '/songs_and_poems/example/',
        '/assets/chordpro/example.pro',
      ]);
    },
  );
  test('rejects a conflicting BOM-prefixed file title', () async {
    final transport = ProviderTransport(
      client: MockClient(
        (r) async => r.url.path.endsWith('.pro')
            ? http.Response(
                '\uFEFF  {title: Other}\n[C]Synthetic words',
                200,
                headers: {'content-type': 'text/plain; charset=utf-8'},
              )
            : http.Response(
                '<h1>Example</h1><a href="/assets/chordpro/example.pro">ChordPro</a>',
                200,
              ),
      ),
      hostInterval: Duration.zero,
    );
    addTearDown(transport.close);
    await expectLater(
      SeanMcGrathProvider(transport).resolve(candidate()),
      throwsA(
        isA<ProviderException>().having(
          (e) => e.code,
          'code',
          'identity_mismatch',
        ),
      ),
    );
  });
  test('does not interpret a mid-song title directive as the header', () async {
    final transport = ProviderTransport(
      client: MockClient(
        (r) async => r.url.path.endsWith('.pro')
            ? http.Response(
                '{title: Example}\n\n[C]Synthetic words\n{title: Body annotation}',
                200,
              )
            : http.Response(
                '<h1>Example</h1><a href="/assets/chordpro/example.pro">ChordPro</a>',
                200,
              ),
      ),
      hostInterval: Duration.zero,
    );
    addTearDown(transport.close);
    final result = await SeanMcGrathProvider(transport).resolve(candidate());
    expect(result.body, contains('{title: Body annotation}'));
  });
}
