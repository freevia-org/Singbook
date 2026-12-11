import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:singbook/domain/cdcat_release_track_metadata.dart';
import 'package:singbook/domain/chordpro.dart';
import 'package:singbook/domain/models.dart';
import 'package:singbook/sync/sync_protocol.dart';

import 'support.dart';

const _id = 'cdcat-equivalent';
const _file = 'song-$_id.cho';
const _key = CdcatReleaseTrackMetadata.extraKey;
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
          {'role': 'composer', 'name': 'Composer ${'é' * 140}'},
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

SourceResult _evidence(String text) => SourceResult(
  candidate: const SongCandidate(
    providerId: 'test',
    id: 'chart',
    title: 'Lantern Map',
    artist: 'June Harbor',
  ),
  body: '[C]Evidence lyric',
  extra: {
    'retainedEvidence': text,
    'details': {
      'version': 1,
      'order': ['verse', 'chorus'],
    },
  },
);

Future<({String localHash, String compactWire})> _prime(
  Device device, {
  JsonMap? remoteDetails,
}) async {
  final repo = device.repo;
  final envelope = _envelope();
  await repo.beginDiscoverySession(
    candidateIdentity: _candidate.identity,
    generation: 1,
  );
  await repo.saveChosenSongFast(
    SongDocument(
      id: _id,
      title: _candidate.title,
      artist: _candidate.artist,
      body: '[C]A lyric',
      selectedRecording: _candidate,
      extra: {_key: envelope},
    ),
    candidateIdentity: _candidate.identity,
    discoveryGeneration: 1,
    existingSongId: null,
    expectedExistingHash: null,
  );
  await repo.stageDiscoverySources(
    candidateIdentity: _candidate.identity,
    generation: 1,
    sources: [_evidence('local evidence')],
  );
  final raw = (await repo.getSyncSongRaw(_id))!;
  final codec = ChordProCodec();
  final plain = codec.decode(raw.document);
  final source = plain.sources.single;
  final compact = codec.encode(
    plain.copyWith(
      extra: {
        ...plain.extra,
        _key: CdcatReleaseTrackMetadata.compressEnvelope(envelope)!,
      },
      sources: [
        source.copyWith(
          extra: {
            ...source.extra,
            'details':
                remoteDetails ??
                {
                  'order': ['verse', 'chorus'],
                  'version': 1,
                },
          },
        ),
      ],
      updatedAt: plain.updatedAt,
      revision: plain.revision,
    ),
  );
  expect(syncHash(raw.document), isNot(raw.hash));
  expect(syncHash(compact), isNot(syncHash(raw.document)));
  // The parsed documents must differ under a key-order-sensitive comparison.
  expect(
    jsonEncode(codec.decode(compact).toJson()),
    isNot(jsonEncode(plain.toJson())),
  );
  return (localHash: raw.hash, compactWire: compact);
}

