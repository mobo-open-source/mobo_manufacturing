import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/core/network/device_user_agent.dart';
import 'package:mobo_manufacturing_app/core/network/odoo_user_agent_client.dart';
import 'package:mobo_manufacturing_app/core/network/io_client.dart';
import 'package:odoo_rpc/odoo_rpc.dart';

void main() {
  group('DeviceUserAgent.build', () {
    test('the moto g45 5G reads as the app, then the phone', () {
      final ua = DeviceUserAgent.build(
        platform: DevicePlatform.android,
        osVersion: '15',
        model: 'Motorola moto g45 5G',
        appVersion: '1.0.0',
      );
      expect(
        ua,
        'MoboManufacturing/1.0.0 (Linux; Android 15; Motorola moto g45 5G) '
        'Mozilla/5.0',
      );
      expect(DeviceUserAgent.odooReads(ua), ('android', 'mozilla'));
    });

    test('Android: app name, then the device; Odoo reads "Android Mozilla"', () {
      final ua = DeviceUserAgent.build(
        platform: DevicePlatform.android,
        osVersion: '14',
        model: 'Google Pixel 7',
        appVersion: '2.0.1',
      );
      expect(
        ua,
        'MoboManufacturing/2.0.1 (Linux; Android 14; Google Pixel 7) Mozilla/5.0',
      );
      expect(DeviceUserAgent.odooReads(ua), ('android', 'mozilla'));
    });

    test('iPhone: Odoo reads "Iphone Mozilla"', () {
      final ua = DeviceUserAgent.build(
        platform: DevicePlatform.iphone,
        osVersion: '17.5',
        model: 'iPhone 15 Pro',
        appVersion: '2.0.1',
      );
      expect(ua, contains('iPhone 15 Pro'));
      expect(DeviceUserAgent.odooReads(ua), ('iphone', 'mozilla'));
    });

    test('iPad: Odoo reads "Ipad Mozilla"', () {
      final ua = DeviceUserAgent.build(
        platform: DevicePlatform.ipad,
        osVersion: '17.5',
        model: 'iPad Air',
      );
      expect(ua, contains('iPad Air'));
      expect(DeviceUserAgent.odooReads(ua), ('ipad', 'mozilla'));
    });

    test('a model Odoo would read as a browser is left out', () {
      final ua = DeviceUserAgent.build(
        platform: DevicePlatform.android,
        osVersion: '14',
        model: 'Motorola Edge 40',
        appVersion: '2.0.1',
      );
      expect(ua, isNot(contains('Edge')));
      expect(ua, contains('Android 14'));
      expect(DeviceUserAgent.odooReads(ua), ('android', 'mozilla'));
    });

    test('a model Odoo would read as another platform is left out', () {
      final ua = DeviceUserAgent.build(
        platform: DevicePlatform.android,
        model: 'Studios Phone',
      );
      expect(ua, isNot(contains('Studios')));
      expect(DeviceUserAgent.odooReads(ua), ('android', 'mozilla'));
    });

    test('characters that could break the header are removed', () {
      final ua = DeviceUserAgent.build(
        platform: DevicePlatform.android,
        model: 'Pixel (7);\r\nX-Evil: 1',
      );
      expect(ua, isNot(contains('\n')));
      expect(ua, isNot(contains(':')));
      expect('('.allMatches(ua).length, 1);
      expect(DeviceUserAgent.odooReads(ua), ('android', 'mozilla'));
    });
  });

  group('DeviceUserAgent.odooReads matches Odoo on real browsers', () {
    test('Chrome on Linux', () {
      expect(
        DeviceUserAgent.odooReads(
          'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 '
          '(KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36',
        ),
        ('linux', 'chrome'),
      );
    });

    test("Dart's default client is unknown to Odoo", () {
      expect(DeviceUserAgent.odooReads('Dart/3.11 (dart:io)'), (null, null));
    });
  });

  group('every Odoo request carries the device user agent', () {
    late HttpServer server;
    late String base;
    String? seen;

    setUp(() async {
      // A widget-test binding would answer every dart:io request with 400.
      HttpOverrides.global = null;
      seen = null;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = 'http://127.0.0.1:${server.port}';
      server.listen((request) {
        seen = request.headers.value(HttpHeaders.userAgentHeader);
        request.response
          ..statusCode = 200
          ..headers.contentType = ContentType.json
          ..write('{"jsonrpc": "2.0", "id": 1, "result": {}}')
          ..close();
      });
    });

    tearDown(() => server.close(force: true));

    test('OdooClient built the way the session manager builds it', () async {
      final client = OdooClient(base, httpClient: OdooUserAgentClient());
      try {
        await client.callRPC('/web/session/get_session_info', 'call', {});
      } finally {
        client.close();
      }
      expect(seen, DeviceUserAgent.value);
      expect(seen, startsWith('MoboManufacturing'));
    });

    test('the shared ioClient (session info, call_kw, BoM PDF)', () async {
      await ioClient.get(Uri.parse('$base/web/x'));
      expect(seen, DeviceUserAgent.value);
    });

    test('an explicit User-Agent on a request is kept', () async {
      await withOdooUserAgentClient(
        (client) =>
            client.get(Uri.parse('$base/web/x'), headers: {'user-agent': 'X'}),
      );
      expect(seen, 'X');
    });
  });
}
