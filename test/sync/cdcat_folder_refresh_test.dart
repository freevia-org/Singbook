import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:singbook/domain/cdcat_release_track_metadata.dart';
import 'package:singbook/domain/chordpro.dart';
import 'package:singbook/domain/models.dart';
import 'package:singbook/sync/google_drive_sync.dart';

import 'support.dart';

const _id = 'external-edit';
const _name = 'song-$_id.cho';
const _limit = maxSyncFileBytes - 8192;

String _md5(String content) => md5.convert(utf8.encode(content)).toString();

class _VisibleStore extends DriveAppDataStore {
  _VisibleStore(this.cloud, FakeAuth auth)
    : super(
        authorization: auth,
        folderId: 'visible',
        client: MockClient((_) async => throw StateError('Unexpected HTTP')),
      );

  final MemoryCloud cloud;
  bool rejectRepair = false;
  Future<void> Function()? afterListing;

  @override
  Future<DriveFolderInfo> verifyFolder() async =>
      const DriveFolderInfo(id: 'visible', name: 'Visible library');

  Future<DriveFile> _metadata(DriveFile file) async => DriveFile(
    id: file.id,
    name: file.name,
    properties: file.properties,
    modifiedTime: file.modifiedTime,
    version: file.version,
    size: file.size,
    md5Checksum: _md5(await cloud.readFile(file.id)),
  );

  @override
  Future<List<DriveFile>> listFiles() async {
    final snapshot = await Future.wait(
      (await cloud.listFiles()).map(_metadata),
    );
    final callback = afterListing;
    afterListing = null;
    await callback?.call();
    return snapshot;
  }

  @override
  Future<DriveFile?> getFile(String id) async {
    final file = await cloud.getFile(id);
    return file == null ? null : await _metadata(file);
  }

  @override
  Future<String> readFile(String id) => cloud.readFile(id);

  @override
  Future<DriveFile> createFile(
    String name,
    String content,
    Map<String, String> properties,
  ) async => _metadata(
    await cloud.createFile(name, content, {
      ...properties,
      'md5': _md5(content),
    }),
  );

  @override
  Future<DriveFile> updateFile(
    String id,
    String content,
    Map<String, String> properties,
  ) async {
    if (utf8.encode(content).length > _limit) {
      throw const SyncException('local_file_too_large');
    }
    if (rejectRepair && content.contains('Drive edit')) {
      throw const SyncException('invalid_remote_data');
    }
    return _metadata(
      await cloud.updateFile(id, content, {
        ...properties,
        'md5': _md5(content),
      }),
    );
  }

  @override
  Future<void> deleteFile(String id) => cloud.deleteFile(id);

  @override
  Future<DriveFile> updateCheckedFile(
    DriveFile checked,
    String content,
    Map<String, String> properties, {
    required void Function() checkRun,
  }) async {
    if (!await _stillChecked(checked)) {
      throw const SyncException('remote_file_missing');
    }
    checkRun();
    return updateFile(checked.id, content, properties);
  }

  @override
  Future<void> deleteCheckedFile(
    DriveFile checked, {
    required void Function() checkRun,
  }) async {
    if (!await _stillChecked(checked)) return;
    checkRun();
    return deleteFile(checked.id);
  }

  Future<bool> _stillChecked(DriveFile checked) async {
    final latest = await getFile(checked.id);
    if (latest == null) return false;
    if (latest.version != checked.version ||
        latest.hash != checked.hash ||
        latest.md5Checksum != checked.md5Checksum) {
      throw const SyncException('remote_changed');
    }
    return true;
  }
}

