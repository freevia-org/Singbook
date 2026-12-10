import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:singbook/domain/cdcat_release_track_metadata.dart';
import 'package:singbook/domain/chordpro.dart';
import 'package:singbook/domain/models.dart';
import 'package:singbook/sync/sync_protocol.dart';

const _key = CdcatReleaseTrackMetadata.extraKey;
const _archiveKey = 'singbookArchivedEvidenceGzip';
const _evidenceKey = 'previousSavedVersions';

Map<String, Object> _envelope() {
  const url = 'https://api.cdcat.net/v1/tracks/42';
  final projection = jsonEncode({
    'version': 1,
    'providerId': 'cdcat',
    'sourceId': 'cdcat:42',
    'candidate': {'id': '42', 'title': 'Title', 'artist': 'Artist', 'url': url},
    'metadata': {
      'identityScope': 'releaseTrack',
      'metadataOnly': true,
      'cdcat': {
        'trackId': '42',
        'credits': [
          {'role': 'artist', 'name': 'Artist'},
        ],
      },
    },
    'rights': {
      'source': 'cdcat',
      'sourceId': '42',
      'sourceUrl': url,
      'license': 'CC BY-SA 4.0',
      'licenseUrl': 'https://creativecommons.org/licenses/by-sa/4.0/',
      'attribution': 'CDCat contributors',
      'scope': 'catalog metadata; excludes lyrics and artwork',
    },
    'attribution': 'CDCat contributors — $url',
    'retrievedAt': '2026-12-10T00:00:00.000Z',
    'matchKind': 'sameSong',
    'matchReason': 'same_song',
  });
  return {
    'version': 1,
    'verification': 'unverified',
    'projectionJson': projection,
    'projectionSha256': sha256.convert(utf8.encode(projection)).toString(),
  };
}

({int bytes, JsonMap data}) _extension(String wire) {
  final encoded = RegExp(
    r'^\{x_verse_data: \d+/\d+ ([A-Za-z0-9_-]+)\}$',
    multiLine: true,
  ).allMatches(wire).map((match) => match[1]).join();
  final bytes = base64Url.decode(base64Url.normalize(encoded));
  return (bytes: bytes.length, data: jsonMap(jsonDecode(utf8.decode(bytes))));
}

void main() {
  final codec = ChordProCodec();
  final envelope = _envelope();
  final compact = CdcatReleaseTrackMetadata.compressEnvelope(envelope)!;
  final evidence = [
    {'body': 'x' * (128 * 1024)},
  ];
  final date = DateTime.utc(2026, 12, 10);

  SongDocument songAboveLimit(int limit) {
    final seed = SongDocument(
      id: 'compaction-composition',
      title: 'Title',
      artist: 'Artist',
      body: '[C]A lyric\n#',
      createdAt: date,
      updatedAt: date,
      extra: {_key: compact, _evidenceKey: evidence, 'padding': ''},
    );
    final seedPayload = _extension(codec.encode(seed));
    final padding = 'p' * (ChordProCodec.maxDecoded - seedPayload.bytes - 16);
    final ordinarySeed = seed.copyWith(
      updatedAt: date,
      extra: {...seed.extra, _key: envelope, 'padding': padding},
    );
    final ordinarySeedLength = utf8.encode(codec.encode(ordinarySeed)).length;
    expect(ordinarySeedLength, lessThan(limit));
    return ordinarySeed.copyWith(
      updatedAt: date,
      body: ordinarySeed.body + 'b' * (limit - ordinarySeedLength + 1),
    );
  }

  test('wire retry compacts both CDCat credits and archived evidence', () {
    const wireLimit = maxSyncFileBytes - 8192;
    final song = songAboveLimit(wireLimit);
    final ordinary = codec.encode(song);
    final ordinaryPayload = _extension(ordinary).data;
    expect(ordinaryPayload[_key], envelope);
    expect(ordinaryPayload[_archiveKey], isA<String>());
    expect(utf8.encode(ordinary).length, wireLimit + 1);
    final creditsOnly = codec.encode(
      song.copyWith(updatedAt: date, extra: {...song.extra, _key: compact}),
    );
    final creditsPayload = _extension(creditsOnly);
    expect(creditsPayload.bytes, ChordProCodec.maxDecoded - 16);
    expect(creditsPayload.data[_evidenceKey], evidence);
    expect(creditsPayload.data, isNot(contains(_archiveKey)));
    expect(utf8.encode(creditsOnly).length, greaterThan(wireLimit));

    final wire = codec.encodeForSync(
      song,
      storedDocument: ordinary,
      maxBytes: wireLimit,
    );
    expect(utf8.encode(wire).length, lessThanOrEqualTo(wireLimit));
    final wirePayload = _extension(wire).data;
    expect(wirePayload[_key], compact);
    expect(wirePayload[_archiveKey], ordinaryPayload[_archiveKey]);
    final restored = codec.decode(wire);
    expect(restored.extensionError, isNull);
    expect(restored.extra, song.extra);
    expect(restored.body, song.body);
  });

  test(
    'local file retry compacts both CDCat credits and archived evidence',
    () {
      final song = songAboveLimit(ChordProCodec.maxDocument);
      final creditsOnly = song.copyWith(
        updatedAt: date,
        extra: {...song.extra, _key: compact},
      );
      expect(
        () => codec.encode(creditsOnly),
        throwsA(isA<ChordProSizeException>()),
      );

      final document = codec.encode(song);
      expect(document.length, lessThanOrEqualTo(ChordProCodec.maxDocument));
      final payload = _extension(document).data;
      expect(payload[_key], compact);
      expect(payload[_archiveKey], isA<String>());
      final restored = codec.decode(document);
      expect(restored.extensionError, isNull);
      expect(restored.extra, song.extra);
      expect(restored.body, song.body);
    },
  );
}
