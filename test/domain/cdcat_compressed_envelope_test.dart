import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:singbook/domain/cdcat_release_track_metadata.dart';
import 'package:singbook/domain/models.dart';

const _url = 'https://api.cdcat.net/v1/tracks/42';
const _title = 'Карта ліхтарів';
const _artist = 'June Harbor';

String _projection() => jsonEncode({
  'version': 1,
  'providerId': 'cdcat',
  'sourceId': 'cdcat:42',
  'candidate': {'id': '42', 'title': _title, 'artist': _artist, 'url': _url},
  'metadata': {
    'identityScope': 'releaseTrack',
    'metadataOnly': true,
    'cdcat': {
      'trackId': '42',
      'credits': [
        {'role': 'artist', 'name': _artist},
      ],
    },
  },
  'rights': {
    'source': 'cdcat',
    'sourceId': '42',
    'sourceUrl': _url,
    'license': 'CC BY-SA 4.0',
    'licenseUrl': 'https://creativecommons.org/licenses/by-sa/4.0/',
    'attribution': 'CDCat contributors',
    'scope': 'catalog metadata; excludes lyrics and artwork',
  },
  'attribution': 'CDCat contributors — $_url',
  'retrievedAt': '2026-12-10T00:00:00.000Z',
  'matchKind': 'sameSong',
  'matchReason': 'same_song',
});

Map<String, Object> _uncompressed(String projection) => {
  'version': 1,
  'verification': 'unverified',
  'projectionJson': projection,
  'projectionSha256': sha256.convert(utf8.encode(projection)).toString(),
};

Map<String, Object> _compressedBytes(List<int> projection) => {
  'version': 2,
  'verification': 'unverified',
  'projectionGzipBase64': base64.encode(gzip.encode(projection)),
  'projectionSha256': sha256.convert(projection).toString(),
};

void main() {
  final compress = CdcatReleaseTrackMetadata.compressEnvelope;
  final expand = CdcatReleaseTrackMetadata.expandEnvelope;
  final parse = CdcatReleaseTrackMetadata.tryParse;

  test('preserves canonical projection bytes and selection behavior', () {
    final v1 = _uncompressed(_projection());
    final v2 = compress(v1)!;
    expect(v2, compress(v1));
    expect(v2['version'], 2);
    expect(v2['verification'], 'unverified');
    expect(v2['projectionSha256'], v1['projectionSha256']);
    expect(
      utf8.encode(jsonEncode(v2)).length,
      lessThan(utf8.encode(jsonEncode(v1)).length),
    );
    expect(expand(v2), v1);
    expect(expand(v1), isNull);
    expect(compress(v2), isNull);

    final oldMetadata = parse(v1)!;
    final newMetadata = parse(v2)!;
    expect(newMetadata.credits, oldMetadata.credits);
    const selection = SongCandidate(
      providerId: 'cdcat',
      id: '42',
      title: _title,
      artist: _artist,
    );
    const otherSelection = SongCandidate(
      providerId: 'cdcat',
      id: '43',
      title: _title,
      artist: _artist,
    );
    expect(oldMetadata.matchesSelection(selection), isTrue);
    expect(newMetadata.matchesSelection(selection), isTrue);
    expect(newMetadata.matchesSelection(otherSelection), isFalse);
  });

  test('rejects malformed, truncated and oversized compressed payloads', () {
    final valid = compress(_uncompressed(_projection()))!;
    final bytes = base64.decode(valid['projectionGzipBase64'] as String);
    final badCrc = bytes.toList();
    badCrc[badCrc.length - 8] ^= 0xff;
    final bomb = gzip.encode(utf8.encode('x' * (1024 * 1024)));
    final spoofedSize = [...bomb.take(bomb.length - 4), 0, 0, 1, 0];
    for (final encoded in [
      '!' * 10,
      'A' * 90000,
      base64.encode([...bytes, 0]),
      base64.encode(bytes.take(bytes.length - 1).toList()),
      base64.encode(badCrc),
      base64.encode(List.filled(65537, 0)),
      base64.encode(bomb),
      base64.encode(spoofedSize),
      base64.encode(zlib.encode(utf8.encode(_projection()))),
    ]) {
      final invalid = {...valid, 'projectionGzipBase64': encoded};
      expect(parse(invalid), isNull);
      expect(expand(invalid), isNull);
    }
    expect(parse({...valid, 'projectionSha256': '0' * 64}), isNull);
    expect(parse({...valid, 'verification': 'verified'}), isNull);
    expect(parse({...valid, 'version': 2.0}), isNull);
    expect(parse({...valid, 'extra': true}), isNull);
  });

  test('a valid digest does not bypass projection checks', () {
    final projection = _projection();
    for (final bytes in [
      utf8.encode(projection.replaceFirst('sameSong', 'sameRecording')),
      utf8.encode(projection.replaceFirst('{', '{"version":1,')),
      [0xef, 0xbb, 0xbf, ...utf8.encode(projection)],
      [0xff, ...utf8.encode(projection)],
    ]) {
      final forged = _compressedBytes(bytes);
      expect(parse(forged), isNull);
      expect(expand(forged), isNull);
    }
    expect(compress(_uncompressed(' $projection')), isNull);
  });
}
