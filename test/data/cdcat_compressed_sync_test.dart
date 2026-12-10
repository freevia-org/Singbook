import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:singbook/domain/cdcat_release_track_metadata.dart';
import 'package:singbook/domain/chordpro.dart';
import 'package:singbook/domain/models.dart';
import 'package:singbook/sync/sync_protocol.dart';

import '../sync/support.dart';

const _key = CdcatReleaseTrackMetadata.extraKey;
const _uploadLimit = maxSyncFileBytes - 8192;
const _songId = 'cdcat-compressed';
const _candidate = SongCandidate(
  providerId: 'cdcat',
  id: '42',
  title: 'Lantern Map',
  artist: 'June Harbor',
  url: 'https://api.cdcat.net/v1/tracks/42',
);

Map<String, Object> _envelope() {
  final projection = jsonEncode({
    'version': 1,
    'providerId': 'cdcat',
    'sourceId': 'cdcat:42',
    'candidate': {
      'id': _candidate.id,
      'title': _candidate.title,
      'artist': _candidate.artist,
      'url': _candidate.url,
    },
    'metadata': {
      'identityScope': 'releaseTrack',
      'metadataOnly': true,
      'cdcat': {
        'trackId': _candidate.id,
        'credits': [
          {'role': 'artist', 'name': _candidate.artist},
          for (var index = 0; index < 45; index++)
            {'role': 'composer', 'name': 'Contributor $index ${'é' * 140}'},
        ],
      },
    },
    'rights': {
      'source': 'cdcat',
      'sourceId': _candidate.id,
      'sourceUrl': _candidate.url,
      'license': CdcatReleaseTrackMetadata.license,
      'licenseUrl': CdcatReleaseTrackMetadata.licenseUrl,
      'attribution': CdcatReleaseTrackMetadata.attribution,
      'scope': CdcatReleaseTrackMetadata.scope,
    },
    'attribution':
        '${CdcatReleaseTrackMetadata.attribution} — ${_candidate.url}',
    'retrievedAt': '2026-12-10T00:00:00.000Z',
    'matchKind': 'sameSong',
    'matchReason': 'same_song',
  });
  return {
    'version': 1,
    'verification': 'unverified',
    'projectionJson': projection,
    'projectionSha256': syncHash(projection),
  };
}

SongDocument _song(String body, Map<String, Object> envelope) => SongDocument(
  id: _songId,
  title: _candidate.title,
  artist: _candidate.artist,
  body: body,
  selectedRecording: _candidate,
  createdAt: DateTime.utc(2026, 12, 10),
  updatedAt: DateTime.utc(2026, 12, 10),
  extra: {_key: envelope, 'userNote': 'retained'},
);

void main() {
  test(
    'ChordPro hard-limit fallback keeps the exact CDCat envelope',
    () {
      final codec = ChordProCodec();
      final envelope = _envelope();
      expect(CdcatReleaseTrackMetadata.tryParse(envelope), isNotNull);
      final base = _song('[C]A lyric', envelope);
      final padding = 'a' * (ChordProCodec.maxDecoded - 4096);
      final song = base.copyWith(extra: {...base.extra, 'padding': padding});

      final document = codec.encode(song);
      final reopened = codec.decode(document);
      expect(reopened.extensionError, isNull);
      expect(reopened.extra[_key], envelope);
      expect(reopened.extra['padding'], padding);
      expect(reopened.body, song.body);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'late evidence compresses on Drive and pulls losslessly',
    () async {
      final codec = ChordProCodec();
      final cloud = MemoryCloud();
      final sender = await Device.create(cloud);
      addTearDown(sender.close);
      final receiver = await Device.create(cloud);
      addTearDown(receiver.close);
      final envelope = _envelope();
      expect(CdcatReleaseTrackMetadata.tryParse(envelope), isNotNull);
      const lyric = '[C]A lyric\n#';
      final baseSize = utf8.encode(codec.encode(_song(lyric, envelope))).length;
      final body = '$lyric${'é' * ((_uploadLimit - baseSize - 2600) ~/ 2)}';
      final repo = sender.repo;
      await repo.beginDiscoverySession(
        candidateIdentity: _candidate.identity,
        generation: 1,
      );
      final saved = await repo.saveChosenSongFast(
        _song(body, envelope),
        candidateIdentity: _candidate.identity,
        discoveryGeneration: 1,
        existingSongId: null,
        expectedExistingHash: null,
      );
      final stored = (await repo.getSongRaw(_songId))!;
      final initial = (await repo.getSyncSongRaw(_songId))!;
      expect(utf8.encode(initial.document).length, lessThan(_uploadLimit));
      expect(codec.decode(initial.document).extra[_key], envelope);
      expect((await sender.sync.sync()).uploaded, 1);

      final evidence = SourceResult(
        candidate: const SongCandidate(
          providerId: 'test',
          id: 'chart-1',
          title: 'Lantern Map',
          artist: 'June Harbor',
        ),
        body: '[C]Evidence lyric',
        extra: {'retainedEvidence': 'x' * 6000},
      );
      final stagedHash = await repo.stageDiscoverySources(
        candidateIdentity: _candidate.identity,
        generation: 1,
        sources: [evidence],
      );
      final hydrated = (await repo.getSongWithEvidence(_songId))!;
      final plainBytes = utf8.encode(codec.encode(hydrated)).length;
      expect(plainBytes, greaterThan(_uploadLimit));
      final wire = (await repo.getSyncSongRaw(_songId))!;
      expect(utf8.encode(wire.document).length, lessThan(_uploadLimit));
      expect(wire.hash, stagedHash);
      expect(await repo.getSongEditHash(_songId), saved.contentHash);
      expect(
        syncHash((await repo.getSongRaw(_songId))!.document),
        syncHash(stored.document),
      );

      expect((await sender.sync.sync()).uploaded, 1);
      expect(
        syncHash(cloud.body('song-$_songId.cho')!),
        syncHash(wire.document),
      );
      expect((await receiver.sync.sync()).downloaded, 1);
      final pulled = (await receiver.repo.getSongWithEvidence(_songId))!;
      expect(syncHash(pulled.body), syncHash(body));
      expect(pulled.extra[_key], envelope);
      expect(pulled.extra['userNote'], 'retained');
      expect(pulled.sources.single.body, evidence.body);
      expect(pulled.sources.single.extra, evidence.extra);

      final account = syncHash('person-a');
      final senderBaseline = (await repo.loadSyncBaselines(
        account,
      ))['song:$_songId']!;
      final receiverBaseline = (await receiver.repo.loadSyncBaselines(
        account,
      ))['song:$_songId']!;
      expect(senderBaseline.cloudHash, syncHash(wire.document));
      expect(receiverBaseline.cloudHash, senderBaseline.cloudHash);
      expect(senderBaseline.localHash, stagedHash);
      expect(
        receiverBaseline.localHash,
        await receiver.repo.getSongHash(_songId),
      );
      cloud.resetCounters();
      await sender.sync.sync();
      await receiver.sync.sync();
      expect(cloud.writes, 0);
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