void main() {
  late Device device;
  late MemoryCloud cloud;
  late _VisibleStore store;
  late GoogleDriveSyncService sync;
  final account = syncHash('person-a');

  setUp(() async {
    cloud = MemoryCloud();
    device = await Device.create(cloud);
    addTearDown(device.close);
    store = _VisibleStore(cloud, device.auth);
    addTearDown(store.close);
    sync = GoogleDriveSyncService(
      repository: device.repo,
      auth: device.auth,
      store: store,
      concurrency: 1,
    );
    await device.saveSong(_id, '[C]Original chart');
    expect((await sync.sync()).uploaded, 1);
  });

  test(
    'refreshes near-limit compact CDCat without overwriting a Drive edit',
    () async {
      final codec = ChordProCodec();
      const url = 'https://api.cdcat.net/v1/tracks/42';
      const sourceId = 'cdcat:42';
      final projection = jsonEncode({
        'version': 1,
        'providerId': 'cdcat',
        'sourceId': sourceId,
        'candidate': {
          'id': '42',
          'title': 'Chart',
          'artist': 'Artist',
          'url': url,
        },
        'metadata': {
          'identityScope': 'releaseTrack',
          'metadataOnly': true,
          'cdcat': {
            'trackId': '42',
            'credits': [
              {'role': 'artist', 'name': 'Artist'},
              for (var index = 0; index < 12; index++)
                {'role': 'composer', 'name': 'Contributor $index ${'é' * 140}'},
            ],
          },
        },
        'rights': {
          'source': 'cdcat',
          'sourceId': '42',
          'sourceUrl': url,
          'license': CdcatReleaseTrackMetadata.license,
          'licenseUrl': CdcatReleaseTrackMetadata.licenseUrl,
          'attribution': CdcatReleaseTrackMetadata.attribution,
          'scope': CdcatReleaseTrackMetadata.scope,
        },
        'attribution': '${CdcatReleaseTrackMetadata.attribution} — $url',
        'retrievedAt': DateTime.utc(2026, 12, 10).toIso8601String(),
        'matchKind': 'sameSong',
        'matchReason': 'same_song',
      });
      final envelope = {
        'version': 1,
        'verification': 'unverified',
        'projectionJson': projection,
        'projectionSha256': syncHash(projection),
      };
      final original = (await device.repo.getSong(_id))!;
      expect(CdcatReleaseTrackMetadata.tryParse(envelope), isNotNull);
      final edited = original.copyWith(
        body: '[C]Drive edit\n#${'é' * ((_limit - 3000) ~/ 2)}',
        extra: {CdcatReleaseTrackMetadata.extraKey: envelope},
      );
      final raw = codec.encodeForSync(edited, maxBytes: _limit);
      expect(utf8.encode(codec.encode(edited)).length, greaterThan(_limit));
      expect(utf8.encode(raw).length, lessThan(_limit));
      cloud.put(_name, raw, properties: cloud.files.single.properties);
      await device.editSong(_id, '[D]Local edit');

      final report = await sync.sync();

      expect(report.conflicts, 1);
      expect(report.skipCodes, isEmpty);
      expect(await device.body(_id), edited.body);
      expect(await device.bodies(), {edited.body, '[D]Local edit'});
      expect(
        codec
            .decode(cloud.body(_name)!)
            .extra[CdcatReleaseTrackMetadata.extraKey],
        envelope,
      );
    },
  );

  for (final operation in ['get', 'update']) {
    for (final code in ['network', 'authorization_required', 'storage_full']) {
      test('propagates $code during folder refresh $operation', () async {
        final file = cloud.files.single;
        final edited = cloud
            .body(_name)!
            .replaceFirst('Original chart', 'Drive edit');
        cloud.put(_name, edited, properties: file.properties);
        cloud.hook = (op, id) {
          if (op == operation && id == file.id) throw SyncException(code);
        };

        await expectLater(sync.sync(), throwsA(syncError(code)));

        expect(cloud.body(_name), edited);
      });
    }

    test('defers a file that disappears during refresh $operation', () async {
      final file = cloud.files.single;
      final edited = cloud
          .body(_name)!
          .replaceFirst('Original chart', 'Drive edit');
      cloud.put(_name, edited, properties: file.properties);
      await device.editSong(_id, '[D]Local edit');
      cloud.hook = (op, id) {
        if (op == operation && id == file.id) {
          cloud.remove(_name);
          if (op == 'update') throw const SyncException('remote_file_missing');
        }
      };

      final report = await sync.sync();

      expect(report.skipCodes, ['remote_changed']);
      expect(report.uploaded, 0);
      expect(cloud.body(_name), isNull);
      expect(await device.body(_id), '[D]Local edit');
    });
  }

  test('preserves a known duplicate edited after the folder listing', () async {
    final older = cloud.files.single;
    final original = cloud.body(_name)!;
    final edited = original.replaceFirst('Original chart', 'Drive edit');
    final newerId = cloud.putDuplicate(
      _name,
      original,
      properties: older.properties,
    );
    store.afterListing = () async {
      await cloud.updateFile(older.id, edited, older.properties);
    };

    final report = await sync.sync();

    expect(report.skipCodes, ['remote_changed']);
    expect(cloud.deletes, 0);
    expect(await cloud.readFile(older.id), edited);
    expect(await cloud.readFile(newerId), original);
  });

  for (final editLocally in [false, true]) {
    test(
      'defers a missing item after a sibling refresh relists the folder (local edit: $editLocally)',
      () async {
        const siblingId = 'sibling';
        const siblingName = 'song-$siblingId.cho';
        await device.saveSong(siblingId, '[C]Sibling chart');
        expect((await sync.sync()).uploaded, 1);
        final file = cloud.files.singleWhere((file) => file.name == _name);
        final sibling = cloud.files.singleWhere(
          (file) => file.name == siblingName,
        );
        final missingEdit = cloud
            .body(_name)!
            .replaceFirst('Original chart', 'Drive edit');
        final siblingEdit = cloud
            .body(siblingName)!
            .replaceFirst('Sibling chart', 'Sibling edit');
        cloud.put(_name, missingEdit, properties: file.properties);
        cloud.put(siblingName, siblingEdit, properties: sibling.properties);
        if (editLocally) await device.editSong(_id, '[D]Local edit');
        cloud.hook = (op, id) {
          if (op == 'get' && id == file.id) cloud.remove(_name);
        };

        final report = await sync.sync();

        expect(report.deletedLocal, 0);
        expect(report.uploaded, 0);
        expect(report.skipCodes, ['remote_changed']);
        expect(report.downloaded, 1);
        expect(
          await device.body(_id),
          editLocally ? '[D]Local edit' : '[C]Original chart',
        );
        expect(await device.body(siblingId), '[C]Sibling edit');
        expect(cloud.body(_name), isNull);
      },
    );
  }

  for (final deleteLocally in [false, true]) {
    test(
      'preserves a failed refresh during a local ${deleteLocally ? 'delete' : 'edit'}',
      () async {
        final before = (await device.repo.loadSyncBaselines(
          account,
        ))['song:$_id']!;
        final edited = cloud
            .body(_name)!
            .replaceFirst('Original chart', 'Drive edit');
        cloud.put(_name, edited, properties: cloud.files.single.properties);
        store.rejectRepair = true;
        if (deleteLocally) {
          await device.repo.deleteSong(_id);
        } else {
          await device.editSong(_id, '[D]Local edit');
        }
        cloud.resetCounters();

        final report = await sync.sync();

        expect(report.skipCodes, ['invalid_remote_data']);
        expect(cloud.writes, 0);
        expect(cloud.body(_name), edited);
        expect(await device.body(_id), deleteLocally ? null : '[D]Local edit');
        final after = (await device.repo.loadSyncBaselines(
          account,
        ))['song:$_id']!;
        expect(after.cloudHash, before.cloudHash);
        expect(after.localHash, before.localHash);
      },
    );
  }

  test(
    'keeps the original Drive bytes when decoding drops invalid cues',
    () async {
      final codec = ChordProCodec();
      final song = (await device.repo.getSong(_id))!;
      final edited = codec.encode(
        song.copyWith(
          timingTracks: const [
            TimingTrack(
              id: 'timing',
              sourceDocumentId: 'chart',
              sourceLyrics: 'Original chart',
              format: 'lrc',
              status: TimingStatus.usable,
              cues: [
                TimingCue(
                  id: 'cue',
                  occurrenceId: 'line:0',
                  text: 'Original chart',
                  startUs: -1,
                ),
              ],
            ),
          ],
        ),
      );
      final repaired = codec.decode(edited).timingTracks.single;
      expect(repaired.status, TimingStatus.invalid);
      expect(repaired.cues, isEmpty);
      cloud.put(_name, edited, properties: cloud.files.single.properties);
      cloud.resetCounters();

      final report = await sync.sync();

      expect(report.skipCodes, ['invalid_remote_data']);
      expect(cloud.writes, 0);
      expect(cloud.body(_name), edited);
    },
  );
}
