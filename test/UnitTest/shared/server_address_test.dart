import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/shared/utils/server_address.dart';

void main() {
  group('ServerAddress.parse', () {
    test('a bare host takes the fallback protocol', () {
      final https = ServerAddress.parse('odoo.example.com');
      expect(https.protocol, 'https://');
      expect(https.host, 'odoo.example.com');
      expect(https.hasScheme, isFalse);
      expect(https.url, 'https://odoo.example.com');

      final http = ServerAddress.parse(
        '192.168.1.10:8069',
        fallbackProtocol: 'http://',
      );
      expect(http.url, 'http://192.168.1.10:8069');
      expect(http.hasScheme, isFalse);
    });

    test('a written-out scheme beats the fallback, in either direction', () {
      final toHttp = ServerAddress.parse(
        'http://odoo.example.com',
        fallbackProtocol: 'https://',
      );
      expect(toHttp.protocol, 'http://');
      expect(toHttp.host, 'odoo.example.com');
      expect(toHttp.hasScheme, isTrue);

      final toHttps = ServerAddress.parse(
        'https://odoo.example.com',
        fallbackProtocol: 'http://',
      );
      expect(toHttps.protocol, 'https://');
      expect(toHttps.url, 'https://odoo.example.com');
    });

    test('the scheme is recognised whatever its case', () {
      final a = ServerAddress.parse('HTTP://Odoo.Example.com');
      expect(a.protocol, 'http://');
      // The host itself is left as typed.
      expect(a.host, 'Odoo.Example.com');

      expect(ServerAddress.parse('HtTpS://x.com').protocol, 'https://');
    });

    test('whitespace and trailing slashes are dropped', () {
      expect(
        ServerAddress.parse('  https://odoo.example.com/  ').url,
        'https://odoo.example.com',
      );
      expect(
        ServerAddress.parse('odoo.example.com///').host,
        'odoo.example.com',
      );
      // A stored `https://host/` would otherwise give `https://host//web/...`.
      expect(
        ServerAddress.parse('http://10.0.0.5:8069/').url,
        'http://10.0.0.5:8069',
      );
    });

    test('port and path stay intact', () {
      final a = ServerAddress.parse('http://erp.local:8069/odoo-prefix');
      expect(a.host, 'erp.local:8069/odoo-prefix');
      expect(a.protocol, 'http://');
    });

    test('an empty address has no url', () {
      expect(ServerAddress.parse('').url, '');
      expect(ServerAddress.parse('   ').host, '');
      expect(ServerAddress.parse('https://').url, '');
      expect(ServerAddress.parse('https://').hasScheme, isTrue);
    });

    test('an unrecognised fallback becomes https', () {
      expect(
        ServerAddress.parse('x.com', fallbackProtocol: 'ftp://').url,
        'https://x.com',
      );
      expect(
        ServerAddress.parse('x.com', fallbackProtocol: '').protocol,
        'https://',
      );
    });
  });

  group('ServerAddress.normalizeProtocol', () {
    test('every spelling of http / https is reduced to the full form', () {
      expect(ServerAddress.normalizeProtocol('http://'), 'http://');
      expect(ServerAddress.normalizeProtocol('http'), 'http://');
      expect(ServerAddress.normalizeProtocol('HTTP://'), 'http://');
      expect(ServerAddress.normalizeProtocol('https://'), 'https://');
      // History written without the separator produced the host `httpshost`.
      expect(ServerAddress.normalizeProtocol('https'), 'https://');
      expect(ServerAddress.normalizeProtocol(null), 'https://');
      expect(ServerAddress.normalizeProtocol('garbage'), 'https://');
    });
  });

  group('ServerAddress.schemeOf', () {
    test('finds a leading scheme, or null', () {
      expect(ServerAddress.schemeOf('http://x'), 'http://');
      expect(ServerAddress.schemeOf('  HTTPS://x'), 'https://');
      expect(ServerAddress.schemeOf('x.com'), isNull);
      expect(ServerAddress.schemeOf('x.com/http://'), isNull);
      expect(ServerAddress.schemeOf(''), isNull);
    });
  });
}
