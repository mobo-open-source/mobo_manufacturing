import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/shared/utils/server_address.dart';

/// The server screens validate an address before looking it up, so text that
/// cannot be an address is answered with a message and not sent to the network.
void main() {
  group('ServerAddress.isWellFormedHost', () {
    test('accepts a bare single-label name, which intranets use', () {
      expect(ServerAddress.isWellFormedHost('odoo'), isTrue);
      expect(ServerAddress.isWellFormedHost('lan-server'), isTrue);
      expect(ServerAddress.isWellFormedHost('lan-server:8069'), isTrue);
    });

    test('accepts ordinary addresses', () {
      for (final host in [
        'odoo.example.com',
        'erp.local',
        'localhost',
        'odoo.example.com/web/login',
        'münchen.example.de',
        'odoo_web.internal',
        '192.168.1.10',
        '192.168.1.10:8069',
        '[::1]',
        '[fe80::1]:8069',
        'Odoo.Example.COM',
      ]) {
        expect(ServerAddress.isWellFormedHost(host), isTrue, reason: host);
      }
    });

    test('rejects text that cannot be an address', () {
      for (final host in [
        '',
        'odoo.',
        'odoo..com',
        '.com',
        'my server.com',
        'odoo:',
        'odoo:99999',
        'odoo example',
        'ex@mple.com',
        '[::1',
      ]) {
        expect(
          ServerAddress.isWellFormedHost(host),
          isFalse,
          reason: '"$host"',
        );
      }
    });
  });
}
