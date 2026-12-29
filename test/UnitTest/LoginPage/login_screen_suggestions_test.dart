import 'dart:async';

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

  /// A widget test that, once done, lets the screen's own timers (the address
  /// pause and the 2s "Checking" hold) run out so none is left pending.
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

  /// The suggestion list itself.
  Finder suggestionList() => find.byType(ListView);

  Future<void> openList(WidgetTester tester) async {
    await tester.tap(urlField());
    await tester.pumpAndSettle();
    expect(suggestionList(), findsOneWidget);
  }

  Future<void> pick(WidgetTester tester, String address) async {
    await tester.tap(suggestion(address));
    await tester.pump();
  }

  group('after picking a saved server', () {
    testScreen('the list closes and the server fills the field', (
      tester,
    ) async {
      await pumpScreen(tester);
      await openList(tester);
      expect(suggestion('http://10.0.20.110:8020'), findsOneWidget);

      await pick(tester, 'http://10.0.20.187:8020');
      await tester.pumpAndSettle();

      expect(suggestionList(), findsNothing);
      expect(fieldText(tester), '10.0.20.187:8020');
      expect(
        tester
            .widget<DropdownButton2<String>>(
              find.byType(DropdownButton2<String>).first,
            )
            .value,
        'http://',
      );
    });

    testScreen('the list stays closed while the databases are loading', (
      tester,
    ) async {
      final answer = Completer<List<String>>();
      network.handler = (_) => answer.future;
      await pumpScreen(tester);
      await openList(tester);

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
      network.handler = (_) async => throw Exception('unreachable');
      await pumpScreen(tester);
      await openList(tester);

      await pick(tester, 'http://10.0.20.187:8020');
      await tester.pump(const Duration(seconds: 4));

      expect(suggestionList(), findsNothing);
      expect(network.calls, ['http://10.0.20.187:8020']);
    });

    testScreen('tapping the field again does not offer it back', (
      tester,
    ) async {
      await pumpScreen(tester);
      await openList(tester);
      await pick(tester, 'http://10.0.20.187:8020');
      await tester.pump(const Duration(seconds: 4));

      await tester.tap(urlField());
      await tester.pumpAndSettle();

      expect(suggestionList(), findsNothing);
    });

    testScreen('clearing the field brings the whole list back', (tester) async {
      await pumpScreen(tester);
      await openList(tester);
      await pick(tester, 'http://10.0.20.187:8020');
      await tester.pump(const Duration(seconds: 4));

      await tester.enterText(urlField(), '');
      await tester.pumpAndSettle();

      expect(suggestionList(), findsOneWidget);
      expect(suggestion('http://10.0.20.187:8020'), findsOneWidget);
      expect(suggestion('https://mobo.easyinstance.com'), findsOneWidget);
    });

    testScreen('the same server can be picked again later', (tester) async {
      await pumpScreen(tester);
      await openList(tester);
      await pick(tester, 'http://10.0.20.187:8020');
      await tester.pump(const Duration(seconds: 4));

      await tester.enterText(urlField(), '');
      await tester.pumpAndSettle();
      await pick(tester, 'http://10.0.20.187:8020');
      await tester.pump(const Duration(seconds: 4));

      expect(suggestionList(), findsNothing);
      expect(fieldText(tester), '10.0.20.187:8020');
    });

    testScreen('a server on another scheme is picked and closes too', (
      tester,
    ) async {
      await pumpScreen(tester);
      await openList(tester);

      await pick(tester, 'https://mobo.easyinstance.com');
      await tester.pump(const Duration(seconds: 4));

      expect(suggestionList(), findsNothing);
      expect(fieldText(tester), 'mobo.easyinstance.com');
      expect(network.calls, ['https://mobo.easyinstance.com']);
    });
  });

  group('suggestions while typing still work', () {
    testScreen('a prefix offers the matching servers', (tester) async {
      await pumpScreen(tester);

      await tester.enterText(urlField(), '10.0.20.1');
      await tester.pumpAndSettle();

      expect(suggestion('http://10.0.20.187:8020'), findsOneWidget);
      expect(suggestion('http://10.0.20.187:8019'), findsOneWidget);
      expect(suggestion('http://10.0.20.110:8020'), findsOneWidget);
      expect(suggestion('https://mobo.easyinstance.com'), findsNothing);
    });

    testScreen('a server that is only part of another is still offered', (
      tester,
    ) async {
      await pumpScreen(tester);

      // "10.0.20.187:80" is not a saved server, only the start of two.
      await tester.enterText(urlField(), '10.0.20.187:80');
      await tester.pumpAndSettle();

      expect(suggestion('http://10.0.20.187:8020'), findsOneWidget);
      expect(suggestion('http://10.0.20.187:8019'), findsOneWidget);
    });
  });
}
