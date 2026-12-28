import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/LoginPage/services/network_service.dart';

/// `NetworkService.fetchDatabaseList` against a real loopback HTTP server, so
/// the status codes, bodies and refused connections are the real thing.
void main() {
  late HttpServer server;
  late String base;
  final seen = <String>[];

  Future<void> serve(void Function(HttpRequest request) handler) async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${server.port}';
    server.listen((request) {
      seen.add('${request.method} ${request.uri.path}');
      handler(request);
    });
  }

  void json(HttpRequest request, Object body, {int status = 200}) {
    request.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(body))
      ..close();
  }

  setUp(seen.clear);
  tearDown(() async => server.close(force: true));

  group('fetchDatabaseList', () {
    test('returns the databases the server lists', () async {
      await serve(
        (r) => json(r, {
          'jsonrpc': '2.0',
          'id': 1,
          'result': ['a', 'b'],
        }),
      );

      expect(await NetworkService().fetchDatabaseList(base), ['a', 'b']);
      expect(seen, ['POST /web/database/list']);
    });

    test('a trailing slash on the address does not double the path', () async {
      await serve(
        (r) => json(r, {
          'result': ['only'],
        }),
      );

      expect(await NetworkService().fetchDatabaseList('$base/'), ['only']);
      expect(seen, ['POST /web/database/list']);
    });

    test('works over plain http:// as typed', () async {
      await serve(
        (r) => json(r, {
          'result': ['plain'],
        }),
      );

      // `base` is http:// — nothing may rewrite it to https://.
      expect(base, startsWith('http://'));
      expect(await NetworkService().fetchDatabaseList(base), ['plain']);
    });

    test('a redirect to https:// is reported with where it points', () async {
      await serve((request) {
        request.response
          ..statusCode = 301
          ..headers.set(
            'Location',
            'https://odoo.example.com/web/database/list',
          )
          ..close();
      });

      final error = await NetworkService()
          .fetchDatabaseList(base)
          .then<Object?>((_) => null, onError: (Object e) => e);

      expect(error, isA<ServerRedirectException>());
      final redirect = error as ServerRedirectException;
      expect(redirect.statusCode, 301);
      expect(redirect.location, 'https://odoo.example.com/web/database/list');
      expect(redirect.redirectedProtocol, 'https://');
      // The redirect is not followed or replayed.
      expect(seen, ['POST /web/database/list']);
    });

    test('every redirect status is reported, not only 301', () async {
      for (final status in [302, 303, 307, 308]) {
        await serve((request) {
          request.response
            ..statusCode = status
            ..headers.set('Location', 'https://x.example.com/')
            ..close();
        });
        await expectLater(
          NetworkService().fetchDatabaseList(base),
          throwsA(
            isA<ServerRedirectException>().having(
              (e) => e.statusCode,
              'statusCode',
              status,
            ),
          ),
        );
        await server.close(force: true);
      }
      // `tearDown` closes the last one again, which is a no-op.
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    });

    test('a relative or missing Location names no protocol', () async {
      await serve((request) {
        request.response
          ..statusCode = 302
          ..headers.set('Location', '/web/login')
          ..close();
      });
      final relative = await NetworkService()
          .fetchDatabaseList(base)
          .then<Object?>((_) => null, onError: (Object e) => e);
      expect((relative as ServerRedirectException).redirectedProtocol, isNull);

      await server.close(force: true);
      await serve((request) {
        request.response
          ..statusCode = 302
          ..close();
      });
      final missing = await NetworkService()
          .fetchDatabaseList(base)
          .then<Object?>((_) => null, onError: (Object e) => e);
      expect((missing as ServerRedirectException).location, isNull);
    });

    test('a disabled database list is its own exception', () async {
      await serve(
        (r) => json(r, {
          'error': {
            'data': {'message': 'Database management functions blocked'},
          },
        }),
      );

      await expectLater(
        NetworkService().fetchDatabaseList(base),
        throwsA(
          isA<DatabaseListingDisabledException>().having(
            (e) => e.message,
            'message',
            contains('Database management functions blocked'),
          ),
        ),
      );
    });

    test('a null result also means the list is disabled', () async {
      await serve((r) => json(r, {'result': null}));

      await expectLater(
        NetworkService().fetchDatabaseList(base),
        throwsA(isA<DatabaseListingDisabledException>()),
      );
    });

    test('a web page instead of JSON is a FormatException', () async {
      await serve((request) {
        request.response
          ..statusCode = 400
          ..headers.contentType = ContentType.html
          ..write('<html>The plain HTTP request was sent to HTTPS port</html>')
          ..close();
      });

      await expectLater(
        NetworkService().fetchDatabaseList(base),
        throwsA(isA<FormatException>()),
      );
    });

    test('nothing listening is a SocketException', () async {
      await serve((r) => json(r, {'result': []}));
      final closedBase = base;
      await server.close(force: true);

      await expectLater(
        NetworkService().fetchDatabaseList(closedBase),
        throwsA(isA<SocketException>()),
      );
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    });
  });

  group('describeConnectionError', () {
    test('an http -> https redirect says to switch to https', () {
      final error = ServerRedirectException(
        301,
        'https://odoo.example.com/web/database/list',
        Uri.parse('http://odoo.example.com/web/database/list'),
      );

      final message = describeConnectionError(error, protocol: 'http://');
      expect(message, contains('redirects http:// requests to https://'));
      expect(message, contains('Switch the protocol to https://'));
    });

    test('a redirect to the same scheme does not claim a protocol problem', () {
      final error = ServerRedirectException(
        302,
        'https://odoo.example.com/elsewhere',
        Uri.parse('https://odoo.example.com/web/database/list'),
      );

      final message = describeConnectionError(error, protocol: 'https://');
      expect(message, isNot(contains('redirects https://')));
      expect(message, contains('redirected'));
    });

    test('a TLS failure on https:// suggests http://', () {
      final message = describeConnectionError(
        const HandshakeException('WRONG_VERSION_NUMBER'),
        protocol: 'https://',
      );
      expect(message, contains('switch the protocol to http://'));
    });

    test('a TLS answer to an http:// attempt suggests https://', () {
      final message = describeConnectionError(
        const TlsException('bad'),
        protocol: 'http://',
      );
      expect(message, contains('Switch the protocol to https://'));
    });

    test('a web page where JSON was expected points at the other scheme', () {
      final overHttp = describeConnectionError(
        const FormatException('Unexpected character <html>'),
        protocol: 'http://',
      );
      expect(overHttp, contains('https://'));

      final overHttps = describeConnectionError(
        const FormatException('Unexpected character <html>'),
        protocol: 'https://',
      );
      expect(overHttps, contains('http://'));
    });

    test('socket failures are told apart', () {
      String describe(String text) =>
          describeConnectionError(SocketException(text), protocol: 'https://');

      expect(describe('Failed host lookup: x'), contains('Server not found'));
      expect(describe('Connection refused'), contains('Connection refused'));
      expect(describe('Network is unreachable'), contains('No network'));
      expect(describe('Connection timed out'), contains('timed out'));
      expect(describe('something else'), contains('Could not connect'));
    });

    test('a timeout suggests trying the other protocol', () {
      final message = describeConnectionError(
        TimeoutException('slow'),
        protocol: 'https://',
      );
      expect(message, contains('timed out'));
      expect(message, contains('http://'));
    });

    test('a disabled list keeps the server message', () {
      final message = describeConnectionError(
        DatabaseListingDisabledException('Listing is off.'),
        protocol: 'https://',
      );
      expect(message, 'Listing is off.');
    });

    test('anything unknown still names the protocol switch', () {
      final message = describeConnectionError(
        StateError('boom'),
        protocol: 'https://',
      );
      expect(message, contains('http://'));
      expect(message, contains('https://'));
    });
  });
}
