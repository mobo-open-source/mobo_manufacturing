import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:loading_animation_widget/loading_animation_widget.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/stock_move.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/pages/mo_overview_page.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/pages/product_move_page.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/pages/traceability_page.dart';
import 'package:mobo_manufacturing_app/MO/widgets/shimmer_table_loading.dart';
import 'package:mobo_manufacturing_app/core/company/providers/company_provider.dart';
import 'package:mobo_manufacturing_app/core/company/session/company_session_manager.dart';
import 'package:mobo_manufacturing_app/core/company/widgets/company_selector_widget.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shimmer/shimmer.dart';

/// Pages show a shimmer, not a spinner, while they load as they open.
///
/// The MO Overview, Inventory Moves and Traceability pages share one
/// table-shaped skeleton; the company chip on the dashboard has a pill-shaped
/// one. Spinners that mean "working on it" (buttons, saving, PDF) are not part
/// of this.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  final spinners = find.byWidgetPredicate(
    (w) => w is LoadingAnimationWidget || w is CircularProgressIndicator,
  );

  Widget app(Widget home, {bool dark = false}) => MaterialApp(
    theme: ThemeData(
      brightness: dark ? Brightness.dark : Brightness.light,
      splashFactory: NoSplash.splashFactory,
    ),
    home: home,
  );

  group('MoTablePageShimmer', () {
    for (final dark in [false, true]) {
      for (final withHeader in [false, true]) {
        testWidgets('shimmers in the ${dark ? 'dark' : 'light'} theme'
            '${withHeader ? ', with the header card' : ''}', (tester) async {
          await tester.pumpWidget(
            app(
              Scaffold(body: MoTablePageShimmer(withHeaderCard: withHeader)),
              dark: dark,
            ),
          );

          expect(find.byType(Shimmer), findsWidgets);
          expect(spinners, findsNothing);
          expect(tester.takeException(), isNull);
        });
      }
    }

    testWidgets('fits a narrow, short screen without overflowing', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(280, 400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        app(const Scaffold(body: MoTablePageShimmer(withHeaderCard: true))),
      );

      expect(tester.takeException(), isNull);
    });

    testWidgets('does not scroll: it is a stand-in', (tester) async {
      await tester.pumpWidget(
        app(const Scaffold(body: MoTablePageShimmer(withHeaderCard: true))),
      );

      final scroll = tester.widget<SingleChildScrollView>(
        find.byType(SingleChildScrollView),
      );
      expect(scroll.physics, isA<NeverScrollableScrollPhysics>());
    });

    testWidgets('draws as many rows as asked', (tester) async {
      await tester.pumpWidget(
        app(const Scaffold(body: MoTablePageShimmer(columns: 3, rows: 2))),
      );
      final few = find.byType(Expanded).evaluate().length;

      await tester.pumpWidget(
        app(const Scaffold(body: MoTablePageShimmer(columns: 3, rows: 5))),
      );
      final many = find.byType(Expanded).evaluate().length;

      // Header row + rows, 3 cells each.
      expect(few, 3 * (1 + 2));
      expect(many, 3 * (1 + 5));
    });
  });

  group('pages while they load', () {
    late HttpServer silent;
    final mo = [
      {
        'id': 1,
        'name': 'MO/001',
        'date_finished': '2026-01-01 10:00:00',
        'product_id': [1, 'Table'],
        'state': 'draft',
      },
    ];

    setUp(() async {
      // A server that never answers keeps each page's first request pending, so
      // the page stays in its loading state.
      HttpOverrides.global = null;
      silent = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      silent.listen((_) {});

      SharedPreferences.setMockInitialValues({});
      await CompanySessionManager.loginFromBrowserSession(
        sessionId: 'sid',
        url: 'http://127.0.0.1:${silent.port}',
        database: 'demo',
        sessionInfo: {
          'uid': 2,
          'name': 'Admin',
          'username': 'admin',
          'server_version': '18.0',
          'partner_id': 3,
          'is_system': false,
          'user_context': {'lang': 'en_US', 'tz': 'UTC'},
          'user_companies': {
            'current_company': 1,
            'allowed_companies': {
              '1': {'id': 1, 'name': 'Main'},
            },
          },
        },
      );
    });

    tearDown(() async {
      await CompanySessionManager.clearSessionCache();
      await silent.close(force: true);
    });

    Future<void> showsShimmer(
      WidgetTester tester,
      Widget page, {
      bool withHeaderCard = false,
    }) async {
      await tester.pumpWidget(app(page));
      await tester.pump();
      await tester.pump();

      final shimmer = find.byType(MoTablePageShimmer);
      expect(shimmer, findsOneWidget);
      expect(
        tester.widget<MoTablePageShimmer>(shimmer).withHeaderCard,
        withHeaderCard,
      );
      expect(spinners, findsNothing);

      await tester.pumpWidget(const SizedBox());
    }

    testWidgets('MO Overview shows the table skeleton, with its header card', (
      tester,
    ) async {
      await showsShimmer(
        tester,
        MOOverviewPage(
          moItem: mo,
          moveProducts: const [],
          workOrders: const [],
        ),
        withHeaderCard: true,
      );
    });

    testWidgets('Inventory Moves shows the table skeleton', (tester) async {
      // One component, so there is a request to wait for.
      final component = StockMove(
        id: 1,
        productId: [1, 'Bolt'],
        toConsume: 1,
        quantity: 0,
        picked: false,
      );
      await showsShimmer(
        tester,
        ProductMovePage(moItem: mo, moveProducts: [component]),
      );
    });

    testWidgets('Traceability shows the table skeleton', (tester) async {
      await showsShimmer(
        tester,
        TraceabilityPage(moItem: mo, moveProducts: const []),
      );
    });
  });

  group('company chip on the dashboard', () {
    Widget chip({bool dark = false}) => ChangeNotifierProvider<CompanyProvider>(
      create: (_) => _LoadingCompanies(),
      child: app(const Scaffold(body: CompanySelectorWidget()), dark: dark),
    );

    testWidgets('shimmers while the companies load, with no spinner or text', (
      tester,
    ) async {
      await tester.pumpWidget(chip());

      expect(find.byType(Shimmer), findsOneWidget);
      expect(spinners, findsNothing);
      expect(find.text('Loading...'), findsNothing);
    });

    testWidgets('is the same in the dark theme', (tester) async {
      await tester.pumpWidget(chip(dark: true));

      expect(find.byType(Shimmer), findsOneWidget);
      expect(spinners, findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}

/// A provider that is still loading its companies.
class _LoadingCompanies extends CompanyProvider {
  @override
  bool get isLoading => true;
}
