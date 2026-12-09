import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:singbook/providers/extra/cdcat.dart';
import 'package:singbook/providers/provider.dart';
import '../../../tool/source_maintenance.dart' show DesktopMaintenanceClient;

void main() {
  final enabled = Platform.environment['SINGBOOK_LIVE_CDCAT_CHECK'] == '1';
  test(
    'two independent release tracks retain safe metadata and attribution',
    () async {
      final transport = ProviderTransport(
        client: DesktopMaintenanceClient(),
        hostInterval: Duration.zero,
        maxRetries: 0,
      );
      final provider = CdcatProvider(
        transport,
        interval: const Duration(seconds: 1),
      );
      final evidence = <Map<String, dynamic>>[];
      try {
        for (final sample in [
          (
            query: 'Plastic Stars',
            id: '1855',
            title: 'Plastic Stars(feat. \u521d\u97f3\u30df\u30af)',
            artist: 'Tsubusare BOZZ',
            album: 'New Liquid',
          ),
          (
            query: '\u591c\u594f\u82b1',
            id: '3098',
            title: '\u591c\u594f\u82b1',
            artist: 'YURiKA',
            album: 'Summer Pockets Original SoundTrack',
          ),
        ]) {
          final rows = await provider.search(sample.query);
          final exact = rows
              .where(
                (r) =>
                    r.id == sample.id &&
                    r.title == sample.title &&
                    r.artist == sample.artist &&
                    r.album == sample.album,
              )
              .toList();
          expect(
            exact,
            hasLength(1),
            reason: 'publisher search and detail must preserve exact identity',
          );
          final result = await provider.resolve(exact.single);
          final serialized = jsonEncode(result.toJson());
          expect(result.body, isEmpty);
          expect(result.attribution, contains('CDCat'));
          expect(serialized, contains('CC BY-SA 4.0'));
          expect(serialized, isNot(contains('image_url')));
          expect(serialized, isNot(contains('img.cdcat.net')));
          expect(result.extra.containsKey('originalPayloads'), isFalse);
          evidence.add({
            'id': sample.id,
            'status': 'healthy',
            'albumMatch': true,
            'trackPerformerMatch': true,
            'attributionPresent': true,
            'license': 'CC BY-SA 4.0',
            'rawPayloadRetained': false,
            'artworkRetained': false,
            'lyricsRetained': false,
          });
        }
        final dir = Directory('artifacts/cdcat-qualification');
        await dir.create(recursive: true);
        await File('${dir.path}/live.json').writeAsString(
          const JsonEncoder.withIndent('  ').convert({
            'schemaVersion': 1,
            'runtime': 'windows-flutter-test-desktop-maintenance-client',
            'measuredAt': DateTime.now().toUtc().toIso8601String(),
            'scope': 'candidate adapter; not production health',
            'canaries': evidence,
          }),
        );
      } finally {
        await transport.close();
      }
    },
    skip: enabled ? false : 'opt-in live CDCat test',
  );
}
