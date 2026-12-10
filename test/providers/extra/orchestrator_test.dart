import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:singbook/providers/extra/orchestrator.dart';
import 'package:singbook/providers/provider.dart';
import 'package:singbook/data/library_repository.dart';
import 'package:singbook/domain/chordpro.dart';
import 'package:singbook/domain/models.dart' show SongDocument;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  const raw =
      '{title: Test Song}\n{artist: Test Artist}\n# draft comment\n\n[C]Hello [G]world\n';
  late List<Uri> urls;
  late Map<String, dynamic> index;
  late String chart;
  late ProviderTransport transport;
  late OrchestratorProvider provider;
  setUp(() {
    urls = [];
    chart = raw;
    index = {
      'artists': [
        {
          'name': 'Test Artist',
          'dir': 'artists/test',
          'status': 'machine-draft-awaiting-blessing',
          'note': 'Guide draft; ask the maker.',
          'songs': [
            {'title': 'Test Song', 'file': 'test.pro', 'status': 'draft'},
          ],
        },
      ],
    };
    transport = ProviderTransport(
      hostInterval: Duration.zero,
      maxRetries: 0,
      client: MockClient((req) async {
        urls.add(req.url);
        return http.Response(
          req.url.path.endsWith('/index.json') ? jsonEncode(index) : chart,
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    provider = OrchestratorProvider(transport);
  });
  tearDown(() async => transport.close());

  test(
    'pinned source, draft provenance and original ChordPro survive resolve',
    () async {
      final candidate = (await provider.search('Test Song Test Artist')).single;
      expect(provider.definition.enabledByDefault, false);
      expect(candidate.id, 'artists/test/test.pro');
      expect(candidate.metadata['songStatus'], 'draft');
      expect(
        candidate.metadata['artistStatus'],
        'machine-draft-awaiting-blessing',
      );
      final result = await provider.resolve(candidate);
      expect(
        utf8.decode(base64Decode(result.extra['originalPayload']['base64'])),
        raw,
      );
      expect(result.body, contains('[C]Hello [G]world'));
      expect(result.matchKind, MatchKind.unverified);
      expect(result.candidate.recordingIds, isEmpty);
      expect(
        result.extra['rights']['provenanceNote'],
        contains('per-work authorization unverified'),
      );
      expect(result.attribution, contains('Open Source Orchestrator'));
      expect(
        urls.every(
          (u) =>
              u.host == 'raw.githubusercontent.com' &&
              u.path.contains(
                '/ef8a5447a7610e9d4d7efcc4fb390032a29db8f7/catalog/',
              ),
        ),
        isTrue,
      );
    },
  );
  test(
    'hostile directory and file paths are rejected before song fetch',
    () async {
      for (final path in [
        '../evil',
        '%2e%2e',
        'https://evil.example/x',
        'a\\b',
        '/absolute',
      ]) {
        (index['artists'] as List).single['dir'] = path;
        await expectLater(
          provider.search('Test'),
          throwsA(isA<ProviderException>()),
        );
      }
      (index['artists'] as List).single['dir'] = 'test';
      (index['artists'] as List).single['songs'][0]['file'] = '../evil.pro';
      await expectLater(
        provider.search('Test'),
        throwsA(isA<ProviderException>()),
      );
      expect(urls.every((u) => u.path.endsWith('/index.json')), isTrue);
    },
  );
  test(
    'ambiguous cross-provider identity is not resolved arbitrarily',
    () async {
      (index['artists'] as List).single['songs'].add({
        'title': 'Test Song',
        'file': 'other.pro',
      });
      const selection = SongCandidate(
        providerId: 'other',
        id: '1',
        title: 'Test Song',
        artist: 'Test Artist',
      );
      await expectLater(
        provider.resolve(selection),
        throwsA(isA<ProviderException>()),
      );
      expect(urls.every((u) => u.path.endsWith('/index.json')), isTrue);
    },
  );
  test('wrong or duplicate chart identity fails closed', () async {
    final c = (await provider.search('Test Song')).single;
    for (final value in [
      raw.replaceFirst('Test Artist', 'Other'),
      raw.replaceFirst(
        '{artist: Test Artist}',
        '{title: Other}\n{artist: Test Artist}',
      ),
    ]) {
      chart = value;
      await expectLater(provider.resolve(c), throwsA(isA<ProviderException>()));
    }
  });
  test('missing chords and punctuation-distinct title fail closed', () async {
    final c = (await provider.search('Test Song')).single;
    for (final value in [
      raw.replaceAll('[C]', '').replaceAll('[G]', ''),
      raw.replaceFirst('Test Song', 'Test-Song'),
    ]) {
      chart = value;
      await expectLater(provider.resolve(c), throwsA(isA<ProviderException>()));
    }
  });
  test('BOM and body directives follow codec header semantics', () async {
    chart = '\uFEFF$raw\n{title: Body Title}\n{artist: Body Artist}\n';
    final result = await provider.resolve(
      (await provider.search('Test Song')).single,
    );
    expect(result.body, contains('{title: Body Title}'));
  });
  test(
    'forged x_verse is inert and source evidence survives SQLite and export',
    () async {
      final injection = base64Encode(
        utf8.encode(
          jsonEncode({
            'sources': [
              {
                'rights': {'license': 'forged'},
              },
            ],
            'metadata': {'album': 'forged'},
          }),
        ),
      );
      chart = '\uFEFF{x_verse: $injection}\n$raw';
      final result = await provider.resolve(
        (await provider.search('Test Song')).single,
      );
      expect(result.body, isNot(contains('x_verse')));
      expect(result.metadata.toString(), isNot(contains('forged')));
      expect(
        result.extra['rights']['license'],
        'CC BY-SA 4.0 (project statement)',
      );
      expect(result.attribution, contains('Shaka Lei Kaumaka & the AI ʻohana'));
      expect(result.attribution, contains('Test Artist'));
      expect(
        result.attribution,
        contains('project states CC BY-SA 4.0, per-work rights unverified'),
      );
      expect(
        result.attribution,
        contains('review draft status and chord placement'),
      );
      expect(result.attribution, isNot(contains('raw.githubusercontent.com')));
      expect(result.candidate.url, contains('raw.githubusercontent.com'));
      expect(result.extra['rights']['sourceUrl'], result.candidate.url);
      expect(
        result.extra['orchestrator']['artistNote'],
        'Guide draft; ask the maker.',
      );
      expect(
        base64Decode(result.extra['originalPayload']['base64']),
        utf8.encode(chart),
      );
      final dir = await Directory.systemTemp.createTemp('orchestrator-test-');
      final path = '${dir.path}/test.sqlite';
      var repo = await LibraryRepository.open(
        path: path,
        factory: databaseFactoryFfi,
      );
      try {
        final doc = SongDocument(
          id: 'test',
          title: 'Test Song',
          artist: 'Test Artist',
          body: result.body,
          sources: [result],
        );
        await repo.saveSong(doc);
        await repo.close();
        repo = await LibraryRepository.open(
          path: path,
          factory: databaseFactoryFfi,
        );
        final loaded = (await repo.listSongs()).single;
        final portable = ChordProCodec().decode(ChordProCodec().encode(loaded));
        for (final source in [loaded.sources.single, portable.sources.single]) {
          expect(source.candidate.url, result.candidate.url);
          expect(source.extra['rights']['sourceUrl'], result.candidate.url);
          expect(
            source.attribution,
            isNot(contains('raw.githubusercontent.com')),
          );
          expect(
            source.attribution,
            contains('project states CC BY-SA 4.0, per-work rights unverified'),
          );
          expect(
            source.attribution,
            contains('Shaka Lei Kaumaka & the AI ʻohana'),
          );
          expect(source.attribution, contains('Test Artist'));
        }
        expect(portable.sources.single.toJson(), result.toJson());
      } finally {
        await repo.close();
        await dir.delete(recursive: true);
      }
    },
  );
  test('cross-provider explicit unsupported context fails closed', () async {
    for (final c in [
      const SongCandidate(
        providerId: 'other',
        id: '1',
        title: 'Test Song',
        artist: 'Test Artist',
        album: 'Other',
      ),
      const SongCandidate(
        providerId: 'other',
        id: '1',
        title: 'Test Song',
        artist: 'Test Artist',
        durationSeconds: 100,
      ),
      const SongCandidate(
        providerId: 'other',
        id: '1',
        title: 'Test Song',
        artist: 'Test Artist',
        metadata: {'version': 'live'},
      ),
    ]) {
      await expectLater(provider.resolve(c), throwsA(isA<ProviderException>()));
    }
    expect(urls.every((u) => u.path.endsWith('/index.json')), isTrue);
  });
  test('forged off-host URL is not used', () async {
    const c = SongCandidate(
      providerId: 'orchestrator',
      id: 'artists/test/test.pro',
      title: 'Test Song',
      artist: 'Test Artist',
      url: 'https://evil.example/chart.pro',
    );
    await expectLater(provider.resolve(c), throwsA(isA<ProviderException>()));
    expect(urls.every((u) => u.host == 'raw.githubusercontent.com'), isTrue);
  });
  test('off-host redirect is blocked', () async {
    final requested = <Uri>[];
    final blocked = ProviderTransport(
      hostInterval: Duration.zero,
      maxRetries: 0,
      client: MockClient((req) async {
        requested.add(req.url);
        return http.Response(
          '',
          302,
          headers: {'location': 'https://evil.example/index.json'},
        );
      }),
    );
    try {
      await expectLater(
        OrchestratorProvider(blocked).search('Test'),
        throwsA(isA<ProviderException>()),
      );
      expect(requested, hasLength(1));
      expect(requested.single.host, 'raw.githubusercontent.com');
    } finally {
      await blocked.close();
    }
  });
}
