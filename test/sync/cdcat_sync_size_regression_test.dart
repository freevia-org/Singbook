import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:singbook/domain/models.dart';
import 'package:singbook/sync/sync_protocol.dart';

import 'support.dart';

void main() {
  test(
    'oversized CDCat song retries without replacing its cloud baseline',
    () async {
      final cloud = MemoryCloud();
      final device = await Device.create(cloud);
      addTearDown(device.close);
      final repo = device.repo;
      final account = syncHash('person-a');
      const songId = 'cdcat-linked';
      const itemKey = 'song:$songId';
      const fileName = 'song-$songId.cho';
      const metadataKey = 'cdcatReleaseTrackMetadata';
      const uploadLimit = maxSyncFileBytes - 8192;
      const candidate = SongCandidate(
        providerId: 'cdcat',
        id: '42',
        title: 'Title',
        artist: 'Artist',
      );
      final projection = jsonEncode({'credit': 'é' * 1400});
      final annotation = {
        'version': 1,
        'verification': 'unverified',
        'projectionJson': projection,
        'projectionSha256': syncHash(projection),
      };
      final body = '[C]A lyric\n#${'é' * ((uploadLimit - 6600) ~/ 2)}';

      await repo.beginDiscoverySession(
        candidateIdentity: candidate.identity,
        generation: 1,
      );
      final saved = await repo.saveChosenSongFast(
        SongDocument(
          id: songId,
          title: candidate.title,
          artist: candidate.artist,
          body: body,
          selectedRecording: candidate,
          extra: {metadataKey: annotation},
        ),
        candidateIdentity: candidate.identity,
        discoveryGeneration: 1,
        existingSongId: null,
        expectedExistingHash: null,
      );
      expect(saved.song.extra[metadataKey], annotation);
      expect((await device.sync.sync()).uploaded, 1);
      final baseline = (await repo.loadSyncBaselines(account))[itemKey]!;
      final originalCloudFile = cloud.body(fileName)!;
      expect(baseline.cloudHash, syncHash(originalCloudFile));

      final evidence = SourceResult(
        candidate: const SongCandidate(
          providerId: 'test',
          id: 'chart-1',
          title: 'Title',
          artist: 'Artist',
        ),
        body: '[C]Evidence lyric',
        extra: {'retainedEvidence': 'x' * 3000},
      );
      final localHash = await repo.stageDiscoverySources(
        candidateIdentity: candidate.identity,
        generation: 1,
        sources: [evidence],
      );
      expect(localHash, isNot(baseline.localHash));
      expect(await repo.outboxMark(), greaterThan(0));
      final wire = (await repo.getSyncSongRaw(songId))!;
      expect(wire.hash, localHash);
      expect(utf8.encode(wire.document).length, greaterThan(uploadLimit));

      cloud.resetCounters();
      for (var round = 0; round < 2; round++) {
        final report = await device.sync.sync();
        expect(report.skipCodes, ['local_file_too_large']);
        expect(report.skipped, 1);
        expect(report.uploaded, 0);
        expect(cloud.writes, 0);
        expect(cloud.body(fileName), originalCloudFile);
        final unchanged = (await repo.loadSyncBaselines(account))[itemKey]!;
        expect(unchanged.localHash, baseline.localHash);
        expect(unchanged.cloudHash, baseline.cloudHash);
        expect(await repo.outboxMark(), 0);
      }

      final local = (await repo.getSongWithEvidence(songId))!;
      expect(await repo.getSongHash(songId), localHash);
      expect(await repo.getSongEditHash(songId), saved.contentHash);
      expect(local.body, body);
      expect(local.extra[metadataKey], annotation);
      expect(local.sources.single.body, evidence.body);
      expect(local.sources.single.extra, evidence.extra);
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
