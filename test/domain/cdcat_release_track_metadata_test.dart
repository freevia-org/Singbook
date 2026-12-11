import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:singbook/domain/cdcat_release_track_metadata.dart';
import 'package:singbook/domain/models.dart';

JsonMap _projection() => {
  'version': 1,
  'providerId': 'cdcat',
  'sourceId': 'cdcat:42',
  'candidate': <String, Object?>{
    'id': '42',
    'title': 'Lantern Map',
    'artist': 'June Harbor',
    'album': 'Paper Moons',
    'durationSeconds': 214.0,
    'url': 'https://api.cdcat.net/v1/tracks/42',
  },
  'metadata': {
    'identityScope': 'releaseTrack',
    'metadataOnly': true,
    'cdcat': {
      'trackId': '42',
      'credits': [
        {'role': 'artist', 'name': 'June Harbor'},
        {'role': 'vocals', 'name': 'June Harbor'},
      ],
      'albumId': 9,
    },
  },
  'rights': {
    'source': 'cdcat',
    'sourceId': '42',
    'sourceUrl': 'https://api.cdcat.net/v1/tracks/42',
    'license': 'CC BY-SA 4.0',
    'licenseUrl': 'https://creativecommons.org/licenses/by-sa/4.0/',
    'attribution': 'CDCat contributors',
    'scope': 'catalog metadata; excludes lyrics and artwork',
  },
  'attribution': 'CDCat contributors — https://api.cdcat.net/v1/tracks/42',
  'retrievedAt': '2026-12-10T00:00:00.000Z',
  'matchKind': 'sameSong',
  'matchReason': 'same_song',
};

JsonMap _envelope(String projection) => {
  'version': 1,
  'verification': 'unverified',
  'projectionJson': projection,
  'projectionSha256': sha256.convert(utf8.encode(projection)).toString(),
};

void main() {
  final parse = CdcatReleaseTrackMetadata.tryParse;

  test('reads scoped credits and binds their display to the release track', () {
    final metadata = parse(_envelope(jsonEncode(_projection())))!;
    expect(metadata.trackId, '42');
    expect(metadata.url, 'https://api.cdcat.net/v1/tracks/42');
    expect(metadata.credits, [
      (role: 'artist', name: 'June Harbor'),
      (role: 'vocals', name: 'June Harbor'),
    ]);
    expect(() => metadata.credits.clear(), throwsUnsupportedError);

    SongCandidate selection({
      String provider = 'cdcat',
      String id = '42',
      String title = 'Lantern Map',
      String album = 'Paper Moons',
      double duration = 215,
      Map<String, String> recordingIds = const {},
    }) => SongCandidate(
      providerId: provider,
      id: id,
      title: title,
      artist: 'June Harbor',
      album: album,
      durationSeconds: duration,
      recordingIds: recordingIds,
    );

    expect(metadata.matchesSelection(selection()), isTrue);
    for (final other in [
      null,
      selection(id: '43'),
      selection(provider: 'other'),
      selection(title: 'Another Song'),
      selection(album: 'Other Release'),
      selection(duration: 218),
      selection(recordingIds: {'mbid': 'identity-claim'}),
    ]) {
      expect(metadata.matchesSelection(other), isFalse);
    }
  });

  test('rejects invalid envelopes, digests and serialized projections', () {
    final projection = jsonEncode(_projection());
    final valid = _envelope(projection);
    for (final invalid in [
      {...valid, 'version': 1.0},
      {...valid, 'version': 2},
      {...valid, 'verification': 'verified'},
      {...valid, 'unknown': true},
      {...valid, 'projectionSha256': '0' * 64},
      _envelope('invalid-json'),
      _envelope('"${'x' * 65536}"'),
      _envelope('"${'♬' * 22000}"'),
      _envelope(projection.replaceFirst('{', '{"version":1,')),
    ]) {
      expect(parse(invalid), isNull);
    }
  });

  test('recomputed digests do not bypass the exact projection schema', () {
    void reject(void Function(JsonMap) tamper) {
      final projection = _projection();
      tamper(projection);
      expect(parse(_envelope(jsonEncode(projection))), isNull);
    }

    reject((p) => p['sourceId'] = 'cdcat:41');
    reject((p) => p['matchKind'] = 'sameRecording');
    reject((p) => p['retrievedAt'] = '2026-12-10T01:00:00.000+01:00');
    reject((p) => p['candidate']['url'] = 'https://example.test/42');
    reject((p) => p['candidate']['durationSeconds'] = 86401.0);
    reject((p) => p['candidate']['album'] = null);
    reject((p) => p['metadata']['metadataOnly'] = false);
    reject((p) => p['metadata']['identityScope'] = 'recording');
    reject((p) => p['metadata']['cdcat']['albumId'] = 0);
    reject((p) => p['metadata']['cdcat']['trackId'] = '43');
    reject((p) => p['metadata']['cdcat']['lyrics'] = 'excluded');
    reject((p) => p['metadata']['cdcat']['credits'][0]['role'] = 'other');
    reject((p) => p['metadata']['cdcat']['credits'][0]['name'] = 'x\u202E');
    reject((p) => p['metadata']['cdcat']['credits'][0]['name'] = 'x' * 201);
    reject((p) => p['metadata']['cdcat']['credits'][0]['name'] = 'https://x');
    reject((p) => p['metadata']['cdcat']['credits'][0]['artwork'] = 'excluded');
    reject(
      (p) => p['metadata']['cdcat']['credits'] = [
        for (var index = 0; index < 41; index++)
          {'role': 'artist', 'name': 'x' * 200},
      ],
    );
    reject((p) => p['rights']['licenseUrl'] = 'https://example.test/license');
  });
}
