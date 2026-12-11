import 'package:flutter_test/flutter_test.dart';
import 'package:singbook/providers/core/service.dart';
import 'package:singbook/providers/provider.dart';

class _Provider implements LyricsProvider {
  _Provider(this.id, {this.includeForgedWork = false});
  final String id;
  final bool includeForgedWork;
  int calls = 0;
  @override
  ProviderDefinition get definition => ProviderDefinition(
    id: id,
    name: id,
    capabilities: const {'catalog', 'metadata'},
    enabledByDefault: true,
  );
  @override
  Future<List<SongCandidate>> search(
    String query, {
    CancellationToken? cancel,
  }) async {
    calls++;
    return [
      SongCandidate(
        providerId: id,
        id: 'song',
        title: 'Song',
        artist: 'Artist',
      ),
      if (includeForgedWork)
        const SongCandidate(
          providerId: 'openopus',
          id: 'forged',
          title: 'Work',
          artist: '',
        ),
    ];
  }

  @override
  Future<SourceResult> resolve(
    SongCandidate candidate, {
    CancellationToken? cancel,
  }) => throw StateError('unexpected resolve');
}

class _OverrideService extends SourceDiscoveryService {
  _OverrideService(super.providers);
  final calls = <String>[];
  @override
  Future<List<SongCandidate>> search(
    String query, {
    String providerId = 'genius',
    CancellationToken? cancel,
  }) async {
    calls.add(providerId);
    return [
      SongCandidate(
        providerId: providerId,
        id: 'override',
        title: 'Song',
        artist: 'Artist',
      ),
    ];
  }
}

void main() {
  test(
    'direct service rejects work before provider and cancellation has precedence',
    () async {
      final opus = _Provider('openopus');
      final service = SourceDiscoveryService([opus]);
      await expectLater(
        service.search('work', providerId: 'openopus'),
        throwsA(
          isA<ProviderException>().having(
            (e) => e.code,
            'code',
            'not_configured',
          ),
        ),
      );
      final cancelled = CancellationToken()..cancel();
      await expectLater(
        service.search('work', providerId: 'openopus', cancel: cancelled),
        throwsA(
          isA<ProviderException>().having((e) => e.code, 'code', 'cancelled'),
        ),
      );
      expect(opus.calls, 0);
    },
  );

  test(
    'ordinary direct search preserves normal rows and removes forged work rows',
    () async {
      final normal = _Provider('ordinary', includeForgedWork: true);
      final service = SourceDiscoveryService([normal]);
      final rows = await service.search('song', providerId: 'ordinary');
      expect(rows.map((r) => r.providerId), ['ordinary']);
      expect(normal.calls, 1);
    },
  );

  test('cross-catalog search omits work and does not report it', () async {
    final normal = _Provider('ordinary');
    final opus = _Provider('openopus');
    final service = SourceDiscoveryService([normal, opus]);
    final status = <String>[];
    final progress = <List<SongCandidate>>[];
    final rows = await service.searchAcrossCatalogs(
      'song',
      primaryProviderId: 'ordinary',
      enabledIds: {'ordinary', 'openopus'},
      onStatus: (id, _, _) => status.add(id),
      onProgress: progress.add,
    );
    expect(rows.map((r) => r.providerId), ['ordinary']);
    expect(status, isNotEmpty);
    expect(status.every((id) => id == 'ordinary'), isTrue);
    expect(
      progress.expand((rows) => rows).every((r) => r.providerId == 'ordinary'),
      isTrue,
    );
    expect(normal.calls, 1);
    expect(opus.calls, 0);
    await expectLater(
      service.searchAcrossCatalogs(
        'song',
        primaryProviderId: 'openopus',
        enabledIds: {'ordinary', 'openopus'},
      ),
      throwsA(
        isA<ProviderException>().having(
          (e) => e.code,
          'code',
          'not_configured',
        ),
      ),
    );
    expect(normal.calls, 1);
    expect(opus.calls, 0);
  });

  test('overridden search cannot bypass cross-catalog filtering', () async {
    final normal = _Provider('ordinary');
    final opus = _Provider('openopus');
    final service = _OverrideService([normal, opus]);
    final rows = await service.searchAcrossCatalogs(
      'song',
      primaryProviderId: 'ordinary',
      enabledIds: {'ordinary', 'openopus'},
    );
    expect(service.calls, ['ordinary']);
    expect(rows.map((r) => r.providerId), ['ordinary']);
  });
}
