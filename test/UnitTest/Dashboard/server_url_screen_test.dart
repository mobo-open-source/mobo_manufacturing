import 'dart:async';
import 'dart:io';

import 'package:dropdown_button2/dropdown_button2.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mobo_manufacturing_app/Dashboard/pages/SwitchAccount/server_url_screen.dart';
import 'package:mobo_manufacturing_app/Dashboard/pages/SwitchAccount/switch_credentials_screen.dart';
import 'package:mobo_manufacturing_app/LoginPage/models/session_model.dart';
import 'package:mobo_manufacturing_app/LoginPage/services/network_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// "Add Account" server screen: `http://` and `https://` must each work, and
/// the scheme the user sees (the dropdown) must be the one used.
///
/// Before, a failed probe silently retried the other scheme and a scheme typed
/// into the field overrode the dropdown, so the screen could show `https://`
/// while the account was probed — and saved — over `http://`, or the reverse.
class _FakeNetwork extends NetworkService {
  final List<String> calls = [];
  Future<List<String>> Function(String url) handler = (_) async => [];

  @override
  Future<List<String>> fetchDatabaseList(String url) {
    calls.add(url);
    return handler(url);
  }
}

class _Navigation extends NavigatorObserver {
  final List<Route<dynamic>> pushed = [];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    pushed.add(route);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  late _FakeNetwork network;
  late _Navigation navigation;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    network = _FakeNetwork();
    navigation = _Navigation();
  });

  Future<void> pumpScreen(
    WidgetTester tester, {
    String serverUrl = '',
    String database = '',
  }) async {
    tester.view.physicalSize = const Size(900, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [navigation],
        home: ServerUrlScreen(
          serverUrl: serverUrl,
          database: database,
          session: SessionModel(sessionId: 'session'),
          networkService: network,
        ),
      ),
    );
    await tester.pump();
  }

  Finder urlField() => find.byType(TextFormField).first;

  String fieldText(WidgetTester tester) => tester
      .widget<EditableText>(find.byType(EditableText).first)
      .controller
      .text;

  // The database picker is a dropdown too, and appears after the protocol one,
  // so the protocol dropdown is always the first match.
  Finder protocolDropdown() => find.byType(DropdownButton2<String>).first;

  String dropdownProtocol(WidgetTester tester) =>
      tester.widget<DropdownButton2<String>>(protocolDropdown()).value!;

  Future<void> chooseProtocol(WidgetTester tester, String protocol) async {
    tester.widget<DropdownButton2<String>>(protocolDropdown()).onChanged!(
      protocol,
    );
    await tester.pump();
    await tester.pump();
  }

  /// Types into the address field and lets the debounced lookup run.
  Future<void> typeAddress(WidgetTester tester, String text) async {
    await tester.enterText(urlField(), text);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
  }

  bool nextEnabled(WidgetTester tester) =>
      tester.widget<ElevatedButton>(find.byType(ElevatedButton)).onPressed !=
      null;

  /// The credentials screen the Next button navigates to, read without
  /// mounting it.
  SwitchCredentialsScreen pushedCredentials(WidgetTester tester) {
    final route = navigation.pushed.whereType<MaterialPageRoute>().last;
    final context = tester.element(find.byType(ServerUrlScreen));
    return route.builder(context) as SwitchCredentialsScreen;
  }

  /// Odoo's own message for a hidden list with no database it picks.
  const disabledMessage =
      'The database manager has been disabled by the administrator';

  group('the scheme on screen is the scheme used', () {
    testWidgets('a pasted https:// moves into the dropdown and is probed', (
      tester,
    ) async {
      network.handler = (_) async => ['prod'];
      await pumpScreen(tester);
      await chooseProtocol(tester, 'http://');

      await typeAddress(tester, 'https://odoo.example.com');

      expect(dropdownProtocol(tester), 'https://');
      expect(fieldText(tester), 'odoo.example.com');
      expect(network.calls, ['https://odoo.example.com']);
    });

    testWidgets('a pasted http:// moves into the dropdown and is probed', (
      tester,
    ) async {
      network.handler = (_) async => ['prod'];
      await pumpScreen(tester);
      expect(dropdownProtocol(tester), 'https://');

      await typeAddress(tester, 'http://192.168.1.10:8069');

      expect(dropdownProtocol(tester), 'http://');
      expect(fieldText(tester), '192.168.1.10:8069');
      expect(network.calls, ['http://192.168.1.10:8069']);
    });

    testWidgets('the scheme is recognised whatever its case', (tester) async {
      network.handler = (_) async => ['prod'];
      await pumpScreen(tester);

      await typeAddress(tester, 'HTTP://Odoo.Example.com');

      expect(dropdownProtocol(tester), 'http://');
      expect(network.calls, ['http://Odoo.Example.com']);
    });

    testWidgets('a bare host is probed with the dropdown scheme', (
      tester,
    ) async {
      network.handler = (_) async => ['prod'];
      await pumpScreen(tester);
      await chooseProtocol(tester, 'http://');

      await typeAddress(tester, 'erp.local:8069');

      expect(network.calls, ['http://erp.local:8069']);
      expect(dropdownProtocol(tester), 'http://');
    });

    testWidgets('a trailing slash does not end up in the address', (
      tester,
    ) async {
      network.handler = (_) async => ['prod'];
      await pumpScreen(tester);

      await typeAddress(tester, 'odoo.example.com/');

      expect(network.calls, ['https://odoo.example.com']);
    });
  });

  group('no silent switch between http:// and https://', () {
    testWidgets('a failing https:// is not retried over http://', (
      tester,
    ) async {
      network.handler = (url) async =>
          throw const HandshakeException('WRONG_VERSION_NUMBER');
      await pumpScreen(tester);

      await typeAddress(tester, 'lan-server:8069');

      // One attempt, with the scheme that was selected — and nothing else.
      expect(network.calls, ['https://lan-server:8069']);
      expect(dropdownProtocol(tester), 'https://');
      expect(find.textContaining('switch the protocol to http://'), findsOne);
      expect(nextEnabled(tester), isFalse);
    });

    testWidgets('a failing http:// is not retried over https://', (
      tester,
    ) async {
      network.handler = (url) async =>
          throw const SocketException('Connection refused');
      await pumpScreen(tester);
      await chooseProtocol(tester, 'http://');

      await typeAddress(tester, 'down.example.com');

      expect(network.calls, ['http://down.example.com']);
      expect(dropdownProtocol(tester), 'http://');
      expect(nextEnabled(tester), isFalse);
    });

    testWidgets('a server that redirects http:// to https:// says so', (
      tester,
    ) async {
      network.handler = (url) async => throw ServerRedirectException(
        301,
        'https://odoo.example.com/web/database/list',
        Uri.parse('$url/web/database/list'),
      );
      await pumpScreen(tester);
      await chooseProtocol(tester, 'http://');

      await typeAddress(tester, 'odoo.example.com');

      expect(network.calls, ['http://odoo.example.com']);
      expect(
        find.textContaining('redirects http:// requests to https://'),
        findsOne,
      );
      // The user switches; the app does not do it for them.
      expect(dropdownProtocol(tester), 'http://');
    });

    testWidgets('choosing the other protocol probes the same address', (
      tester,
    ) async {
      network.handler = (url) async => url.startsWith('http://')
          ? ['prod']
          : throw const HandshakeException('WRONG_VERSION_NUMBER');
      await pumpScreen(tester);
      await typeAddress(tester, 'lan-server:8069');
      expect(nextEnabled(tester), isFalse);

      await chooseProtocol(tester, 'http://');

      expect(network.calls, [
        'https://lan-server:8069',
        'http://lan-server:8069',
      ]);
      expect(dropdownProtocol(tester), 'http://');
      expect(nextEnabled(tester), isTrue);
    });

    testWidgets('the dropdown wins over nothing — it is not reset by a retry', (
      tester,
    ) async {
      network.handler = (_) async => ['prod'];
      await pumpScreen(tester);
      await chooseProtocol(tester, 'http://');
      await typeAddress(tester, 'erp.local');
      await chooseProtocol(tester, 'https://');
      await chooseProtocol(tester, 'http://');

      expect(dropdownProtocol(tester), 'http://');
      expect(network.calls.last, 'http://erp.local');
    });
  });

  group('Next', () {
    testWidgets('carries the dropdown scheme, the host and the database', (
      tester,
    ) async {
      network.handler = (_) async => ['prod'];
      await pumpScreen(tester);
      await chooseProtocol(tester, 'http://');
      await typeAddress(tester, '10.0.0.5:8069');
      expect(nextEnabled(tester), isTrue);

      await tester.tap(find.byType(ElevatedButton));

      final next = pushedCredentials(tester);
      expect(next.protocol, 'http://');
      expect(next.serverUrl, '10.0.0.5:8069');
      expect(next.database, 'prod');
    });

    testWidgets('over https:// it carries https://', (tester) async {
      network.handler = (_) async => ['prod'];
      await pumpScreen(tester);
      await typeAddress(tester, 'https://odoo.example.com');

      await tester.tap(find.byType(ElevatedButton));

      final next = pushedCredentials(tester);
      expect(next.protocol, 'https://');
      expect(next.serverUrl, 'odoo.example.com');
    });

    testWidgets('is not offered for an address edited after the last probe', (
      tester,
    ) async {
      network.handler = (_) async => ['prod'];
      await pumpScreen(tester);
      await typeAddress(tester, 'first.example.com');
      expect(nextEnabled(tester), isTrue);

      // Edited, but the debounce has not fired yet: the database list on screen
      // still belongs to the previous server.
      await tester.enterText(urlField(), 'second.example.com');
      await tester.pump();

      expect(nextEnabled(tester), isFalse);
    });

    testWidgets(
      'is not offered after the protocol changes until it is probed',
      (tester) async {
        final slow = Completer<List<String>>();
        network.handler = (url) =>
            url.startsWith('https://') ? Future.value(['prod']) : slow.future;
        await pumpScreen(tester);
        await typeAddress(tester, 'erp.local');
        expect(nextEnabled(tester), isTrue);

        await chooseProtocol(tester, 'http://');
        expect(nextEnabled(tester), isFalse);

        slow.complete(['prod']);
        await tester.pump();
        expect(nextEnabled(tester), isTrue);
      },
    );
  });

  group('database list', () {
    testWidgets('a server that hides its list is reported over http://', (
      tester,
    ) async {
      network.handler = (_) async => throw DatabaseListingDisabledException(
        'The listing database is currently disabled.',
      );
      await pumpScreen(tester);
      await chooseProtocol(tester, 'http://');

      await typeAddress(tester, 'erp.local:8069');

      // Reachable over the chosen scheme, but there is no database to go on
      // with: Odoo's own message, and no field to type one into.
      expect(network.calls, ['http://erp.local:8069']);
      expect(find.text(disabledMessage), findsOne);
      expect(find.byType(TextFormField), findsOne);
      expect(nextEnabled(tester), isFalse);
    });

    testWidgets('an empty list is reported the same way', (tester) async {
      network.handler = (_) async => [];
      await pumpScreen(tester);

      await typeAddress(tester, 'odoo.example.com');

      expect(find.text(disabledMessage), findsOne);
      expect(find.byType(TextFormField), findsOne);
      expect(nextEnabled(tester), isFalse);
    });

    testWidgets('a slower, older answer cannot overwrite a newer one', (
      tester,
    ) async {
      final slowHttps = Completer<List<String>>();
      network.handler = (url) => url.startsWith('https://')
          ? slowHttps.future
          : Future.value(['http_db']);
      await pumpScreen(tester);
      await typeAddress(tester, 'erp.local');
      // https:// is still waiting; the user now chooses http://.
      await chooseProtocol(tester, 'http://');
      expect(nextEnabled(tester), isTrue);

      slowHttps.complete(['https_db']);
      await tester.pump();
      await tester.pump();

      expect(nextEnabled(tester), isTrue);
      await tester.tap(find.byType(ElevatedButton));
      final next = pushedCredentials(tester);
      expect(next.protocol, 'http://');
      expect(next.database, 'http_db');
    });
  });

  group('saved account', () {
    testWidgets('an http:// account comes back as http://', (tester) async {
      network.handler = (_) async => ['prod'];

      await pumpScreen(
        tester,
        serverUrl: 'http://10.0.0.5:8069',
        database: 'prod',
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();

      expect(dropdownProtocol(tester), 'http://');
      expect(fieldText(tester), '10.0.0.5:8069');
      expect(network.calls, ['http://10.0.0.5:8069']);
    });

    testWidgets('an https:// account comes back as https://', (tester) async {
      network.handler = (_) async => ['prod'];

      await pumpScreen(
        tester,
        serverUrl: 'https://odoo.example.com/',
        database: 'prod',
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();

      expect(dropdownProtocol(tester), 'https://');
      expect(fieldText(tester), 'odoo.example.com');
      expect(network.calls, ['https://odoo.example.com']);
    });

    testWidgets('on a server that hides its list, goes on with its database', (
      tester,
    ) async {
      network.handler = (_) async => throw DatabaseListingDisabledException(
        'The listing database is currently disabled.',
      );

      await pumpScreen(
        tester,
        serverUrl: 'https://erp.example.com',
        database: 'prod',
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();

      // The account is signed into that database, so there is nothing to ask.
      expect(find.text(disabledMessage), findsNothing);
      expect(find.byType(TextFormField), findsOne);
      expect(nextEnabled(tester), isTrue);

      await tester.tap(find.byType(ElevatedButton));
      final next = pushedCredentials(tester);
      expect(next.database, 'prod');
      expect(next.serverPicksDatabase, isFalse);
    });

    testWidgets('an address edited away from it does not take its database', (
      tester,
    ) async {
      network.handler = (_) async => throw DatabaseListingDisabledException(
        'The listing database is currently disabled.',
      );

      await pumpScreen(
        tester,
        serverUrl: 'https://erp.example.com',
        database: 'prod',
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();

      await typeAddress(tester, 'other.example.com');

      expect(find.text(disabledMessage), findsOne);
      expect(nextEnabled(tester), isFalse);
    });
  });

  group('history', () {
    testWidgets('suggestions written with a bare "https" keep their host', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'urlHistory': [
          '{"protocol":"https","url":"odoo.example.com","db":"prod","username":"a"}',
          '{"protocol":"http://","url":"lan.local:8069","db":"dev","username":"b"}',
        ],
      });
      network.handler = (_) async => ['prod'];
      await pumpScreen(tester);
      await tester.pump();

      await tester.enterText(urlField(), 'odoo');
      await tester.pump();

      // `'$protocol$url'` used to give "httpsodoo.example.com" here.
      expect(find.text('https://odoo.example.com'), findsOneWidget);
      expect(find.textContaining('httpsodoo'), findsNothing);
    });

    testWidgets(
      'picking an http:// suggestion switches the dropdown to http://',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'urlHistory': [
            '{"protocol":"http://","url":"lan.local:8069","db":"dev","username":"b"}',
          ],
        });
        network.handler = (_) async => ['dev', 'prod'];
        await pumpScreen(tester);
        await tester.pump();
        await tester.enterText(urlField(), 'lan');
        await tester.pump();

        await tester.tap(find.text('http://lan.local:8069'));
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tester.pump();

        expect(dropdownProtocol(tester), 'http://');
        expect(fieldText(tester), 'lan.local:8069');
        expect(network.calls.last, 'http://lan.local:8069');
      },
    );
  });
}
