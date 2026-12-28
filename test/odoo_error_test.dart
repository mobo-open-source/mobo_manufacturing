import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/shared/models/scrap_result.dart';
import 'package:mobo_manufacturing_app/shared/utils/odoo_error.dart';
import 'package:odoo_rpc/odoo_rpc.dart';

void main() {
  group('odooErrorMessage', () {
    test('returns the UserError message from a JSON-RPC payload', () {
      final error = OdooException({
        'code': 200,
        'message': 'Odoo Server Error',
        'data': {
          'name': 'odoo.exceptions.UserError',
          'debug': 'Traceback (most recent call last): ...',
          'message': 'You can only enter positive quantities.',
          'arguments': ['You can only enter positive quantities.'],
        },
      });

      expect(
        odooErrorMessage(error, fallback: 'nope'),
        'You can only enter positive quantities.',
      );
    });

    test('falls back to arguments when data.message is empty', () {
      final error = OdooException({
        'code': 200,
        'message': 'Odoo Server Error',
        'data': {
          'name': 'odoo.exceptions.ValidationError',
          'message': '',
          'arguments': ['You need to supply a Lot/Serial Number for SN-1.'],
        },
      });

      expect(
        odooErrorMessage(error, fallback: 'nope'),
        'You need to supply a Lot/Serial Number for SN-1.',
      );
    });

    test('strips markup and collapses blank lines', () {
      final error = OdooException({
        'data': {
          'message': '<p>Not enough stock.<br/><br/>  Check the lot.</p>',
        },
      });

      expect(
        odooErrorMessage(error, fallback: 'nope'),
        'Not enough stock.\nCheck the lot.',
      );
    });

    test('never leaks a raw payload dump', () {
      final error = OdooException({
        'code': 200,
        'message': 'Odoo Server Error',
        'data': {'name': 'odoo.exceptions.UserError'},
      });

      expect(
        odooErrorMessage(error, fallback: 'fallback used'),
        'fallback used',
      );
    });

    test('maps a session expiry to a login hint', () {
      expect(
        odooErrorMessage(
          OdooSessionExpiredException({'code': 100}),
          fallback: 'nope',
        ),
        'Your session has expired. Please log in again.',
      );
    });

    test('uses the fallback for a null error', () {
      expect(
        odooErrorMessage(null, fallback: 'fallback used'),
        'fallback used',
      );
    });
  });

  group('InsufficientScrapWarning.fromAction', () {
    test('reads the wizard action returned by action_validate', () {
      final warning = InsufficientScrapWarning.fromAction({
        'name': 'Table: Insufficient Quantity To Scrap',
        'res_model': 'stock.warn.insufficient.qty.scrap',
        'context': {
          'default_product_id': 7,
          'default_location_id': 8,
          'default_scrap_id': 42,
          'default_quantity': 3.0,
          'default_product_uom_name': 'Units',
        },
      }, scrapId: 42);

      expect(warning, isNotNull);
      expect(warning!.scrapId, 42);
      expect(warning.productId, 7);
      expect(warning.locationId, 8);
      expect(warning.quantity, 3.0);
      expect(warning.uomName, 'Units');
      expect(warning.productName, 'Table');
      expect(warning.message, contains('scrap 3 Units'));
    });

    test('ignores anything that is not the scrap wizard', () {
      expect(InsufficientScrapWarning.fromAction(true, scrapId: 1), isNull);
      expect(
        InsufficientScrapWarning.fromAction({
          'res_model': 'stock.picking',
        }, scrapId: 1),
        isNull,
      );
    });
  });
}
