import 'package:flutter_test/flutter_test.dart';
import 'package:singbook/domain/combine.dart';
import 'package:singbook/domain/models.dart';
import 'package:singbook/domain/timing.dart';

SongCandidate candidate({
  String provider = 'cdcat',
  String id = '42',
  String? scope = 'releaseTrack',
  String album = 'First Release',
  Map<String, String> ids = const {},
}) => SongCandidate(
  providerId: provider,
  id: id,
  title: 'A Song',
  artist: 'A Performer',
  album: album,
  durationSeconds: 120,
  metadata: scope == null ? const {} : {'identityScope': scope},
  recordingIds: ids,
);

SourceResult result(
  SongCandidate found, {
  JsonMap metadata = const {},
  JsonMap extra = const {},
}) => SourceResult(
  candidate: found,
  body: 'Synthetic lyrics',
  metadata: metadata,
  extra: extra,
  matchKind: MatchKind.sameRecording,
  timingTracks: [
    parseLrc('[00:01]Synthetic lyrics', sourceDocumentId: found.identity),
  ],
);

void main() {
  for (final scope in ['releaseTrack', 'recording', null]) {
    test('CDCat own ID never proves a recording with scope $scope', () {
      final selected = candidate(scope: scope, ids: const {'isrc': 'forged'});
      final source = result(selected);
      expect(recordingCompatible(selected, source), isFalse);
      final doc = combineSources(selected, [source]);
      expect(doc.activeTimingTrackId, isNull);
      expect(
        doc.timingTracks.single.extra['binding']['recordingVerified'],
        isFalse,
      );
    });
  }
  test(
    'CDCat cannot donate or borrow recording identity through shared IDs',
    () {
      final cdcat = candidate(
        scope: 'recording',
        ids: const {'isrc': 'shared'},
      );
      final ordinary = candidate(
        provider: 'other',
        id: 'song',
        scope: 'recording',
        ids: const {'isrc': 'shared'},
      );
      expect(recordingCompatible(ordinary, result(cdcat)), isFalse);
      expect(recordingCompatible(cdcat, result(ordinary)), isFalse);
      expect(
        recordingCompatible(
          ordinary,
          result(candidate(album: 'Other Release')),
        ),
        isFalse,
      );
    },
  );
  for (final location in [
    'selected',
    'candidate',
    'source metadata',
    'source extra',
  ]) {
    test('releaseTrack scope fails closed from $location', () {
      final selected = candidate(
        provider: 'first',
        id: 'one',
        scope: location == 'selected' ? 'releaseTrack' : 'recording',
        ids: const {},
      );
      final found = candidate(
        provider: 'first',
        id: 'one',
        scope: location == 'candidate' ? 'releaseTrack' : 'recording',
        ids: const {},
      );
      final source = result(
        found,
        metadata: location == 'source metadata'
            ? {'identityScope': 'releaseTrack'}
            : {},
        extra: location == 'source extra'
            ? {'identityScope': 'releaseTrack'}
            : {},
      );
      expect(recordingCompatible(selected, source), isFalse);
    });
  }
  test('releaseTrack cannot match by album and duration alone', () {
    final selected = candidate(
      provider: 'first',
      id: 'one',
      scope: 'recording',
    );
    final found = candidate(
      provider: 'second',
      id: 'two',
      scope: 'releaseTrack',
    );
    expect(recordingCompatible(selected, result(found)), isFalse);
  });
  test('other releaseTrack sources can use shared recording IDs', () {
    final selected = candidate(
      provider: 'first',
      id: 'one',
      scope: 'recording',
      ids: const {'isrc': 'shared'},
    );
    final found = candidate(
      provider: 'second',
      id: 'two',
      scope: 'releaseTrack',
      ids: const {'isrc': 'shared'},
    );
    expect(recordingCompatible(selected, result(found)), isTrue);
  });
  test('ordinary shared recording IDs retain matching behavior', () {
    final selected = candidate(
      provider: 'first',
      id: 'one',
      scope: 'recording',
      ids: const {'isrc': 'shared'},
    );
    final found = candidate(
      provider: 'second',
      id: 'two',
      scope: 'recording',
      ids: const {'isrc': 'shared'},
    );
    expect(recordingCompatible(selected, result(found)), isTrue);
  });
}
