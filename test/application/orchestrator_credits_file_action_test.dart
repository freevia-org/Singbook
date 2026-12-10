import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:share_plus/share_plus.dart';
import 'package:singbook/application/file_actions.dart';
import 'package:singbook/application/orchestrator_credits_zip.dart';
import 'package:singbook/domain/models.dart';

const revision = 'ef8a5447a7610e9d4d7efcc4fb390032a29db8f7';
const url =
    'https://raw.githubusercontent.com/ShakaLei/open-source-orchestrator/$revision/catalog/artist/song.pro';
SongDocument fixture({bool valid = true}) {
  const candidate = SongCandidate(
    providerId: 'orchestrator',
    id: 'artist/song.pro',
    title: 'Song',
    artist: 'Artist',
    url: url,
    metadata: {'repositoryRevision': revision},
  );
  final source = SourceResult(
    candidate: candidate,
    body: '[C]Words',
    extra: {
      'sourceDocumentId': candidate.identity,
      'revision': revision,
      'rights': {
        'source': 'orchestrator',
        'sourceId': candidate.id,
        'sourceUrl': url,
        'license': 'CC BY-SA 4.0 (project statement)',
      },
    },
  );
  return SongDocument(
    id: 'test',
    title: 'Song',
    artist: 'Artist',
    body: '[C]Words',
    sources: [source],
    extra: {
      'selectedSourceId': valid ? source.id : 'orchestrator:missing/song.pro',
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('desktop save receives ZIP and cancel preserves result', () async {
    Uint8List? bytes;
    String? name, mime;
    var cancel = false;
    final actions = VerseFileActions(
      platform: TargetPlatform.windows,
      saveFile: ({required fileName, required bytes, required mimeType}) async {
        name = fileName;
        mime = mimeType;
        return cancel ? null : Uri.file('C:/test/song.zip');
      },
    );
    // Capture bytes separately to inspect the actual external package.
    final capture = VerseFileActions(
      platform: TargetPlatform.windows,
      saveFile: ({required fileName, required bytes, required mimeType}) async {
        name = fileName;
        mime = mimeType;
        return Uri.dataFromBytes(bytes, mimeType: mimeType);
      },
    );
    final prepared = composeOrchestratorCreditsZip(fixture());
    final result = await capture.sharePreparedCreditsZip(prepared, 'Song');
    bytes = Uri.parse(result.raw).data!.contentAsBytes();
    expect(bytes, orderedEquals(prepared));
    expect(name, 'Song-credits.zip');
    expect(mime, 'application/zip');
    expect(ZipDecoder().decodeBytes(bytes).files.map((e) => e.name).toSet(), {
      'chart.cho',
      'CREDITS.txt',
    });
    cancel = true;
    expect(
      (await actions.sharePreparedCreditsZip(
        composeOrchestratorCreditsZip(fixture()),
        'Song',
      )).status,
      ShareResultStatus.dismissed,
    );
  });
  test(
    'mobile share passes archive and cleans dismissed temporary file',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'credits-share-test-',
      );
      addTearDown(() => directory.delete(recursive: true));
      String? sharePath;
      final actions = VerseFileActions(
        platform: TargetPlatform.iOS,
        temporaryDirectory: () async => directory,
        shareFiles: (params) async {
          final xfile = params.files!.single;
          sharePath = xfile.path;
          expect(xfile.mimeType, 'application/zip');
          final zip = ZipDecoder().decodeBytes(
            await File(xfile.path).readAsBytes(),
          );
          expect(
            utf8.decode(zip.findFile('CREDITS.txt')!.content as List<int>),
            contains('Per-work rights are unverified'),
          );
          return const ShareResult('', ShareResultStatus.dismissed);
        },
      );
      expect(
        (await actions.sharePreparedCreditsZip(
          composeOrchestratorCreditsZip(fixture()),
          'Song',
        )).status,
        ShareResultStatus.dismissed,
      );
      expect(await File(sharePath!).exists(), isFalse);
    },
  );
}
