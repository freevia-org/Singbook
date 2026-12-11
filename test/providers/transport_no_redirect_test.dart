import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:singbook/providers/transport.dart';

void main() {
  test(
    'refusal never exposes location or body, including malformed locations',
    () async {
      for (final location in [
        null,
        'http://[broken',
        'https://other.example/?token=secret',
      ]) {
        var requests = 0;
        final transport = ProviderTransport(
          hostInterval: Duration.zero,
          maxRetries: 0,
          client: MockClient((_) async {
            requests++;
            return http.Response(
              'secret-body',
              302,
              headers: location == null ? {} : {'location': location},
            );
          }),
        );
        try {
          await expectLater(
            transport.getTextNoRedirects(
              Uri.parse('https://source.example/start'),
            ),
            throwsA(
              isA<ProviderException>()
                  .having((e) => e.code, 'code', 'redirect')
                  .having((e) => e.message, 'message', 'HTTP 302'),
            ),
          );
          expect(requests, 1);
        } finally {
          await transport.close();
        }
      }
    },
  );
  test('ordinary 304 fails while conditional 304 remains supported', () async {
    final transport = ProviderTransport(
      hostInterval: Duration.zero,
      maxRetries: 0,
      client: MockClient((_) async => http.Response('', 304)),
    );
    try {
      final uri = Uri.parse('https://source.example/start');
      await expectLater(
        transport.getTextNoRedirects(uri),
        throwsA(
          isA<ProviderException>().having((e) => e.code, 'code', 'redirect'),
        ),
      );
      final result = await transport.getConditionalJson(uri, etag: '"v1"');
      expect(result.notModified, true);
    } finally {
      await transport.close();
    }
  });
  for (final code in [301, 302, 303, 307, 308]) {
    for (final target in [
      'https://source.example/target',
      'https://other.example/target',
    ]) {
      for (final bytes in [false, true]) {
        test(
          'refuses $code to $target for ${bytes ? 'bytes' : 'text'} without a second request',
          () async {
            final seen = <Uri>[];
            final transport = ProviderTransport(
              hostInterval: Duration.zero,
              maxRetries: 0,
              redirectHosts: {'other.example'},
              client: MockClient((req) async {
                seen.add(req.url);
                return http.Response('', code, headers: {'location': target});
              }),
            );
            try {
              final url = Uri.parse('https://source.example/start');
              final request = bytes
                  ? transport.getBytesNoRedirects(
                      url,
                      allowedHosts: {'source.example', 'other.example'},
                    )
                  : transport.getTextNoRedirects(
                      url,
                      allowedHosts: {'source.example', 'other.example'},
                    );
              await expectLater(
                request,
                throwsA(
                  isA<ProviderException>().having(
                    (e) => e.code,
                    'code',
                    'redirect',
                  ),
                ),
              );
              expect(seen, [url]);
            } finally {
              await transport.close();
            }
          },
        );
      }
    }
  }
  test(
    'default follows same-host and rejects unapproved cross-host redirects',
    () async {
      final seen = <Uri>[];
      var target = 'https://source.example/next';
      final transport = ProviderTransport(
        hostInterval: Duration.zero,
        maxRetries: 0,
        client: MockClient((req) async {
          seen.add(req.url);
          return req.url.path == '/start'
              ? http.Response('', 302, headers: {'location': target})
              : http.Response('ok', 200);
        }),
      );
      try {
        expect(
          await transport.getText(Uri.parse('https://source.example/start')),
          'ok',
        );
        expect(seen.map((u) => u.path), ['/start', '/next']);
        seen.clear();
        target = 'https://other.example/next';
        await expectLater(
          transport.getText(Uri.parse('https://source.example/start')),
          throwsA(
            isA<ProviderException>().having((e) => e.code, 'code', 'redirect'),
          ),
        );
        expect(seen, hasLength(1));
      } finally {
        await transport.close();
      }
    },
  );
  test('default follows explicitly allowed host within host policy', () async {
    final seen = <Uri>[];
    final transport = ProviderTransport(
      hostInterval: Duration.zero,
      maxRetries: 0,
      redirectHosts: {'other.example'},
      client: MockClient((req) async {
        seen.add(req.url);
        return req.url.host == 'source.example'
            ? http.Response(
                '',
                302,
                headers: {'location': 'https://other.example/next'},
              )
            : http.Response.bytes(utf8.encode('ok'), 200);
      }),
    );
    try {
      expect(
        utf8.decode(
          await transport.getBytes(
            Uri.parse('https://source.example/start'),
            allowedHosts: {'source.example', 'other.example'},
          ),
        ),
        'ok',
      );
      expect(seen.map((u) => u.host), ['source.example', 'other.example']);
    } finally {
      await transport.close();
    }
  });
  test('no-redirect mode preserves ordinary retry and cancellation', () async {
    var count = 0;
    final transport = ProviderTransport(
      hostInterval: Duration.zero,
      maxRetries: 1,
      retryBaseDelay: Duration.zero,
      client: MockClient((req) async {
        count++;
        return http.Response(count == 1 ? '' : 'ok', count == 1 ? 503 : 200);
      }),
    );
    try {
      expect(
        await transport.getTextNoRedirects(
          Uri.parse('https://source.example/start'),
        ),
        'ok',
      );
      expect(count, 2);
      final cancel = CancellationToken()..cancel();
      await expectLater(
        transport.getBytesNoRedirects(
          Uri.parse('https://source.example/start'),
          cancel: cancel,
        ),
        throwsA(
          isA<ProviderException>().having((e) => e.code, 'code', 'cancelled'),
        ),
      );
      expect(count, 2);
    } finally {
      await transport.close();
    }
  });
}
