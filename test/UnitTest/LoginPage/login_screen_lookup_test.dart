import 'dart:async';
import 'dart:io';

import 'package:dropdown_button2/dropdown_button2.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mobo_manufacturing_app/LoginPage/pages/login_page.dart';
import 'package:mobo_manufacturing_app/LoginPage/services/network_service.dart';
import 'package:mobo_manufacturing_app/core/providers/motion_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeNetwork extends NetworkService {
  final List<String> calls = [];
  Future<List<String>> Function(String url) handler = (_) async => ['prod'];

  @override
  Future<List<String>> fetchDatabaseList(String url) {
    calls.add(url);
    return handler(url);
  }
}

/// The sign-in server screen: a second after the user stops typing the address
/// is validated and looked up; leaving the field does it at once; and clearing
/// the field resets everything.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  late _FakeNetwork network;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    network = _FakeNetwork();
  });

  /// A widget test that, once done, lets any timer the screen still holds run
  /// out so none is left pending.
  void testScreen(
    String description,
    Future<void> Function(WidgetTester tester) body,
  ) {
    testWidgets(description, (tester) async {
      await body(tester);
      await tester.pump(const Duration(seconds: 6));
    });
  }

  Future<void> pumpScreen(WidgetTester tester) async {
    tester.view.physicalSize = const Size(900, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => MotionProvider(),
        child: MaterialApp(
          // The test font is far wider than the app's, which overflows the
          // 72px protocol dropdown whatever this change does.
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: const TextScaler.linear(0.4)),
            child: child!,
          ),
          theme: ThemeData(splashFactory: NoSplash.splashFactory),
          home: LoginScreen(networkService: network),
        ),
      ),
    );
    await tester.pump();
  }

  Finder urlField() => find.byType(TextFormField).first;

  /// Types [text] and waits out the second the screen waits for.
  Future<void> typeAndPause(WidgetTester tester, String text) async {
    await tester.enterText(urlField(), text);
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
  }

  Future<void> leaveField(WidgetTester tester) async {
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.pump();
  }

  bool nextEnabled(WidgetTester tester) =>
      tester
          .widget<ElevatedButton>(find.widgetWithText(ElevatedButton, 'Next'))
          .onPressed !=
      null;

  /// The database picker (the protocol dropdown is the other one).
  bool databaseDropdownShown(WidgetTester tester) =>
      find.byType(DropdownButton2<String>).evaluate().length > 1;

  const invalidMessage =
      'Enter a valid server address, for example odoo.example.com.';

  group('after typing stops', () {
    testScreen('the address is looked up one second after the last key', (
      tester,
    ) async {
      await pumpScreen(tester);

      await tester.enterText(urlField(), 'odoo.example.com');
      await tester.pump(const Duration(milliseconds: 900));
      expect(network.calls, isEmpty, reason: 'not before the second is up');

      await tester.pump(const Duration(milliseconds: 200));
      expect(network.calls, ['https://odoo.example.com']);
      expect(nextEnabled(tester), isTrue);
    });

    testScreen('typing key by key restarts the second: one lookup, the whole', (
      tester,
    ) async {
      await pumpScreen(tester);
      const address = 'odoo.example.com';

      for (var i = 1; i <= address.length; i++) {
        await tester.enterText(urlField(), address.substring(0, i));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pump(const Duration(seconds: 2));

      expect(network.calls, ['https://odoo.example.com']);
    });

    testScreen('a bare host name is looked up too', (tester) async {
      await pumpScreen(tester);

      await typeAndPause(tester, 'odoo');

      expect(network.calls, ['https://odoo']);
    });

    testScreen('text that cannot be an address is reported, not sent', (
      tester,
    ) async {
      await pumpScreen(tester);

      for (final text in ['odoo.', 'odoo..com', 'odoo:', '192.168.1.', 'a b']) {
        await tester.enterText(urlField(), text);
        // The previous message fades out over 320ms.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        expect(
          find.text(invalidMessage),
          findsNothing,
          reason: '"$text" early',
        );

        await tester.pump(const Duration(milliseconds: 700));
        expect(find.text(invalidMessage), findsOneWidget, reason: '"$text"');
        expect(nextEnabled(tester), isFalse);
      }
      expect(network.calls, isEmpty);
    });

    testScreen('the message goes as soon as typing continues', (tester) async {
      await pumpScreen(tester);
      await typeAndPause(tester, 'odoo.');
      expect(find.text(invalidMessage), findsOneWidget);

      await tester.enterText(urlField(), 'odoo.example.com');
      await tester.pump();

      expect(find.text(invalidMessage), findsNothing);
      await tester.pump(const Duration(seconds: 2));
      expect(network.calls, ['https://odoo.example.com']);
    });

    testScreen('editing drops the previous databases at once', (tester) async {
      await pumpScreen(tester);
      await typeAndPause(tester, 'odoo.example.com');
      expect(nextEnabled(tester), isTrue);

      await tester.enterText(urlField(), 'odoo.example.co');
      await tester.pump();
      expect(nextEnabled(tester), isFalse, reason: 'before the new lookup');

      await tester.pump(const Duration(seconds: 2));
      expect(network.calls, [
        'https://odoo.example.com',
        'https://odoo.example.co',
      ]);
    });
  });

  group('clearing the field', () {
    testScreen('resets everything and checks nothing', (tester) async {
      await pumpScreen(tester);
      await typeAndPause(tester, 'odoo.example.com');
      expect(nextEnabled(tester), isTrue);

      await tester.enterText(urlField(), '');
      await tester.pump();

      expect(nextEnabled(tester), isFalse);
      await tester.pump(const Duration(seconds: 3));
      expect(network.calls, ['https://odoo.example.com'], reason: 'no new one');
    });

    testScreen('removes an error that was showing', (tester) async {
      network.handler = (_) async =>
          throw const SocketException('Connection refused');
      await pumpScreen(tester);
      await typeAndPause(tester, 'odoo.example.com');
      expect(find.textContaining('Connection refused'), findsOneWidget);

      await tester.enterText(urlField(), '');
      await tester.pump();

      expect(find.textContaining('Connection refused'), findsNothing);
    });

    testScreen('removes the invalid-address message', (tester) async {
      await pumpScreen(tester);
      await typeAndPause(tester, 'odoo.');
      expect(find.text(invalidMessage), findsOneWidget);

      await tester.enterText(urlField(), '');
      await tester.pump();

      expect(find.text(invalidMessage), findsNothing);
    });

    testScreen('cancels a check that is waiting for its second', (
      tester,
    ) async {
      await pumpScreen(tester);
      await tester.enterText(urlField(), 'odoo.example.com');
      await tester.pump(const Duration(milliseconds: 500));

      await tester.enterText(urlField(), '');
      await tester.pump(const Duration(seconds: 3));

      expect(network.calls, isEmpty);
    });

    testScreen('ignores an answer that arrives after the field was cleared', (
      tester,
    ) async {
      final answer = Completer<List<String>>();
      network.handler = (_) => answer.future;
      await pumpScreen(tester);
      await tester.enterText(urlField(), 'odoo.example.com');
      await tester.pump(const Duration(milliseconds: 1100));
      expect(network.calls, ['https://odoo.example.com'], reason: 'in flight');

      await tester.enterText(urlField(), '');
      await tester.pump();
      answer.complete(['prod']);
      await tester.pump(const Duration(seconds: 1));

      expect(nextEnabled(tester), isFalse);
      expect(databaseDropdownShown(tester), isFalse);
    });
  });

  group('on leaving the field', () {
    testScreen('the check does not wait for the second', (tester) async {
      await pumpScreen(tester);
      await tester.enterText(urlField(), 'odoo.example.com');
      await tester.pump();

      await leaveField(tester);
      expect(network.calls, ['https://odoo.example.com']);

      await tester.pump(const Duration(seconds: 3));
      expect(network.calls, ['https://odoo.example.com'], reason: 'only once');
    });

    testScreen('an address already looked up is not looked up again', (
      tester,
    ) async {
      await pumpScreen(tester);
      await typeAndPause(tester, 'odoo.example.com');

      await leaveField(tester);
      await tester.pump(const Duration(seconds: 3));

      expect(network.calls, ['https://odoo.example.com']);
    });

    testScreen('text that cannot be an address is reported at once', (
      tester,
    ) async {
      await pumpScreen(tester);
      await tester.enterText(urlField(), 'odoo..com');
      await tester.pump();

      await leaveField(tester);

      expect(find.text(invalidMessage), findsOneWidget);
      expect(network.calls, isEmpty);
    });

    testScreen('an empty field is left alone', (tester) async {
      await pumpScreen(tester);
      await tester.tap(urlField());
      await tester.pump();

      await leaveField(tester);

      expect(network.calls, isEmpty);
      expect(find.text(invalidMessage), findsNothing);
    });
  });

  group('moving the caret is not typing', () {
    testScreen('placing the caret in the field does not start another check', (
      tester,
    ) async {
      await pumpScreen(tester);
      await typeAndPause(tester, 'odoo.example.com');
      expect(network.calls, ['https://odoo.example.com']);

      await tester.tap(urlField());
      await tester.pump(const Duration(seconds: 3));

      expect(network.calls, ['https://odoo.example.com']);
      expect(nextEnabled(tester), isTrue, reason: 'the databases stay');
    });
  });
}
