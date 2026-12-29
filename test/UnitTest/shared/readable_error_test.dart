import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' show ClientException;
import 'package:mobo_manufacturing_app/core/navigation/global_keys.dart';
import 'package:mobo_manufacturing_app/shared/utils/database_expiry.dart';
import 'package:mobo_manufacturing_app/shared/utils/odoo_error.dart';
import 'package:mobo_manufacturing_app/shared/widgets/snackbar.dart';
import 'package:odoo_rpc/odoo_rpc.dart';

/// Whatever goes wrong, a person is shown the message and nothing around it —
/// no payload, no traceback, no stray `}]`.
void main() {
  const fallback = 'Something went wrong. Please try again.';

  OdooException userError(String message, {String? debug}) => OdooException({
    'code': 200,
    'message': 'Odoo Server Error',
    'data': {
      'name': 'odoo.exceptions.UserError',
      if (debug != null) 'debug': debug,
      'message': message,
      'arguments': [message],
      'context': {},
    },
  });

  group('odooErrorMessage', () {
    test(
      'gives the message of a UserError, even with a traceback in the way',
      () {
        final error = userError(
          'You cannot start a work order that is already running.',
          debug:
              'Traceback (most recent call last):\n'
              '  File "/odoo/http.py", line 1, in _call\n'
              '    result = self.endpoint(**params)\n'
              'odoo.exceptions.UserError: You cannot start a work order that is '
              'already running.\n',
        );

        expect(
          odooErrorMessage(error, fallback: fallback),
          'You cannot start a work order that is already running.',
        );
      },
    );

    test('never answers with a stray bracket', () {
      for (final error in [
        OdooException('}]'),
        OdooException('}'),
        OdooException(']'),
        OdooException('[{}]'),
        Exception('}]'),
        Exception(''),
        Exception('   '),
        Exception('...'),
      ]) {
        expect(
          odooErrorMessage(error, fallback: fallback),
          fallback,
          reason: '$error',
        );
      }
    });

    test('drops brackets left on lines around the sentence', () {
      expect(
        odooErrorMessage(
          OdooException('Cannot start this work order.\n}]'),
          fallback: fallback,
        ),
        'Cannot start this work order.',
      );
    });

    test('takes the final line of a Python traceback', () {
      final error = Exception(
        'Traceback (most recent call last):\n'
        '  File "/odoo/models.py", line 4, in write\n'
        '    raise UserError(msg)\n'
        'odoo.exceptions.UserError: Not enough stock for the lot.\n',
      );

      expect(
        odooErrorMessage(error, fallback: fallback),
        'Not enough stock for the lot.',
      );
    });

    test('does not show a traceback that ends in nothing readable', () {
      final error = Exception(
        'Traceback (most recent call last):\n'
        '  File "/odoo/models.py", line 4, in write\n'
        '    x = 1\n',
      );

      expect(odooErrorMessage(error, fallback: fallback), fallback);
    });

    test('drops the class name from a plain exception', () {
      expect(
        odooErrorMessage(
          Exception('Quantity must be positive'),
          fallback: fallback,
        ),
        'Quantity must be positive',
      );
    });

    test('says what a network failure is', () {
      expect(
        odooErrorMessage(
          const SocketException('Connection refused'),
          fallback: fallback,
        ),
        'Could not reach the server. Please check your connection and try again.',
      );
      expect(
        odooErrorMessage(TimeoutException('slow'), fallback: fallback),
        'The server took too long to answer. Please try again.',
      );
      expect(
        odooErrorMessage(const FormatException('<html>'), fallback: fallback),
        'The server sent a response the app could not read. Please try again.',
      );
    });

    test('never shows the address of a dropped connection', () {
      expect(
        odooErrorMessage(
          ClientException(
            'Connection closed before full header was received',
            Uri.parse('https://erp.example.com/web/dataset/call_kw'),
          ),
          fallback: fallback,
        ),
        'Could not reach the server. Please check your connection and try again.',
      );
    });

    test('never shows what Dart says about an unexpected answer', () {
      Object? caught;
      try {
        final dynamic answer = 'text';
        answer as int;
      } catch (e) {
        caught = e;
      }
      expect(odooErrorMessage(caught, fallback: fallback), fallback);
    });

    test('keeps the expired-database message intact', () {
      expect(
        odooErrorMessage(const DatabaseExpiredException(), fallback: fallback),
        DatabaseExpiredException.message,
      );
    });
  });

  group('readableErrorText', () {
    test('leaves plain text alone', () {
      for (final text in [
        'Something went wrong. Please try again.',
        'Failed to generate PDF',
        'A lot/serial number is required for this product.',
        'Product is required',
      ]) {
        expect(readableErrorText(text), text);
      }
    });

    test('replaces a stray bracket, or nothing, with the fallback', () {
      for (final text in ['}]', '}', '[', '{}', '...', '', '   ', null]) {
        expect(readableErrorText(text), fallback, reason: '"$text"');
      }
      expect(readableErrorText('}]', fallback: 'Try again.'), 'Try again.');
    });

    test('unpacks a raw Odoo payload, keeping the caller\'s words', () {
      expect(
        readableErrorText(
          'Failed to load data: OdooException: {code: 200, message: Odoo '
          'Server Error, data: {name: odoo.exceptions.UserError, message: '
          'Not enough stock., arguments: [Not enough stock.], context: {}}}',
        ),
        'Failed to load data: Not enough stock.',
      );
    });

    test('unpacks a payload that is the whole message', () {
      expect(
        readableErrorText(
          'OdooException: {code: 200, message: Odoo Server Error, data: '
          '{name: odoo.exceptions.AccessError, message: You are not allowed '
          'to modify this record., arguments: [x]}}',
        ),
        'You are not allowed to modify this record.',
      );
    });

    test('keeps the caller\'s words when the dump has nothing readable', () {
      expect(
        readableErrorText('Failed to load data: OdooException: {code: 200}'),
        'Failed to load data. Please try again.',
      );
      expect(readableErrorText('OdooException: {code: 200}'), fallback);
    });

    test('shows the last line of a traceback', () {
      expect(
        readableErrorText(
          'Error creating order: Traceback (most recent call last):\n'
          '  File "a.py", line 1\n'
          'odoo.exceptions.ValidationError: The quantity must be positive.',
        ),
        'Error creating order: The quantity must be positive.',
      );
    });

    test('drops a leading exception class', () {
      expect(
        readableErrorText('Exception: Product is required'),
        'Product is required',
      );
      expect(readableErrorText('Bad state: No session'), 'No session');
    });
  });

  group('the exact message', () {
    String shown(String message) => odooErrorMessage(
      OdooException({
        'code': 200,
        'message': 'Odoo Server Error',
        'data': {
          'name': 'odoo.exceptions.UserError',
          'message': message,
          'arguments': [message],
        },
      }),
      fallback: fallback,
    );

    test('is what Odoo wrote, word for word', () {
      for (final text in [
        'You cannot produce more than the quantity to produce.',
        'Please enter a lot number first.',
        'You need to supply a Lot/Serial Number for product Wooden Leg.',
        'The quantity done is higher than the demand. Do you want to continue?',
        'Not enough stock for the component Screw.',
        'Components are missing: Wooden Leg x 4.',
        'Please set the first Serial Number or a default sequence',
      ]) {
        expect(shown(text), text);
      }
    });

    test('is not reworded, capitalised or given a full stop', () {
      expect(shown('not enough stock'), 'not enough stock');
      expect(shown('Quantity must be positive'), 'Quantity must be positive');
    });

    // A blank line between paragraphs is closed up (the toast is compact); the
    // words, and the order of the lines, are Odoo's.
    test('keeps Odoo\'s access-error text whole, details and all', () {
      const text =
          'Sorry, you are not allowed to modify this document. Only users '
          'with the following access level are currently allowed to do '
          'that:\n- Manufacturing/Administrator\n'
          '(Document model: mrp.production)\n'
          '(Operation: write, Records: [5], User: 2)';

      expect(shown(text), text);
    });

    test('keeps the database constraint text, model and field included', () {
      const text =
          'The operation cannot be completed:\n'
          '- Create/update: a mandatory field is not set.\n'
          '- Delete: another model requires the record being deleted. If '
          'possible, archive it instead.\n'
          'Model: Manufacturing Order (mrp.production), Field: product_id '
          '(Product)';

      expect(shown(text), text);
    });

    test('keeps model names, field names and brackets in the message', () {
      const text =
          'You cannot confirm a mrp.production (id 5) without components '
          '[Wooden Leg].';

      expect(shown(text), text);
    });

    test('keeps a long message in full', () {
      final text = '${'The component stock is too low to start. ' * 20}End.';

      expect(shown(text), text.trim());
    });

    test('shows each line of a multi-line message on its own line', () {
      const text =
          'Cannot start the work order:\n- Wooden Leg: 2 short\n- Screw: 10 short';

      expect(shown(text), text);
    });

    test('drops only the markup around the words', () {
      expect(
        shown('<p>Not enough stock.<br/>Check the <b>lot</b>.</p>'),
        'Not enough stock.\nCheck the lot.',
      );
    });

    test('still never shows the envelope or a stray bracket', () {
      expect(
        odooErrorMessage(
          OdooException('Cannot create the order.\n}]'),
          fallback: fallback,
        ),
        'Cannot create the order.',
      );
      expect(
        odooErrorMessage(OdooException('}]'), fallback: fallback),
        fallback,
      );
    });

    test('asking twice gives the same answer', () {
      const text =
          'Sorry, you are not allowed to modify this document.\n'
          '(Operation: write, Records: [5], User: 2)';

      expect(readableErrorText(shown(text)), text);
    });
  });

  group('webPageErrorMessage', () {
    test('turns web view codes into sentences', () {
      expect(
        webPageErrorMessage('net::ERR_INTERNET_DISCONNECTED'),
        'No internet connection. Please check your network and try again.',
      );
      expect(
        webPageErrorMessage('The Internet connection appears to be offline.'),
        'No internet connection. Please check your network and try again.',
      );
      expect(
        webPageErrorMessage('net::ERR_NAME_NOT_RESOLVED'),
        'Could not reach the page. Please check your connection and try again.',
      );
      expect(
        webPageErrorMessage('net::ERR_CONNECTION_TIMED_OUT'),
        'The page took too long to load. Please try again.',
      );
      expect(
        webPageErrorMessage('net::ERR_CERT_AUTHORITY_INVALID'),
        'The secure connection to the page could not be verified.',
      );
    });

    test('has a sentence for anything else, and for nothing', () {
      const generic = 'The page could not be loaded. Please try again.';
      expect(webPageErrorMessage('net::ERR_FAILED'), generic);
      expect(webPageErrorMessage(null), generic);
      expect(webPageErrorMessage(''), generic);
    });
  });

  group('error toast', () {
    Future<void> showToast(WidgetTester tester, String message) async {
      await tester.pumpWidget(
        MaterialApp(
          scaffoldMessengerKey: scaffoldMessengerKey,
          navigatorKey: navigatorKey,
          theme: ThemeData(splashFactory: NoSplash.splashFactory),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => CustomSnackbar.showError(context, message),
                  child: const Text('go'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('go'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets('shows a plain message as it is', (tester) async {
      await showToast(tester, 'Failed to generate PDF');

      expect(find.text('Error'), findsOneWidget);
      expect(find.text('Failed to generate PDF'), findsOneWidget);
    });

    testWidgets('shows a readable message, not a stray bracket', (
      tester,
    ) async {
      await showToast(tester, '}]');

      expect(find.text('}]'), findsNothing);
      expect(find.text(fallback), findsOneWidget);
    });

    testWidgets('shows the message of a raw payload and nothing around it', (
      tester,
    ) async {
      await showToast(
        tester,
        'Failed to load data: OdooException: {code: 200, message: Odoo Server '
        'Error, data: {name: odoo.exceptions.UserError, message: Not enough '
        'stock., arguments: [x]}}',
      );

      expect(
        find.text('Failed to load data: Not enough stock.'),
        findsOneWidget,
      );
      expect(find.textContaining('OdooException'), findsNothing);
      expect(find.textContaining('{'), findsNothing);
    });

    testWidgets('stays long enough to read a long message', (tester) async {
      await showToast(tester, 'x' * 5);
      final short = tester.widget<SnackBar>(find.byType(SnackBar)).duration;

      scaffoldMessengerKey.currentState!.clearSnackBars();
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      await showToast(
        tester,
        'You cannot produce more than the quantity to produce. Please lower '
        'the quantity and try again, or ask your manager.',
      );
      final long = tester.widget<SnackBar>(find.byType(SnackBar)).duration;

      expect(short, const Duration(seconds: 3));
      expect(long, greaterThan(short));
      expect(long, lessThanOrEqualTo(const Duration(seconds: 10)));
    });

    testWidgets('never stays up for more than ten seconds', (tester) async {
      await showToast(tester, 'word ' * 400);

      expect(
        tester.widget<SnackBar>(find.byType(SnackBar)).duration,
        const Duration(seconds: 10),
      );
    });

    testWidgets('does not alter a success message', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          scaffoldMessengerKey: scaffoldMessengerKey,
          navigatorKey: navigatorKey,
          theme: ThemeData(splashFactory: NoSplash.splashFactory),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () =>
                      CustomSnackbar.showSuccess(context, '}] saved'),
                  child: const Text('go'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('go'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('}] saved'), findsOneWidget);
    });
  });
}
