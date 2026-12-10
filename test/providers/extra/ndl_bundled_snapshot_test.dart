import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:singbook/providers/extra/ndl_bundled_snapshot.dart';
import 'package:singbook/providers/extra/ndl_projected_snapshot.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const manifest = NdlBundledSnapshot.manifest;

  test('Flutter bundles the exact NDL metadata projection', () async {
    final bytes = await NdlBundledSnapshot.load(manifest.assetBytes);
    expect(bytes.length, 2206496);
    expect(
      sha256.convert(bytes).toString(),
      'ff9eedce3eac55bbad7a2ce0adc68f00b67e0501f17d0f489637f548acb7ffea',
    );

    final envelope = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    expect(
      envelope.keys,
      unorderedEquals(['schemaVersion', 'source', 'records']),
    );
    expect(envelope['schemaVersion'], 1);
    expect(envelope['source'], {
      'name': 'National Diet Library Historical Recordings Collection',
      'attribution': 'National Diet Library, Historical Recordings Collection',
      'url': 'https://www.ndl.go.jp/en/dlib/standards/opendataset/',
      'licenseScope': 'Public-domain bibliographic metadata only',
      'snapshotDate': '2026-02-02',
      'tsvSha256':
          'ed695706a2c389b0ef60668f17d73a03446c632f0cbaba3310a4173a4bba987e',
      'tsvBytes': 1494219,
      'zipSha256':
          '59316685ef80ae3d50f24c1d7a486a12422aed2edc286677bee6500b413b8e6a',
      'recordCount': 6137,
    });
    final dataset = NdlProjectedSnapshotVerifier.verify(
      bytes,
      manifest: manifest,
    );
    expect(dataset.length, 6137);

    final march = dataset.lookupPid('info:ndljp/pid/8266885')!;
    final song = dataset.lookupPid('info:ndljp/pid/8266886')!;
    expect(march.title, '産業報国行進曲');
    expect(song.title, '産業報国歌');
    expect(song.creatorCredits, ['北原　白秋[作詞]', '高階　哲夫[作曲]', '徳山　璉']);
    expect(song.publisher, 'ビクター');
    expect(song.publicationDate, isNull);
    expect(song.productNumber, 'PR-205');
    expect(song.genre, '軍歌');
    expect(song.accessRestriction, 'インターネット公開');
    expect(song.copyrightStatus, '保護期間満了');
    expect(song.archivePage, Uri.https('dl.ndl.go.jp', '/pid/8266886'));

    final peace = dataset.searchTitle('怎様実現平和 1', limit: 1).single;
    expect(peace.pid, 'info:ndljp/pid/1316680');
    expect(peace.title, '怎様実現平和　１');
  });

  test('wrong requested cap fails before the bundle is read', () async {
    const channel = 'flutter/assets';
    final messenger = binding.defaultBinaryMessenger;
    var requests = 0;
    messenger.setMockMessageHandler(channel, (_) async {
      requests++;
      return null;
    });
    addTearDown(() => messenger.setMockMessageHandler(channel, null));

    await expectLater(
      NdlBundledSnapshot.load(manifest.assetBytes - 1),
      throwsFormatException,
    );
    expect(requests, 0);
  });

  test('truncated bundle resource fails at the loader', () async {
    const channel = 'flutter/assets';
    final messenger = binding.defaultBinaryMessenger;
    messenger.setMockMessageHandler(channel, (_) async => ByteData(1));
    addTearDown(() => messenger.setMockMessageHandler(channel, null));

    await expectLater(
      NdlBundledSnapshot.load(manifest.assetBytes),
      throwsFormatException,
    );
  });

  test('same-size tampering fails runtime SHA-256 verification', () async {
    final bytes = await NdlBundledSnapshot.load(manifest.assetBytes);
    final altered = Uint8List.fromList(bytes)..[0] = 0;
    expect(
      () => NdlProjectedSnapshotVerifier.verify(altered, manifest: manifest),
      throwsA(
        isA<FormatException>().having(
          (error) => error.message,
          'message',
          'NDL projected snapshot SHA-256 mismatch',
        ),
      ),
    );
  });
}
