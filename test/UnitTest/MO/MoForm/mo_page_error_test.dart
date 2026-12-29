import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/MO/widgets/mo_page_error.dart';

/// When an MO sub-page cannot load, it shows the message — centred, with no
/// "Error:" label or anything technical around it.
void main() {
  Widget app(Widget body, {bool dark = false}) => MaterialApp(
    theme: ThemeData(brightness: dark ? Brightness.dark : Brightness.light),
    home: Scaffold(body: body),
  );

  testWidgets('shows only the message', (tester) async {
    await tester.pumpWidget(
      app(
        const MoPageError(
          'Could not load the inventory moves. Please try again.',
        ),
      ),
    );

    expect(
      find.text('Could not load the inventory moves. Please try again.'),
      findsOneWidget,
    );
    expect(find.textContaining('Error:'), findsNothing);
  });

  testWidgets('wraps a long message on a narrow screen without overflowing', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(280, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      app(
        MoPageError(
          'You are not allowed to see the inventory moves of this order. ' * 3,
        ),
      ),
    );

    expect(tester.takeException(), isNull);
  });

  testWidgets('reads in the dark theme too', (tester) async {
    await tester.pumpWidget(
      app(const MoPageError('No connection.'), dark: true),
    );

    expect(find.text('No connection.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
