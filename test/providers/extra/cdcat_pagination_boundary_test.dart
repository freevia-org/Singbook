import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:singbook/providers/extra/cdcat.dart';
import 'package:singbook/providers/provider.dart';

void main() {
  late ProviderTransport transport;
  late CdcatProvider provider;
  late List<Uri> requests;
  late int searchRows;
  setUp(() {
    requests = [];
    searchRows = 5;
    transport = ProviderTransport(
      hostInterval: Duration.zero,
      maxRetries: 0,
      client: MockClient((req) async {
        requests.add(req.url);
        final isSearch = req.url.path == '/v1/search';
        final id = isSearch ? 0 : int.parse(req.url.pathSegments.last);
        final data = isSearch
            ? {
                // No authoritative completeness claim accompanies this page.
                'results': [
                  for (var n = 1; n <= searchRows; n++)
                    {'type': 'track', 'id': n, 'title': 'Shared title'},
                ],
              }
            : {
                'id': id,
                'title': 'Shared title',
                'duration': 180,
                'album': {'title': 'Same album'},
                'credits': [
                  {
                    'role': 'artist',
                    'artist': {
                      'id': 42,
                      'name': id == 3 ? 'Artist' : 'Other artist',
                    },
                  },
                ],
              };
        return http.Response(jsonEncode({'success': true, 'data': data}), 200);
      }),
    );
    provider = CdcatProvider(transport, interval: Duration.zero);
  });
  tearDown(() async => transport.close());

  const foreign = SongCandidate(
    providerId: 'other',
    id: 'foreign',
    title: 'Shared title',
    artist: 'Artist',
    album: 'Same album',
    durationSeconds: 180,
  );

  test('one matching row in a full page cannot establish uniqueness', () async {
    final visible = await provider.search('Shared title');
    expect(visible, hasLength(5));
    expect(visible.where((row) => row.artist == foreign.artist), hasLength(1));
    final before = requests.length;
    expect(
      await provider.searchForSelection(
        foreign,
        fallbackQuery: 'Shared title Artist',
      ),
      isEmpty,
    );
    await expectLater(
      provider.resolve(foreign),
      throwsA(isA<ProviderException>()),
    );
    expect(requests, hasLength(before));
  });

  test(
    'foreign candidate cannot claim uniqueness from full or partial page',
    () async {
      // Any number of rows may be truncated when response completeness is not
      // established, including an apparently unique single result.
      for (final count in [1, 5]) {
        searchRows = count;
        expect(
          await provider.searchForSelection(
            foreign,
            fallbackQuery: 'Shared title Artist',
          ),
          isEmpty,
        );
        await expectLater(
          provider.resolve(foreign),
          throwsA(
            isA<ProviderException>().having(
              (e) => e.code,
              'code',
              'identity_mismatch',
            ),
          ),
        );
        expect(requests, isEmpty);
      }
    },
  );

  test(
    'user can browse bounded results and explicitly resolve its chosen track',
    () async {
      final rows = await provider.search('Shared title');
      expect(rows, hasLength(5));
      expect(requests, hasLength(6));
      final selected = rows.singleWhere((r) => r.id == '3');
      final resolved = await provider.resolve(selected);
      expect(resolved.candidate.id, '3');
      expect(resolved.candidate.artist, 'Artist');
      expect(resolved.body, isEmpty);
      expect(resolved.extra['metadataOnly'], true);
      expect(requests, hasLength(7));
    },
  );

  test(
    'pre-cancelled contextual and foreign resolve perform no requests',
    () async {
      final cancel = CancellationToken()..cancel();
      await expectLater(
        provider.searchForSelection(
          foreign,
          fallbackQuery: 'x',
          cancel: cancel,
        ),
        throwsA(
          isA<ProviderException>().having((e) => e.code, 'code', 'cancelled'),
        ),
      );
      await expectLater(
        provider.resolve(foreign, cancel: cancel),
        throwsA(
          isA<ProviderException>().having((e) => e.code, 'code', 'cancelled'),
        ),
      );
      expect(requests, isEmpty);
    },
  );
}
