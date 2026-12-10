import 'package:flutter_test/flutter_test.dart';
import 'package:singbook/providers/core/service.dart';
import 'package:singbook/providers/provider.dart';

class _Provider implements LyricsProvider {
  _Provider(this.id, {this.resultProvider});
  final String id;
  final String? resultProvider;
  int resolutions = 0;
  int searches = 0;
  @override
  ProviderDefinition get definition => ProviderDefinition(
    id: id,
    name: id,
    capabilities: const {'catalog', 'metadata'},
    accessMode: 'publicApi',
    enabledByDefault: true,
  );
  @override
  Future<List<SongCandidate>> search(
    String query, {
    CancellationToken? cancel,
  }) async {
    searches++;
    return [];
  }

  @override
  Future<SourceResult> resolve(
    SongCandidate candidate, {
    CancellationToken? cancel,
  }) async {
    resolutions++;
    return SourceResult(
      candidate: SongCandidate(
        providerId: resultProvider ?? id,
        id: candidate.id,
        title: candidate.title,
        artist: candidate.artist,
        metadata: const {'identityScope': 'recording'},
      ),
      body: '',
      metadata: const {'composer': 'Fixture'},
      matchKind: MatchKind.sameRecording,
    );
  }
}

void main() {
  const recording = SongCandidate(
    providerId: 'ordinary',
    id: '1',
    title: 'Fantasy',
    artist: 'Composer',
    metadata: {'identityScope': 'composition'},
  );
  const work = SongCandidate(
    providerId: 'openopus',
    id: '2',
    title: 'Fantasy',
    artist: 'Composer',
    metadata: {'identityScope': 'recording'},
  );
  test(
    'discovery isolates Open Opus in both directions despite forged scope',
    () async {
      final opus = _Provider('openopus');
      final normal = _Provider('ordinary');
      final service = SourceDiscoveryService([opus, normal]);
      final checks = <ProviderCheck>[];
      final recordings = await service.discover(
        recording,
        enabledIds: {'openopus', 'ordinary'},
        onProgress: checks.add,
      );
      expect(opus.resolutions, 0);
      expect(opus.searches, 0);
      expect(checks.any((c) => c.providerId == 'openopus'), false);
      expect(recordings.map((r) => r.candidate.providerId), ['ordinary']);
      final normalCalls = normal.resolutions;
      checks.clear();
      final compositions = await service.discover(
        work,
        enabledIds: {'openopus', 'ordinary'},
        onProgress: checks.add,
      );
      expect(normal.resolutions, normalCalls);
      expect(normal.searches, 0);
      expect(checks.any((c) => c.providerId == 'ordinary'), false);
      expect(compositions, isEmpty);
      expect(opus.resolutions, 0);
    },
  );
  test(
    'direct matching rejects both cross-provider directions before calls',
    () async {
      final opus = _Provider('openopus');
      final normal = _Provider('ordinary');
      for (final (provider, selection) in [
        (opus, recording),
        (normal, work),
        (opus, work),
      ]) {
        var observed = 0;
        await expectLater(
          findMatchingSource(
            provider,
            selection,
            onCandidate: (_) => observed++,
          ),
          throwsA(
            isA<ProviderException>().having(
              (e) => e.code,
              'code',
              'identity_mismatch',
            ),
          ),
        );
        expect(provider.resolutions, 0);
        expect(provider.searches, 0);
        expect(observed, 0);
      }
    },
  );
  test('foreign candidate returned by normal provider is rejected', () async {
    final provider = _Provider('ordinary', resultProvider: 'openopus');
    final result = await findMatchingSource(provider, recording);
    expect(result.matchKind, MatchKind.rejected);
  });
  test('cancelled direct request fails before provider access', () async {
    final opus = _Provider('openopus');
    final cancel = CancellationToken()..cancel();
    await expectLater(
      findMatchingSource(opus, recording, cancel: cancel),
      throwsA(
        isA<ProviderException>().having((e) => e.code, 'code', 'cancelled'),
      ),
    );
    expect(opus.resolutions, 0);
  });
}