void main() {
  test(
    'equivalent compact and plain linked songs agree on a baseline',
    () async {
      final cloud = MemoryCloud();
      final device = await Device.create(cloud);
      addTearDown(device.close);
      final fixture = await _prime(device);
      cloud.put(_file, fixture.compactWire);

      final report = await device.sync.sync();
      expect(report.conflicts, 0);
      expect(report.downloaded, 0);
      expect(cloud.names, [_file]);
      final account = syncHash('person-a');
      final baseline = (await device.repo.loadSyncBaselines(
        account,
      ))['song:$_id']!;
      expect(baseline.cloudHash, syncHash(fixture.compactWire));
      expect(baseline.localHash, fixture.localHash);
      await device.sync.sync();
      expect(cloud.writes, 0);
    },
  );

  final evidenceChanges = <String, JsonMap>{
    'list order': {
      'version': 1,
      'order': ['chorus', 'verse'],
    },
    'number type': {
      'version': 1.0,
      'order': ['verse', 'chorus'],
    },
  };
  for (final change in evidenceChanges.entries) {
    test(
      'different linked evidence ${change.key} makes a conflict copy',
      () async {
        final cloud = MemoryCloud();
        final device = await Device.create(cloud);
        addTearDown(device.close);
        final fixture = await _prime(device, remoteDetails: change.value);
        cloud.put(_file, fixture.compactWire);

        final report = await device.sync.sync();
        expect(report.conflicts, 1);
        final copyId = conflictDocumentId(_id, fixture.localHash);
        final copy = (await device.repo.getSongWithEvidence(copyId))!;
        expect(copy.sources.single.extra['retainedEvidence'], 'local evidence');
        final details = jsonMap(copy.sources.single.extra['details']);
        expect(details['version'], isA<int>());
        expect(details['order'], ['verse', 'chorus']);
        expect(cloud.names, contains('song-$copyId.cho'));
      },
    );
  }

  for (final (sourceTiming, alreadyRepaired, description) in [
    (false, false, 'different invalid chart cues'),
    (true, false, 'different invalid source cues'),
    (false, true, 'invalid chart cues and a repaired local chart'),
  ]) {
    test('$description stay unresolved', () async {
      final cloud = MemoryCloud();
      final device = await Device.create(cloud);
      addTearDown(device.close);
      final codec = ChordProCodec();
      final envelope = _envelope();
      final timestamp = DateTime.utc(2026, 12, 10);

      SongDocument chart(int startUs, Map<String, Object> metadata) {
        final track = TimingTrack(
          id: 'timing',
          sourceDocumentId: 'chart',
          sourceLyrics: 'A lyric',
          format: 'lrc',
          status: TimingStatus.usable,
          cues: [
            TimingCue(
              id: 'cue',
              occurrenceId: 'line:0',
              text: 'A lyric',
              startUs: startUs,
            ),
          ],
        );
        return SongDocument(
          id: _id,
          title: _candidate.title,
          artist: _candidate.artist,
          body: '[C]A lyric',
          createdAt: timestamp,
          updatedAt: timestamp,
          selectedRecording: _candidate,
          timingTracks: sourceTiming ? [] : [track],
          sources: sourceTiming
              ? [
                  _evidence('local evidence').copyWith(timingTracks: [track]),
                ]
              : [],
          extra: {_key: metadata},
        );
      }

      final localWithCues = chart(-1, envelope);
      final local = alreadyRepaired
          ? codec.decode(codec.encode(localWithCues))
          : localWithCues;
      final localWire = codec.encode(local);
      final remoteWire = codec.encode(
        chart(-2, CdcatReleaseTrackMetadata.compressEnvelope(envelope)!),
      );
      expect(localWire, isNot(remoteWire));
      expect(
        codec.decode(localWire).toJson(),
        codec.decode(remoteWire).toJson(),
      );
      if (alreadyRepaired) {
        expect(codec.encode(codec.decode(remoteWire)), localWire);
      }
      await device.repo.saveSong(local);
      cloud.put(_file, remoteWire);
      cloud.resetCounters();

      final report = await device.sync.sync();
      expect(report.skipCodes, ['invalid_remote_data']);
      expect(report.conflicts, 0);
      expect(report.downloaded, 0);
      expect(cloud.writes, 0);
      expect(cloud.body(_file), remoteWire);
      expect((await device.repo.getSongRaw(_id))!.document, localWire);
      expect(
        await device.repo.loadSyncBaselines(syncHash('person-a')),
        isEmpty,
      );
    });
  }

  test(
    'staging evidence during the download leaves the old baseline absent',
    () async {
      final cloud = MemoryCloud();
      final device = await Device.create(cloud);
      addTearDown(device.close);
      final fixture = await _prime(device);
      cloud.put(_file, fixture.compactWire);
      cloud.hook = (operation, _) async {
        if (operation != 'read') return;
        cloud.hook = null;
        await device.repo.stageDiscoverySources(
          candidateIdentity: _candidate.identity,
          generation: 1,
          sources: [_evidence('arrived during download')],
        );
      };

      final report = await device.sync.sync();
      expect(report.pending, 1);
      expect(report.conflicts, 0);
      expect(
        await device.repo.loadSyncBaselines(syncHash('person-a')),
        isEmpty,
      );
      expect(await device.repo.getSongHash(_id), isNot(fixture.localHash));
      expect(cloud.writes, 0);
    },
  );
}
