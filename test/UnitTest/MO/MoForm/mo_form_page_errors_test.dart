import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mobo_manufacturing_app/Dashboard/services/settings_storage_service.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/mo_work_order.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/product.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/stock_move.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/pages/mo_form_view_page.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/service/background_timer_service.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/service/mo_form_service.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/widgets/mo_form/dialogs/add_product_line_dialog.dart';
import 'package:mobo_manufacturing_app/core/navigation/global_keys.dart';
import 'package:mobo_manufacturing_app/shared/widgets/mobo/mobo_toggle.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockForms extends Mock implements MoFormService {}

/// The order's page when Odoo refuses a work order button or cannot be read:
/// the reason is on screen, and nothing on the page claims it went through.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  const reason = 'You need to provide a lot for the finished product.';
  const order = {
    'id': 1,
    'name': 'WH/MO/00008',
    'state': 'progress',
    'product_id': [9, 'Table'],
    'product_qty': 1.0,
    'workorder_ids': [7],
    'scrap_count': 1,
    'unbuild_count': 1,
  };
  final timers = BackgroundTimerService();

  late _MockForms forms;

  /// Whether Odoo counts the work order as running.
  var running = false;

  MoWorkOrder workOrder() => MoWorkOrder.fromJson({
    'id': 7,
    'name': 'Cutting',
    'state': running ? 'progress' : 'ready',
    'is_user_working': running,
    'workcenter_id': [3, 'Assembly'],
    'duration': 0.0,
    'duration_expected': 30.0,
  });

  setUpAll(() async {
    registerFallbackValue(<StockMove>[]);
    SharedPreferences.setMockInitialValues({});
    // Its one-second timer lives as long as the app; started here, it is not
    // left pending in a test.
    timers.initialize();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await timers.clearAllTimers();
    running = false;
    forms = _MockForms();
    when(() => forms.initializeClient()).thenAnswer((_) async {});
    when(() => forms.loadMo(any())).thenAnswer((_) async => [order]);
    when(() => forms.loadMoStamp(any())).thenAnswer((_) async => 'A');
    when(() => forms.loadProductMoves(any())).thenAnswer(
      (_) async => [
        StockMove(id: 5, productId: const [2, 'Bolt'], picked: false),
      ],
    );
    when(
      () => forms.loadWorkOrders(any()),
    ).thenAnswer((_) async => [workOrder()]);
    when(() => forms.loadStockScrap(any())).thenAnswer((_) async => []);
    when(() => forms.loadUnbuildOrders(any())).thenAnswer((_) async => []);
    when(
      () => forms.loadProductScrap(any(), any()),
    ).thenAnswer((_) async => []);
    when(
      () => forms.loadProducts(),
    ).thenAnswer((_) async => [Product(id: 2, name: 'Bolt')]);
    when(() => forms.loadLostReason()).thenAnswer((_) async => []);
  });

  tearDown(() => timers.clearAllTimers());

  /// Not `pumpAndSettle`: a loader on the page never settles.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> openPage(WidgetTester tester, {bool dark = false}) async {
    tester.view.physicalSize = const Size(1000, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiRepositoryProvider(
        providers: [
          RepositoryProvider<MoFormService>.value(value: forms),
          RepositoryProvider<SettingsStorageService>(
            create: (_) => SettingsStorageService(),
          ),
        ],
        child: MaterialApp(
          navigatorKey: navigatorKey,
          scaffoldMessengerKey: scaffoldMessengerKey,
          theme: ThemeData(
            brightness: dark ? Brightness.dark : Brightness.light,
            splashFactory: NoSplash.splashFactory,
          ),
          home: const MOFormViewPage(moItem: {'id': 1, 'name': 'WH/MO/00008'}),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> openWorkOrders(WidgetTester tester) async {
    await openPage(tester);
    await tester.tap(find.text('Work Orders'));
    await settle(tester);
  }

  /// From here on the work orders cannot be read again. A reload makes the
  /// timers agree with Odoo, which would hide a timer changed by mistake.
  void noMoreReloads() =>
      when(() => forms.loadWorkOrders(any())).thenThrow(TimeoutException('x'));

  Future<void> press(WidgetTester tester, String label) async {
    await tester.ensureVisible(find.text(label));
    await tester.tap(find.text(label));
    await settle(tester);
  }

  group('Start', () {
    testWidgets('refused: the reason is shown and no timer starts', (
      tester,
    ) async {
      when(
        () => forms.startWorkOrder(any(), any()),
      ).thenThrow(Exception(reason));
      await openWorkOrders(tester);
      noMoreReloads();
      await press(tester, 'Start');

      expect(find.textContaining(reason), findsOneWidget);
      expect(timers.isWorkOrderRunning(7), isFalse);
      expect(find.text('Start'), findsOneWidget);
      expect(find.text('Pause'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('accepted: the timer runs', (tester) async {
      when(() => forms.startWorkOrder(any(), any())).thenAnswer((_) async {
        running = true;
      });
      await openWorkOrders(tester);
      await press(tester, 'Start');

      expect(timers.isWorkOrderRunning(7), isTrue);
      expect(find.text('Start'), findsNothing);
      expect(find.text('Pause'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
    });
  });

  for (final (label, stub, fallback) in [
    (
      'Pause',
      () => forms.pauseWorkOrder(any(), any()),
      'Could not pause the work order. Please try again.',
    ),
    (
      'Done',
      () => forms.stopWorkOrder(any(), any()),
      'Could not finish the work order. Please try again.',
    ),
  ]) {
    group(label, () {
      setUp(() => running = true);

      testWidgets('refused: the reason is shown and the timer keeps running', (
        tester,
      ) async {
        when(stub).thenThrow(Exception(reason));
        await openWorkOrders(tester);
        expect(timers.isWorkOrderRunning(7), isTrue);
        noMoreReloads();
        await press(tester, label);

        expect(find.textContaining(reason), findsOneWidget);
        expect(timers.isWorkOrderRunning(7), isTrue);
        expect(find.text('Pause'), findsOneWidget);
        expect(find.text('Done'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('failing without a readable reason still says so', (
        tester,
      ) async {
        when(stub).thenThrow(TypeError());
        await openWorkOrders(tester);
        noMoreReloads();
        await press(tester, label);

        expect(find.textContaining(fallback), findsOneWidget);
        expect(timers.isWorkOrderRunning(7), isTrue);
      });

      testWidgets('waits for Odoo before the timer stops', (tester) async {
        final answer = Completer<void>();
        when(stub).thenAnswer((_) => answer.future);
        await openWorkOrders(tester);
        await press(tester, label);
        expect(timers.isWorkOrderRunning(7), isTrue);

        running = false;
        answer.complete();
        await settle(tester);
        expect(timers.isWorkOrderRunning(7), isFalse);
        expect(find.byType(SnackBar), findsNothing);
      });
    });
  }

  group('A component change Odoo refuses', () {
    testWidgets('consumed: the reason is shown, the switch stays off', (
      tester,
    ) async {
      when(
        () => forms.updateConsume(any(), any()),
      ).thenThrow(Exception(reason));
      await openPage(tester);
      await tester.tap(find.byType(MoboToggle));
      await settle(tester);

      verify(() => forms.updateConsume(5, true)).called(1);
      expect(find.textContaining(reason), findsOneWidget);
      expect(tester.widget<MoboToggle>(find.byType(MoboToggle)).value, isFalse);
    });

    testWidgets('delete: asks first, then says why it stayed', (tester) async {
      when(() => forms.deleteProductMove(any())).thenThrow(Exception(reason));
      await openPage(tester);
      await tester.tap(find.textContaining('Bolt').first);
      await settle(tester);
      await tester.tap(find.text('Delete'));
      await settle(tester);
      expect(find.text('Delete Component?'), findsOneWidget);
      verifyNever(() => forms.deleteProductMove(any()));

      await tester.tap(find.text('Delete').last);
      await settle(tester);
      verify(() => forms.deleteProductMove(5)).called(1);
      expect(find.text('Edit Product Line'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(reason),
        ),
        findsOneWidget,
      );
    });

    testWidgets('add: the dialog keeps what was entered and the reason', (
      tester,
    ) async {
      when(
        () => forms.addProductToLine(any(), any(), any(), any(), any(), any()),
      ).thenThrow(Exception(reason));
      await openPage(tester);
      await tester.tap(find.text('Add'));
      await settle(tester);
      final dialog = find.byType(AddProductLineDialog);
      await tester.tap(
        find.descendant(of: dialog, matching: find.byType(TextField)).first,
      );
      await settle(tester);
      await tester.tap(find.text('Bolt').last);
      await settle(tester);
      final toConsume = find
          .descendant(of: dialog, matching: find.byType(TextField))
          .at(1);
      await tester.enterText(toConsume, '4');
      await tester.pump();
      await tester.tap(find.descendant(of: dialog, matching: find.text('Add')));
      await settle(tester);

      verify(() => forms.addProductToLine(1, 2, 'Bolt', 4, 0, 9)).called(1);
      expect(dialog, findsOneWidget);
      expect(
        find.descendant(of: dialog, matching: find.text(reason)),
        findsOneWidget,
      );
      expect(tester.widget<TextField>(toConsume).controller!.text, '4');
      expect(tester.takeException(), isNull);
    });
  });

  group('The scrap and unbuild orders of the order', () {
    for (final (link, title, empty, stub) in [
      (
        'Scraps',
        'Could not load the scrap orders',
        'No scrap orders found',
        () => forms.loadStockScrap(any()),
      ),
      (
        'Unbuilds',
        'Could not load the unbuild orders',
        'Reference',
        () => forms.loadUnbuildOrders(any()),
      ),
    ]) {
      testWidgets('$link: an error with Retry, not an empty page', (
        tester,
      ) async {
        when(stub).thenThrow(TimeoutException('x'));
        await openPage(tester);
        await press(tester, link);
        expect(find.text(title), findsOneWidget);
        expect(find.text(empty), findsNothing);

        // Nothing there after all: the page's own empty state.
        when(stub).thenAnswer((_) async => []);
        await tester.tap(find.text('Retry'));
        await settle(tester);
        expect(find.text(title), findsNothing);
        expect(find.text(empty), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('What could not be loaded', () {
    for (final dark in [false, true]) {
      testWidgets(
        'says so with a Retry, in the ${dark ? 'dark' : 'light'} theme',
        (tester) async {
          when(
            () => forms.loadProductMoves(any()),
          ).thenThrow(TimeoutException('x'));
          await openPage(tester, dark: dark);

          expect(find.text('Could not load the components'), findsOneWidget);
          expect(find.text('No Products added yet'), findsNothing);
          expect(find.text('Retry'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('Retry loads it', (tester) async {
      when(
        () => forms.loadProductMoves(any()),
      ).thenThrow(TimeoutException('x'));
      await openPage(tester);
      when(() => forms.loadProductMoves(any())).thenAnswer(
        (_) async => [
          StockMove(id: 5, productId: const [2, 'Bolt'], picked: false),
        ],
      );
      await tester.tap(find.text('Retry'));
      await settle(tester);

      expect(find.text('Could not load the components'), findsNothing);
      expect(find.textContaining('Bolt'), findsWidgets);
    });

    testWidgets('work orders: the components are still shown', (tester) async {
      when(() => forms.loadWorkOrders(any())).thenThrow(TimeoutException('x'));
      await openPage(tester);
      expect(find.textContaining('Bolt'), findsWidgets);

      await tester.tap(find.text('Work Orders'));
      await settle(tester);
      expect(find.text('Could not load the work orders'), findsOneWidget);
      expect(find.text('No Work Orders added yet'), findsNothing);

      when(
        () => forms.loadWorkOrders(any()),
      ).thenAnswer((_) async => [workOrder()]);
      await tester.tap(find.text('Retry'));
      await settle(tester);
      expect(find.text('Could not load the work orders'), findsNothing);
      expect(find.textContaining('Cutting'), findsOneWidget);
    });

    testWidgets('the whole order: one error instead of an empty form', (
      tester,
    ) async {
      when(() => forms.loadMo(any())).thenThrow(TimeoutException('x'));
      await openPage(tester);

      expect(
        find.text('Could not load this manufacturing order'),
        findsOneWidget,
      );
      expect(find.text('Work Orders'), findsNothing);

      when(() => forms.loadMo(any())).thenAnswer((_) async => [order]);
      await tester.tap(find.text('Retry'));
      await settle(tester);
      expect(
        find.text('Could not load this manufacturing order'),
        findsNothing,
      );
      expect(find.text('Work Orders'), findsOneWidget);
    });

    testWidgets('an order that really has none shows the empty states', (
      tester,
    ) async {
      when(() => forms.loadProductMoves(any())).thenAnswer((_) async => []);
      when(() => forms.loadWorkOrders(any())).thenAnswer((_) async => []);
      await openPage(tester);
      expect(find.textContaining('Could not load'), findsNothing);
      expect(find.text('Retry'), findsNothing);

      await tester.tap(find.text('Work Orders'));
      await settle(tester);
      expect(find.text('No Work Orders added yet'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
    });

    testWidgets('a refresh: the rows stay, with a notice', (tester) async {
      running = true;
      when(() => forms.pauseWorkOrder(any(), any())).thenAnswer((_) async {});
      await openWorkOrders(tester);
      when(() => forms.loadWorkOrders(any())).thenThrow(TimeoutException('x'));
      await press(tester, 'Pause');

      expect(find.textContaining('Cutting'), findsOneWidget);
      expect(
        find.text(
          'Could not refresh this order. What is shown may be out of date.',
        ),
        findsOneWidget,
      );
      expect(find.text('No Work Orders added yet'), findsNothing);
    });
  });
}
