import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:singbook/providers/extra/cdcat.dart';
import 'package:singbook/providers/provider.dart';
import '../../../tool/source_maintenance.dart' show DesktopMaintenanceClient;

class _CountedClient extends http.BaseClient {
  final _delegate = DesktopMaintenanceClient();
  int requests = 0;
  int failures = 0;
  final statuses = <String, int>{};
  final timestamps = <String>[];
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests++;
    timestamps.add(DateTime.now().toUtc().toIso8601String());
    try {
      final response = await _delegate.send(request);
      final code = '${response.statusCode}';
      statuses[code] = (statuses[code] ?? 0) + 1;
      return response;
    } catch (_) {
      failures++;
      rethrow;
    }
  }

  @override
  void close() => _delegate.close();
}

void main() {
  final enabled = Platform.environment['SINGBOOK_LIVE_CDCAT_CHECK'] == '1';
  test(
    'full query fallback keeps qualified titles conservative',
    () async {
      final client = _CountedClient();
      final transport = ProviderTransport(
        client: client,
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
          (query: 'Plastic Stars Tsubusare BOZZ', id: '1855', expected: false),
          (query: '夜奏花 YURiKA', id: '3098', expected: true),
        ]) {
          final before = client.requests;
          final rows = await provider.search(sample.query);
          final found = rows.any(
            (r) =>
                r.id == sample.id &&
                (sample.id != '3098' ||
                    (r.title == '夜奏花' && r.artist == 'YURiKA')),
          );
          evidence.add({
            'id': sample.id,
            'expected': sample.expected,
            'found': found,
            'requests': client.requests - before,
          });
        }
        final dir = Directory('artifacts/cdcat-qualification');
        await dir.create(recursive: true);
        await File('${dir.path}/full-query-fallback.json').writeAsString(
          const JsonEncoder.withIndent('  ').convert({
            'scope': 'candidate adapter; not production health',
            'measuredAt': DateTime.now().toUtc().toIso8601String(),
            'canaries': evidence,
            'httpDiagnostics': {
              'host': 'api.cdcat.net',
              'requests': client.requests,
              'statuses': client.statuses,
              'networkFailures': client.failures,
              'requestTimestamps': client.timestamps,
            },
          }),
        );
        expect(evidence.every((e) => e['found'] == e['expected']), isTrue);
      } finally {
        await transport.close();
      }
    },
    skip: enabled ? false : 'opt-in live CDCat test',
  );
  test(
    'two independent release tracks retain safe metadata and attribution',
    () async {
      final client = _CountedClient();
      final transport = ProviderTransport(
        client: client,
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
            'httpDiagnostics': {
              'host': 'api.cdcat.net',
              'requests': client.requests,
              'statuses': client.statuses,
              'networkFailures': client.failures,
              'requestTimestamps': client.timestamps,
            },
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
