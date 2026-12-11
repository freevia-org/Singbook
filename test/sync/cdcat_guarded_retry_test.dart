import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:singbook/domain/chordpro.dart';
import 'package:singbook/domain/models.dart';
import 'package:singbook/sync/google_drive_sync.dart';

import 'support.dart';

const _songId = 'retry-chart';
const _original = '[C]Original chart';
const _firstEdit = '[D]First Drive edit';
const _secondEdit = '[E]Second Drive edit';

String _chart(String body) => ChordProCodec().encode(
  SongDocument(
    id: _songId,
    title: 'Retry chart',
    artist: 'Artist',
    body: body,
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
  ),
);

String _md5(String content) => md5.convert(utf8.encode(content)).toString();

class _RetryAuth extends RefreshableFakeAuth {
  Future<void> Function()? beforeAccessToken;

  @override
  Future<String> accessToken() async {
    await beforeAccessToken?.call();
    return super.accessToken();
  }

  @override
  Future<String> refreshAccessToken() async =>
      token = 'fresh-token-${++refreshes}';
}

class _RemoteFile {
  _RemoteFile(this.id, this.version, this.content)
    : properties = {
        'kind': 'song',
        'id': _songId,
        'hash': syncHash(content),
        'md5': _md5(content),
      };

  final String id;
  final Map<String, String> properties;
  int version;
  String content;

  void externalEdit(String body) {
    content = _chart(body);
    version += 10;
  }

  void acceptNormalizedEdit() {
    properties['hash'] = syncHash(content);
    properties['md5'] = _md5(content);
    version += 10;
  }

  JsonMap get metadata => {
    'id': id,
    'name': 'song-$_songId.cho',
    'version': version.toString(),
    'modifiedTime': DateTime.utc(2026, 1, version).toIso8601String(),
    'md5Checksum': _md5(content),
    'appProperties': properties,
  };
}

