import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobo_manufacturing_app/shared/utils/database_expiry.dart';
import 'package:mobo_manufacturing_app/shared/utils/odoo_error.dart';
import 'package:odoo_rpc/odoo_rpc.dart';

/// "This database has expired" — Enterprise's `expiration_date`, judged the way
/// the Odoo web client does: `Math.round(daysLeft) <= 0` is expired.
void main() {
  final now = DateTime.utc(2026, 10, 13, 12);

  group('DatabaseExpiredException', () {
    test('reads exactly as the expiry message', () {
      expect(
        const DatabaseExpiredException().toString(),
        'This database has expired. Please contact your administrator or '
        'Odoo to renew the subscription.',
      );
      expect(
        const DatabaseExpiredException().toString(),
        DatabaseExpiredException.message,
      );
    });

    test('is shown as is, without an exception-class prefix', () {
      expect(
        odooErrorMessage(const DatabaseExpiredException(), fallback: 'x'),
        DatabaseExpiredException.message,
      );
    });
  });

  group('DatabaseExpiry.hasExpired', () {
    bool expired(Object? value) => DatabaseExpiry.hasExpired(value, now: now);

    test('a date in the past has expired', () {
      expect(expired('2026-01-01 00:00:00'), isTrue);
    });

    test('a date in the future has not', () {
      expect(expired('2027-01-01 00:00:00'), isFalse);
    });

    test('a date without a time is read as midnight UTC', () {
      expect(expired('2026-10-12'), isTrue);
      expect(expired('2026-10-20'), isFalse);
    });

    test('exactly now has expired', () {
      expect(expired('2026-10-13 12:00:00'), isTrue);
    });

    test('11h59m left counts as expired', () {
      expect(expired('2026-10-13 23:59:00'), isTrue);
    });

    test('23h59m left has not expired', () {
      expect(expired('2026-10-14 11:59:00'), isFalse);
    });

    test('exactly 12h left has not expired', () {
      expect(expired('2026-10-14 00:00:00'), isFalse);
    });

    test('12h past has expired', () {
      expect(expired('2026-10-13 00:00:00'), isTrue);
    });

    test('accepts the ISO "T" form, with a fractional-second or zone tail', () {
      expect(expired('2026-10-13T11:00:00'), isTrue);
      expect(expired('2026-10-13T11:00:00.123456'), isTrue);
      expect(expired('2026-10-13T11:00:00Z'), isTrue);
      expect(expired('2026-10-13T11:00:00+05:30'), isTrue);
      expect(expired('2027-01-01T00:00:00.000Z'), isFalse);
    });

    test('anything that is not a date string is not expired', () {
      for (final value in [
        null,
        false,
        true,
        0,
        20200101,
        1.5,
        '',
        'never',
        ' 2020-01-01',
        '01/01/2020',
        '2020-1-1',
        <String>[],
        {'date': '2020-01-01'},
      ]) {
        expect(expired(value), isFalse, reason: '$value');
      }
    });

    test(
      'a date that matches the format but does not exist is not expired',
      () {
        for (final value in [
          '2020-13-01',
          '2020-00-10',
          '2020-02-30',
          '2021-02-29',
          '2020-01-32',
          '2020-01-01 25:00:00',
          '2020-01-01 10:61:00',
          '2020-01-01 10:00:61',
        ]) {
          expect(expired(value), isFalse, reason: value);
        }
      },
    );

    test('a leap day that does exist is read normally', () {
      expect(expired('2024-02-29'), isTrue);
    });

    test('gives the same answer whatever zone the clock is in', () {
      final local = now.toLocal();
      expect(local.isUtc, isFalse);
      for (final value in [
        '2026-10-13 12:00:00',
        '2026-10-13 23:59:00',
        '2026-10-14 00:00:00',
        '2026-10-13 00:00:00',
        '2027-01-01',
      ]) {
        expect(
          DatabaseExpiry.hasExpired(value, now: local),
          DatabaseExpiry.hasExpired(value, now: now),
          reason: value,
        );
      }
    });

    test('uses the real clock when none is given', () {
      expect(DatabaseExpiry.hasExpired('2000-01-01'), isTrue);
      expect(DatabaseExpiry.hasExpired('2999-01-01'), isFalse);
    });
  });

  group('DatabaseExpiry.check', () {
    late List<String> reads;

    setUp(() => reads = []);

    Future<bool> check({
      required Future<dynamic> Function() sessionInfo,
      Future<dynamic> Function()? parameter,
    }) => DatabaseExpiry.check(
      readSessionInfo: () {
        reads.add('session');
        return sessionInfo();
      },
      readParameter: () {
        reads.add('parameter');
        return (parameter ?? () async => false)();
      },
      now: now,
    );

    test('an expired date in the session info is expired', () async {
      expect(
        await check(
          sessionInfo: () async => {'expiration_date': '2026-01-01 00:00:00'},
        ),
        isTrue,
      );
      expect(reads, ['session']);
    });

    test('a date still ahead is not expired', () async {
      expect(
        await check(
          sessionInfo: () async => {'expiration_date': '2027-01-01 00:00:00'},
        ),
        isFalse,
      );
    });

    test('Community sends no key: not expired, parameter not read', () async {
      expect(await check(sessionInfo: () async => {'uid': 2}), isFalse);
      expect(reads, ['session']);
    });

    test('a false value is not expired, parameter not read', () async {
      expect(
        await check(sessionInfo: () async => {'expiration_date': false}),
        isFalse,
      );
      expect(reads, ['session']);
    });

    test(
      'an answer that is not a map is not expired, parameter not read',
      () async {
        for (final answer in [
          null,
          'oops',
          42,
          [1, 2],
        ]) {
          reads.clear();
          expect(await check(sessionInfo: () async => answer), isFalse);
          expect(reads, ['session'], reason: '$answer');
        }
      },
    );

    test('a failing session-info call falls back to the parameter', () async {
      expect(
        await check(
          sessionInfo: () async => throw Exception('boom'),
          parameter: () async => '2026-01-01 00:00:00',
        ),
        isTrue,
      );
      expect(reads, ['session', 'parameter']);

      expect(
        await check(
          sessionInfo: () async => throw Exception('boom'),
          parameter: () async => '2027-01-01 00:00:00',
        ),
        isFalse,
      );
      expect(
        await check(
          sessionInfo: () async => throw Exception('boom'),
          parameter: () async => false,
        ),
        isFalse,
      );
    });

    test('everything failing is not expired', () async {
      expect(
        await check(
          sessionInfo: () async => throw Exception('boom'),
          parameter: () async => throw Exception('boom too'),
        ),
        isFalse,
      );
    });
  });

  group('DatabaseExpiry.isExpired', () {
    late List<http.Request> requests;

    /// Answers each request through [answer] with a JSON-RPC body.
    OdooClient clientAnswering(
      FutureOr<Map<String, dynamic>> Function(http.Request request) answer,
    ) {
      requests = [];
      return OdooClient(
        'http://odoo.test',
        httpClient: MockClient((request) async {
          requests.add(request);
          return http.Response(
            jsonEncode(await answer(request)),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
    }

    Map<String, dynamic> ok(Object? result) => {
      'jsonrpc': '2.0',
      'id': 1,
      'result': result,
    };

    Map<String, dynamic> failure() => {
      'jsonrpc': '2.0',
      'id': 1,
      'error': {'code': 200, 'message': 'Odoo Server Error', 'data': {}},
    };

    test('reads the date from /web/session/get_session_info', () async {
      final client = clientAnswering(
        (_) => ok({'uid': 2, 'expiration_date': '2020-01-01 00:00:00'}),
      );

      expect(await DatabaseExpiry.isExpired(client), isTrue);
      expect(requests, hasLength(1));
      expect(requests.single.url.path, '/web/session/get_session_info');
      expect(jsonDecode(requests.single.body)['method'], 'call');
    });

    test('a database with time left is not expired', () async {
      final client = clientAnswering(
        (_) => ok({'uid': 2, 'expiration_date': '2999-01-01 00:00:00'}),
      );

      expect(await DatabaseExpiry.isExpired(client), isFalse);
    });

    test(
      'Community answers without a date: not expired, one request',
      () async {
        final client = clientAnswering((_) => ok({'uid': 2}));

        expect(await DatabaseExpiry.isExpired(client), isFalse);
        expect(requests, hasLength(1));
      },
    );

    test('falls back to ir.config_parameter when session info fails', () async {
      final client = clientAnswering((request) {
        if (request.url.path == '/web/session/get_session_info') {
          return failure();
        }
        return ok('2020-01-01 00:00:00');
      });

      expect(await DatabaseExpiry.isExpired(client), isTrue);
      expect(requests.map((r) => r.url.path), [
        '/web/session/get_session_info',
        '/web/dataset/call_kw',
      ]);
      final params = jsonDecode(requests.last.body)['params'] as Map;
      expect(params['model'], 'ir.config_parameter');
      expect(params['method'], 'get_param');
      expect(params['args'], ['database.expiration_date']);
    });

    test('lets the user in when nothing can be read', () async {
      final client = clientAnswering((_) => failure());

      expect(await DatabaseExpiry.isExpired(client), isFalse);
      expect(requests, hasLength(2));
    });

    testWidgets('gives up after the timeout and lets the user in', (
      tester,
    ) async {
      final never = Completer<http.Response>();
      final client = OdooClient(
        'http://odoo.test',
        httpClient: MockClient((_) => never.future),
      );

      var done = false;
      bool? result;
      DatabaseExpiry.isExpired(client).then((value) {
        done = true;
        result = value;
      });

      await tester.pump(const Duration(seconds: 9));
      expect(done, isFalse);

      await tester.pump(const Duration(seconds: 2));
      expect(done, isTrue);
      expect(result, isFalse);
    });
  });
}
