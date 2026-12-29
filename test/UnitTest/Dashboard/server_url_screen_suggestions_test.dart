import 'dart:async';
import 'dart:io';

import 'package:dropdown_button2/dropdown_button2.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mobo_manufacturing_app/Dashboard/pages/SwitchAccount/server_url_screen.dart';
import 'package:mobo_manufacturing_app/LoginPage/models/session_model.dart';
import 'package:mobo_manufacturing_app/LoginPage/services/network_service.dart';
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

/// Add Account's server screen, saved servers: picking one fills the field and
/// closes the list, and the list does not come back by itself afterwards — not
/// while the databases load, not once they have, not if the lookup fails.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  late _FakeNetwork network;

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'urlHistory': [
        '{"protocol":"http://","url":"10.0.20.187:8020","db":"prod","username":"a"}',
        '{"protocol":"http://","url":"10.0.20.187:8019","db":"prod","username":"a"}',
        '{"protocol":"http://","url":"10.0.20.110:8020","db":"prod","username":"a"}',
        '{"protocol":"https://","url":"mobo.easyinstance.com","db":"prod","username":"a"}',
      ],
    });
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
      MaterialApp(
        // The default InkSparkle splash needs a shader the test engine
        // cannot load.
        theme: ThemeData(splashFactory: NoSplash.splashFactory),
        home: ServerUrlScreen(
          serverUrl: '',
          database: '',
          session: SessionModel(sessionId: 'session'),
          networkService: network,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  Finder urlField() => find.byType(TextFormField).first;

  String fieldText(WidgetTester tester) => tester
      .widget<EditableText>(find.byType(EditableText).first)
      .controller
      .text;

  /// A saved server, as its suggestion reads — scheme included, which the field
  /// itself never shows (the scheme lives in the dropdown).
  Finder suggestion(String address) => find.text(address);

  Finder suggestionList() => find.byType(ListView);

  /// Types [text] and waits for the suggestions it brings up.
  Future<void> typeToList(WidgetTester tester, String text) async {
    await tester.enterText(urlField(), text);
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(suggestionList(), findsOneWidget);
  }

  Future<void> pick(WidgetTester tester, String address) async {
    await tester.tap(suggestion(address));
    await tester.pump();
  }

  String dropdownProtocol(WidgetTester tester) => tester
      .widget<DropdownButton2<String>>(
        find.byType(DropdownButton2<String>).first,
      )
      .value!;

  group('after picking a saved server', () {
    testScreen('the list closes and the server fills the field', (
      tester,
    ) async {
      await pumpScreen(tester);
      await typeToList(tester, '10.0.20.1');
      expect(suggestion('http://10.0.20.110:8020'), findsOneWidget);

      await pick(tester, 'http://10.0.20.187:8020');
      await tester.pump(const Duration(milliseconds: 50));

      expect(suggestionList(), findsNothing);
      expect(fieldText(tester), '10.0.20.187:8020');
      expect(dropdownProtocol(tester), 'http://');
    });

    testScreen('the list stays closed while the databases are loading', (
      tester,
    ) async {
      final answer = Completer<List<String>>();
      network.handler = (_) => answer.future;
      await pumpScreen(tester);
      await typeToList(tester, '10.0.20.1');

      await pick(tester, 'http://10.0.20.187:8020');
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 500));
        expect(suggestionList(), findsNothing, reason: 'after ${i + 1} x 0.5s');
      }

      answer.complete(['prod']);
      await tester.pump(const Duration(seconds: 3));
      expect(suggestionList(), findsNothing, reason: 'once they have loaded');
    });

    testScreen('the list stays closed when the lookup fails', (tester) async {
      network.handler = (_) async =>
          throw const SocketException('Connection refused');
      await pumpScreen(tester);
      await typeToList(tester, '10.0.20.1');

      await pick(tester, 'http://10.0.20.187:8020');
      await tester.pump(const Duration(seconds: 4));

      expect(suggestionList(), findsNothing);
      expect(network.calls, ['http://10.0.20.187:8020']);
    });

    testScreen('tapping the field again does not offer it back', (
      tester,
    ) async {
      await pumpScreen(tester);
      await typeToList(tester, '10.0.20.1');
      await pick(tester, 'http://10.0.20.187:8020');
      await tester.pump(const Duration(seconds: 4));

      await tester.tap(urlField());
      await tester.pumpAndSettle(const Duration(milliseconds: 50));

      expect(suggestionList(), findsNothing);
    });

    testScreen('the same server can be picked again later', (tester) async {
      await pumpScreen(tester);
      await typeToList(tester, '10.0.20.1');
      await pick(tester, 'http://10.0.20.187:8020');
      await tester.pump(const Duration(seconds: 4));

      await tester.enterText(urlField(), '');
      await tester.pump();
      await typeToList(tester, '10.0.20.1');
      await pick(tester, 'http://10.0.20.187:8020');
      await tester.pump(const Duration(seconds: 4));

      expect(suggestionList(), findsNothing);
      expect(fieldText(tester), '10.0.20.187:8020');
    });

    testScreen('a server on another scheme is picked and closes too', (
      tester,
    ) async {
      await pumpScreen(tester);
      await typeToList(tester, 'mobo');

      await pick(tester, 'https://mobo.easyinstance.com');
      await tester.pump(const Duration(seconds: 4));

      expect(suggestionList(), findsNothing);
      expect(fieldText(tester), 'mobo.easyinstance.com');
      expect(dropdownProtocol(tester), 'https://');
      expect(network.calls, ['https://mobo.easyinstance.com']);
    });

    testScreen('typing something else then offers matches again', (
      tester,
    ) async {
      await pumpScreen(tester);
      await typeToList(tester, '10.0.20.1');
      await pick(tester, 'http://10.0.20.187:8020');
      await tester.pump(const Duration(seconds: 4));

      await typeToList(tester, '10.0.20.11');

      expect(suggestion('http://10.0.20.110:8020'), findsOneWidget);
    });
  });

  group('suggestions while typing', () {
    testScreen('a prefix offers the matching servers', (tester) async {
      await pumpScreen(tester);

      await typeToList(tester, '10.0.20.1');

      expect(suggestion('http://10.0.20.187:8020'), findsOneWidget);
      expect(suggestion('http://10.0.20.187:8019'), findsOneWidget);
      expect(suggestion('http://10.0.20.110:8020'), findsOneWidget);
      expect(suggestion('https://mobo.easyinstance.com'), findsNothing);
    });

    testScreen('part of a saved server is still offered', (tester) async {
      await pumpScreen(tester);

      // "10.0.20.187:80" is not a saved server, only the start of two.
      await typeToList(tester, '10.0.20.187:80');

      expect(suggestion('http://10.0.20.187:8020'), findsOneWidget);
      expect(suggestion('http://10.0.20.187:8019'), findsOneWidget);
    });
  });
}
