import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:mobo_manufacturing_app/Dashboard/providers/profile_provider.dart';
import 'package:mobo_manufacturing_app/Dashboard/widgets/edit_address_widget.dart';
import 'package:mobo_manufacturing_app/Dashboard/widgets/profile_field.dart';
import 'package:mobo_manufacturing_app/Dashboard/widgets/profile_shimmer.dart';
import 'package:provider/provider.dart';

Widget _host(Widget child) => MaterialApp(
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void main() {
  group('ProfileField', () {
    testWidgets('shows the value, or "Not set" when it is empty', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          const Column(
            children: [
              ProfileField(
                label: 'Email',
                value: 'a@b.com',
                icon: HugeIcons.strokeRoundedMail01,
                isEditing: false,
              ),
              ProfileField(
                label: 'Phone',
                value: 'false',
                icon: HugeIcons.strokeRoundedCall02,
                isEditing: false,
              ),
            ],
          ),
        ),
      );

      expect(find.text('a@b.com'), findsOneWidget);
      // Odoo sends an empty value as the string "false".
      expect(find.text('Not set'), findsOneWidget);
    });

    testWidgets('becomes an input while editing and shows its validator', (
      tester,
    ) async {
      final controller = TextEditingController(text: 'not-an-email');
      await tester.pumpWidget(
        _host(
          ProfileField(
            label: 'Email',
            value: 'x',
            icon: HugeIcons.strokeRoundedMail01,
            isEditing: true,
            controller: controller,
            validator: (v) => v.contains('@') ? null : 'Invalid email',
          ),
        ),
      );

      expect(find.byType(TextFormField), findsOneWidget);
      expect(find.text('Invalid email'), findsOneWidget);

      await tester.enterText(find.byType(TextFormField), 'a@b.com');
      await tester.pump();
      expect(find.text('Invalid email'), findsNothing);
    });

    testWidgets('a required row marks its label with a red asterisk', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(
          const Column(
            children: [
              ProfileField(
                label: 'Email',
                isRequired: true,
                value: 'a@b.com',
                icon: HugeIcons.strokeRoundedMail01,
                isEditing: false,
              ),
              ProfileField(
                label: 'Phone',
                value: '123',
                icon: HugeIcons.strokeRoundedCall02,
                isEditing: false,
              ),
            ],
          ),
        ),
      );

      expect(find.text('Email *', findRichText: true), findsOneWidget);
      expect(find.text('Phone *', findRichText: true), findsNothing);
      expect(find.text('Phone', findRichText: true), findsOneWidget);
    });

    testWidgets('a required row shows its message once emptied', (
      tester,
    ) async {
      final controller = TextEditingController(text: 'a@b.com');
      await tester.pumpWidget(
        _host(
          ProfileField(
            label: 'Email',
            isRequired: true,
            value: 'a@b.com',
            icon: HugeIcons.strokeRoundedMail01,
            isEditing: true,
            controller: controller,
            validator: (v) => v.trim().isEmpty ? 'Email is required' : null,
          ),
        ),
      );
      expect(find.text('Email is required'), findsNothing);

      await tester.enterText(find.byType(TextFormField), '');
      await tester.pump();
      expect(find.text('Email is required'), findsOneWidget);
    });

    testWidgets('a read-only row explains itself when tapped', (tester) async {
      var tapped = 0;
      await tester.pumpWidget(
        _host(
          ProfileField(
            label: 'Company',
            value: 'My Co',
            icon: HugeIcons.strokeRoundedBuilding05,
            isEditing: true,
            onNonEditableTap: () => tapped++,
          ),
        ),
      );

      // No controller, so it stays a display row even in edit mode.
      expect(find.byType(TextFormField), findsNothing);
      await tester.tap(find.text('My Co'));
      expect(tapped, 1);
    });
  });

  testWidgets('ProfileShimmer renders without overflowing', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: ProfileShimmer())),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
  });

  group('EditAddressWidget', () {
    late ProfileProvider provider;
    late TextEditingController street;
    late TextEditingController street2;
    late TextEditingController city;
    late TextEditingController zip;
    Map<String, dynamic>? result;
    var closed = false;

    setUp(() {
      provider = ProfileProvider();
      street = TextEditingController(text: '1 Main St');
      street2 = TextEditingController();
      city = TextEditingController(text: 'Springfield');
      zip = TextEditingController();
      result = null;
      closed = false;
    });

    tearDown(() {
      provider.dispose();
      for (final c in [street, street2, city, zip]) {
        c.dispose();
      }
    });

    Future<void> openDialog(WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          // The ink ripple loads a shader the test environment cannot decode.
          theme: ThemeData(splashFactory: NoSplash.splashFactory),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () async {
                    result = await showDialog<Map<String, dynamic>>(
                      context: context,
                      builder: (_) =>
                          ChangeNotifierProvider<ProfileProvider>.value(
                            value: provider,
                            child: EditAddressWidget(
                              street1Controller: street,
                              street2Controller: street2,
                              cityController: city,
                              zipController: zip,
                            ),
                          ),
                    );
                    closed = true;
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('Save does nothing until the address has changed', (
      tester,
    ) async {
      await openDialog(tester);
      expect(find.text('Edit Address'), findsOneWidget);

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(closed, isFalse, reason: 'unchanged address must not be saved');
      expect(find.text('Edit Address'), findsOneWidget);
    });

    testWidgets('Save returns the whole address, emptied fields as false', (
      tester,
    ) async {
      await openDialog(tester);

      await tester.enterText(
        find.widgetWithText(TextFormField, '1 Main St'),
        '2 New Rd',
      );
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(closed, isTrue);
      expect(result, {
        'street': '2 New Rd',
        'street2': false,
        'city': 'Springfield',
        'zip': false,
        'country_id': false,
        'state_id': false,
      });
    });

    testWidgets('Save stays disabled when the required street is emptied', (
      tester,
    ) async {
      await openDialog(tester);

      await tester.enterText(
        find.widgetWithText(TextFormField, '1 Main St'),
        '',
      );
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(closed, isFalse);
    });

    testWidgets('Cancel closes without a result', (tester) async {
      await openDialog(tester);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(closed, isTrue);
      expect(result, isNull);
    });
  });
}
