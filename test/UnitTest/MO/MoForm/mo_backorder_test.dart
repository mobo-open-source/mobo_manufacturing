import 'package:bloc_test/bloc_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/Dashboard/services/settings_storage_service.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/bloc/mo_form/mo_form_bloc.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/bloc/mo_form/mo_form_event.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/bloc/mo_form/mo_form_state.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/mo_work_order.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/produce_outcome.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/product.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/stock_move.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/service/mo_form_service.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/service/mo_production_service.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/widgets/mo_form/mo_produce_bar.dart';
import 'package:mobo_manufacturing_app/MO/services/mo_display.dart';
import 'package:mocktail/mocktail.dart';

class _MockMoFormService extends Mock implements MoFormService {}

class _MockProductionService extends Mock implements MoProductionService {}

class _MockSettings extends Mock implements SettingsStorageService {}

/// IN/MO/00002 of the screenshots: 10 Drawers to make, 4 being made now.
const _order = {
  'id': 29,
  'name': 'IN/MO/00002',
  'state': 'progress',
  'product_qty': 10.0,
  'qty_producing': 4.0,
  'product_uom_id': [1, 'Units'],
  'product_tracking': 'none',
};

void main() {
  group("What Odoo opens after 'Create backorder'", () {
    test('the backorder form', () {
      expect(
        ProduceDone.ordersToOpen({
          'type': 'ir.actions.act_window',
          'res_model': 'mrp.production',
          'views': [
            [false, 'form'],
          ],
          'res_id': 30,
        }),
        [30],
      );
    });

    test('the list of backorders', () {
      expect(
        ProduceDone.ordersToOpen({
          'type': 'ir.actions.act_window',
          'res_model': 'mrp.production',
          'domain': [
            [
              'id',
              'in',
              [30, 31],
            ],
          ],
        }),
        [30, 31],
      );
    });

    test('inside the print action Odoo wraps it in', () {
      expect(
        ProduceDone.ordersToOpen({
          'type': 'ir.actions.client',
          'tag': 'do_multi_print',
          'params': {
            'reports': [],
            'anotherAction': {
              'type': 'ir.actions.act_window',
              'res_model': 'mrp.production',
              'res_id': 30,
            },
          },
        }),
        [30],
      );
    });

    test('not a wizard, nor a plain finish', () {
      expect(ProduceDone.ordersToOpen(true), isEmpty);
      expect(
        ProduceDone.ordersToOpen({
          'type': 'ir.actions.act_window',
          'res_model': 'mrp.production',
          'res_id': 30,
          'target': 'new',
        }),
        isEmpty,
      );
    });

    test('the production service hands it over with the finish', () async {
      final service = MoProductionService(
        call: (_) async => {
          'type': 'ir.actions.act_window',
          'res_model': 'mrp.production',
          'res_id': 30,
        },
        serverMajor: () async => 18,
      );
      final outcome = await service.markDone(29);
      expect((outcome as ProduceDone).openOrderIds, [30]);
    });
  });

  group('The form', () {
    late _MockMoFormService forms;
    late _MockProductionService production;

    setUpAll(() => registerFallbackValue(<StockMove>[]));

    setUp(() {
      forms = _MockMoFormService();
      production = _MockProductionService();
      when(() => forms.initializeClient()).thenAnswer((_) async {});
      when(() => forms.loadMo(any())).thenAnswer(
        (_) async => [
          {..._order, 'state': 'done'},
        ],
      );
      when(
        () => forms.loadProductMoves(any()),
      ).thenAnswer((_) async => <StockMove>[]);
      when(
        () => forms.loadWorkOrders(any()),
      ).thenAnswer((_) async => <MoWorkOrder>[]);
      when(() => forms.loadStockScrap(any())).thenAnswer((_) async => []);
      when(() => forms.loadUnbuildOrders(any())).thenAnswer((_) async => []);
      when(
        () => forms.loadProductScrap(any(), any()),
      ).thenAnswer((_) async => <Product>[]);
    });

    MoFormBloc build() =>
        MoFormBloc(forms, _MockSettings(), productionService: production);

    blocTest<MoFormBloc, MoFormState>(
      'opens the backorder Odoo made, not this order',
      build: build,
      seed: () => const MoFormState(moItem: [_order]),
      act: (bloc) => bloc.add(
        const ProduceOutcomeReceived(29, ProduceDone(openOrderIds: [30, 29])),
      ),
      expect: () => [
        isA<MoFormState>().having((s) => s.isLotBusy, 'busy', true),
        isA<MoFormState>()
            .having((s) => s.ordersToOpen, 'open', [30])
            .having((s) => s.successMessage, 'message', 'Backorder created')
            .having((s) => (s.moItem.first as Map)['state'], 'state', 'done'),
      ],
    );

    blocTest<MoFormBloc, MoFormState>(
      'forgets them once opened',
      build: build,
      seed: () => const MoFormState(ordersToOpen: [30]),
      act: (bloc) => bloc.add(const OrdersOpened()),
      expect: () => [
        isA<MoFormState>().having((s) => s.ordersToOpen, 'open', isEmpty),
      ],
    );

    blocTest<MoFormBloc, MoFormState>(
      'sets the quantity being produced, without producing',
      build: () {
        when(
          () => production.setQtyProducing(29, 4),
        ).thenAnswer((_) async => const ProduceDone());
        return build();
      },
      seed: () => const MoFormState(moItem: [_order]),
      act: (bloc) => bloc.add(const SetQtyProducingMo(29, 4)),
      verify: (_) {
        verify(() => production.setQtyProducing(29, 4)).called(1);
        verifyNever(() => production.markDone(any()));
      },
    );
  });

  group('Produce button', () {
    test("is named as Odoo's is", () {
      expect(
        moProduceLabel({'qty_producing': 0.0, 'product_qty': 10.0}),
        'Produce All',
      );
      expect(
        moProduceLabel({'qty_producing': 10.0, 'product_qty': 10.0}),
        'Produce All',
      );
      expect(
        moProduceLabel({'qty_producing': 4.0, 'product_qty': 10.0}),
        'Produce',
      );
      expect(moProducingText(_order), '4.00 / 10.00 Units');
      expect(moCanProduce(_order), isTrue);
      expect(moCanProduce({'state': 'draft'}), isFalse);
      expect(moCanProduce({'state': 'done'}), isFalse);
    });

    Widget host(Map<String, dynamic> order, {VoidCallback? onEdit}) =>
        MaterialApp(
          home: Scaffold(
            bottomNavigationBar: MoProduceBar(
              order: order,
              onEditQuantity: onEdit ?? () {},
              onProduce: () {},
            ),
          ),
        );

    testWidgets('shows the quantity being produced and lets it change', (
      tester,
    ) async {
      var edits = 0;
      await tester.pumpWidget(host(_order, onEdit: () => edits++));

      expect(find.text('4.00 / 10.00 Units'), findsOneWidget);
      expect(find.text('Produce'), findsOneWidget);
      await tester.tap(find.text('4.00 / 10.00 Units'));
      expect(edits, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a serial number is produced one unit at a time', (
      tester,
    ) async {
      var edits = 0;
      await tester.pumpWidget(
        host({
          ..._order,
          'qty_producing': 0.0,
          'product_tracking': 'serial',
        }, onEdit: () => edits++),
      );

      expect(find.text('Produce All'), findsOneWidget);
      await tester.tap(find.text('0.00 / 10.00 Units'));
      expect(edits, 0);
    });
  });
}