void main() {
  late Device device;
  late _RetryAuth auth;
  late Map<String, _RemoteFile> files;
  late List<String> operations;

  setUp(() async {
    device = await Device.create(MemoryCloud());
    addTearDown(device.close);
    auth = _RetryAuth()..connected = true;
    files = {};
    operations = [];
  });

  GoogleDriveSyncService syncWith(
    http.Response Function(http.Request request) mutate, {
    void Function(String fileId)? onMetadata,
    http.Response? Function(http.Request request)? metadataResponse,
  }) {
    final store = DriveAppDataStore(
      authorization: auth,
      folderId: 'visible',
      backoff: (_) => Duration.zero,
      client: MockClient((request) async {
        final id = request.url.pathSegments.last;
        if (request.method == 'GET' && id == 'visible') {
          return http.Response(
            '{"id":"visible","name":"Folder","mimeType":"application/vnd.google-apps.folder"}',
            200,
          );
        }
        if (request.method == 'GET' && id == 'files') {
          operations.add('list');
          return http.Response(
            jsonEncode({'files': files.values.map((f) => f.metadata).toList()}),
            200,
          );
        }
        if (request.method == 'GET') {
          final file = files[id];
          final media = request.url.queryParameters['alt'] == 'media';
          operations.add(media ? 'read $id' : 'get $id');
          if (!media) {
            onMetadata?.call(id);
            final response = metadataResponse?.call(request);
            if (response != null) return response;
          }
          if (file == null) return http.Response('', 404);
          return http.Response(
            media ? file.content : jsonEncode(file.metadata),
            200,
          );
        }
        operations.add('${request.method} $id');
        return mutate(request);
      }),
    );
    addTearDown(store.close);
    return GoogleDriveSyncService(
      repository: device.repo,
      auth: auth,
      store: store,
      concurrency: 1,
    );
  }

  for (final status in [401, 503]) {
    test(
      'folder refresh preserves an edit before PATCH retry after $status',
      () async {
        final file = files['chart'] = _RemoteFile('chart', 1, _chart(_original))
          ..externalEdit(_firstEdit);
        final staleUpload = file.content;
        var attempts = 0;
        final sync = syncWith((request) {
          expect(request.method, 'PATCH');
          if (++attempts == 1) {
            file.externalEdit(_secondEdit);
            return http.Response('', status);
          }
          file.content = staleUpload;
          file.acceptNormalizedEdit();
          return http.Response(jsonEncode(file.metadata), 200);
        });

        final report = await sync.sync();

        expect(file.content, _chart(_secondEdit));
        expect(report.skipCodes, ['remote_changed']);
        expect(report.downloaded, 0);
        expect(await device.body(_songId), isNull);
        expect(operations, [
          'list',
          'read chart',
          'get chart',
          'PATCH chart',
          'get chart',
        ]);
        expect(auth.refreshes, status == 401 ? 1 : 0);
      },
    );

    test(
      'duplicate cleanup preserves an edit before DELETE retry after $status',
      () async {
        final older = files['older'] = _RemoteFile(
          'older',
          1,
          _chart(_original),
        );
        files['newer'] = _RemoteFile('newer', 2, _chart(_original));
        var attempts = 0;
        final sync = syncWith((request) {
          expect(request.method, 'DELETE');
          if (++attempts == 1) {
            older.externalEdit(_secondEdit);
            return http.Response('', status);
          }
          files.remove('older');
          return http.Response('', 204);
        });

        final report = await sync.sync();

        expect(files['older']?.content, _chart(_secondEdit));
        expect(report.skipCodes, ['remote_changed']);
        expect(await device.body(_songId), _original);
        expect(operations, [
          'list',
          'read newer',
          'get older',
          'DELETE older',
          'get older',
        ]);
        expect(auth.refreshes, status == 401 ? 1 : 0);
      },
    );
  }

  test('folder refresh stops when cancelled during retry validation', () async {
    final file = files['chart'] = _RemoteFile('chart', 1, _chart(_original))
      ..externalEdit(_firstEdit);
    final before = file.metadata;
    var metadataReads = 0;
    late final GoogleDriveSyncService sync;
    sync = syncWith(
      (request) {
        expect(request.method, 'PATCH');
        return http.Response('', 503);
      },
      onMetadata: (id) {
        if (id == 'chart' && ++metadataReads == 2) sync.cancel();
      },
    );

    await expectLater(sync.sync(), throwsA(syncError('cancelled')));

    expect(metadataReads, 2);
    expect(operations.where((op) => op.startsWith('PATCH')), ['PATCH chart']);
    expect(file.metadata, before);
    expect(await device.body(_songId), isNull);
  });

  test(
    'duplicate cleanup stops when the account changes during retry validation',
    () async {
      files['older'] = _RemoteFile('older', 1, _chart(_original));
      files['newer'] = _RemoteFile('newer', 2, _chart(_original));
      var metadataReads = 0;
      final sync = syncWith(
        (request) {
          expect(request.method, 'DELETE');
          return http.Response('', 401);
        },
        onMetadata: (id) {
          if (id == 'older' && ++metadataReads == 2) auth.id = 'person-b';
        },
      );

      await expectLater(sync.sync(), throwsA(syncError('account_changed')));

      expect(auth.refreshes, 1);
      expect(metadataReads, 2);
      expect(operations.where((op) => op.startsWith('DELETE')), [
        'DELETE older',
      ]);
      expect(files.keys, ['older', 'newer']);
    },
  );

  for (final (error, missing) in [
    ('cancelled', true),
    ('account_changed', false),
  ]) {
    test(
      'duplicate retry reports $error even when metadata verification fails',
      () async {
        final older = files['older'] = _RemoteFile(
          'older',
          1,
          _chart(_original),
        );
        files['newer'] = _RemoteFile('newer', 2, _chart(_original));
        var metadataReads = 0;
        late final GoogleDriveSyncService sync;
        sync = syncWith(
          (request) {
            expect(request.method, 'DELETE');
            return http.Response('', 503);
          },
          onMetadata: (id) {
            if (id != 'older' || ++metadataReads != 2) return;
            if (missing) {
              sync.cancel();
              files.remove('older');
            } else {
              auth.id = 'person-b';
              older.externalEdit(_secondEdit);
            }
          },
          metadataResponse: (_) =>
              missing && metadataReads == 2 ? http.Response('', 404) : null,
        );

        await expectLater(sync.sync(), throwsA(syncError(error)));

        expect(metadataReads, 2);
        expect(operations.where((op) => op.startsWith('DELETE')), [
          'DELETE older',
        ]);
        expect(files['older']?.content, missing ? isNull : _chart(_secondEdit));
        auth.id = 'person-a';
        expect(await sync.lastSuccessfulSync(), isNull);
      },
    );
  }

  test(
    'the mutation retry uses the bearer refreshed by retry validation',
    () async {
      final file = files['chart'] = _RemoteFile('chart', 1, _chart(_original))
        ..externalEdit(_firstEdit);
      final writeBearers = <String?>[];
      final sync = syncWith(
        (request) {
          expect(request.method, 'PATCH');
          final bearer = request.headers['authorization'];
          writeBearers.add(bearer);
          if (bearer != 'Bearer fresh-token-2') return http.Response('', 401);
          file.acceptNormalizedEdit();
          return http.Response(jsonEncode(file.metadata), 200);
        },
        metadataResponse: (request) =>
            request.headers['authorization'] == 'Bearer fresh-token-1'
            ? http.Response('', 401)
            : null,
      );

      final report = await sync.sync();

      expect(report.skipCodes, isEmpty);
      expect(await device.body(_songId), _firstEdit);
      expect(auth.refreshes, 2);
      expect(writeBearers, ['Bearer stale-token', 'Bearer fresh-token-2']);
    },
  );

  test(
    'no token lookup can block between retry validation and PATCH',
    () async {
      final file = files['chart'] = _RemoteFile('chart', 1, _chart(_original))
        ..externalEdit(_firstEdit);
      final staleUpload = file.content;
      final tokenBlocked = Completer<void>();
      final releaseToken = Completer<void>();
      var awaitingRetryPatch = false;
      var metadataReads = 0;
      var attempts = 0;
      auth.beforeAccessToken = () async {
        if (!awaitingRetryPatch) return;
        tokenBlocked.complete();
        await releaseToken.future;
      };
      final sync = syncWith(
        (request) {
          expect(request.method, 'PATCH');
          if (++attempts == 1) return http.Response('', 503);
          awaitingRetryPatch = false;
          file.content = staleUpload;
          file.acceptNormalizedEdit();
          return http.Response(jsonEncode(file.metadata), 200);
        },
        onMetadata: (id) {
          if (id == 'chart' && ++metadataReads == 2) awaitingRetryPatch = true;
        },
      );

      final syncing = sync.sync();
      final blocked = await Future.any([
        syncing.then((_) => false),
        tokenBlocked.future.then((_) => true),
      ]);
      if (blocked) {
        file.externalEdit(_secondEdit);
        releaseToken.complete();
      }
      final report = await syncing;

      expect(
        blocked,
        isFalse,
        reason: 'Extra lookup lets a stale PATCH overwrite an external edit',
      );
      expect(report.skipCodes, isEmpty);
      expect(attempts, 2);
      expect(await device.body(_songId), _firstEdit);
    },
  );

  test('folder refresh retries when the Drive file is unchanged', () async {
    final file = files['chart'] = _RemoteFile('chart', 1, _chart(_original))
      ..externalEdit(_firstEdit);
    var attempts = 0;
    final sync = syncWith((request) {
      expect(request.method, 'PATCH');
      if (++attempts == 1) return http.Response('', 503);
      file.acceptNormalizedEdit();
      return http.Response(jsonEncode(file.metadata), 200);
    });

    final report = await sync.sync();

    expect(report.skipCodes, isEmpty);
    expect(report.downloaded, 1);
    expect(await device.body(_songId), _firstEdit);
    expect(attempts, 2);
  });

  test(
    'a PATCH that succeeded without a response converges on the next sync',
    () async {
      final file = files['chart'] = _RemoteFile('chart', 1, _chart(_original))
        ..externalEdit(_firstEdit);
      final sync = syncWith((request) {
        expect(request.method, 'PATCH');
        file.acceptNormalizedEdit();
        throw http.ClientException('Response lost');
      });

      final deferred = await sync.sync();
      expect(deferred.skipCodes, ['remote_changed']);
      expect(deferred.downloaded, 0);

      final recovered = await sync.sync();
      expect(recovered.skipCodes, isEmpty);
      expect(recovered.downloaded, 1);
      expect(await device.body(_songId), _firstEdit);
      expect(operations.where((op) => op.startsWith('PATCH')), ['PATCH chart']);
    },
  );

  test('a DELETE that succeeded without a response leaves no retry', () async {
    files['older'] = _RemoteFile('older', 1, _chart(_original));
    files['newer'] = _RemoteFile('newer', 2, _chart(_original));
    final sync = syncWith((request) {
      expect(request.method, 'DELETE');
      files.remove('older');
      throw http.ClientException('Response lost');
    });

    final report = await sync.sync();

    expect(report.skipCodes, isEmpty);
    expect(await device.body(_songId), _original);
    expect(files.keys, ['newer']);
    expect(operations.where((op) => op.startsWith('DELETE')), ['DELETE older']);
  });
}
