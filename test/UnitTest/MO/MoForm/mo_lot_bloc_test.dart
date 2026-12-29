import 'dart:async';

import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/Dashboard/services/settings_storage_service.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/bloc/mo_form/mo_form_bloc.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/bloc/mo_form/mo_form_event.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/bloc/mo_form/mo_form_state.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/mo_lot_info.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/mo_work_order.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/produce_outcome.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/product.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/stock_move.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/service/mo_form_service.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/service/mo_production_service.dart';
import 'package:mobo_manufacturing_app/shared/models/odoo_wizard_action.dart';
import 'package:mocktail/mocktail.dart';

class _MockMoFormService extends Mock implements MoFormService {}

class _MockProductionService extends Mock implements MoProductionService {}

class _MockSettings extends Mock implements SettingsStorageService {}

const _wizard = OdooWizardAction(
  resModel: 'mrp.production.serials',
  context: {'default_production_id': 1},
);

/// A loaded serial-tracked order, as `search_read` returns it on Odoo 17.
const _loadedOrder = [
  {
    'id': 1,
    'state': 'confirmed',
    'product_tracking': 'serial',
    'product_qty': 1.0,
    'lot_producing_id': false,
    'product_id': [12, 'Stool'],
    'company_id': [1, 'My Company'],
  },
];

void main() {
  late _MockMoFormService forms;
  late _MockProductionService production;

  MoFormBloc buildBloc() =>
      MoFormBloc(forms, _MockSettings(), productionService: production);

  setUpAll(() {
    registerFallbackValue(<StockMove>[]);
    registerFallbackValue(
      MoLotInfo.fromMo(const {'state': 'confirmed'}, major: 17),
    );
  });

  setUp(() {
    forms = _MockMoFormService();
    production = _MockProductionService();

    // After every action the bloc re-reads the whole screen.
    when(() => forms.initializeClient()).thenAnswer((_) async {});
    when(() => forms.loadMo(any())).thenAnswer((_) async => _loadedOrder);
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
    when(() => production.serverMajor()).thenAnswer((_) async => 17);
  });

  MoFormState loaded() => const MoFormState(moItem: _loadedOrder);

  group('Generate', () {
    blocTest<MoFormBloc, MoFormState>(
      'shows the busy indicator, generates, then reloads the order',
      build: () {
        when(
          () => production.generateSerial(1),
        ).thenAnswer((_) async => const ProduceDone());
        return buildBloc();
      },
      seed: loaded,
      act: (bloc) => bloc.add(const GenerateProducingLot(1)),
      expect: () => [
        isA<MoFormState>().having((s) => s.isLotBusy, 'busy', true),
        isA<MoFormState>()
            .having((s) => s.isLotBusy, 'busy', false)
            .having((s) => s.errorMessage, 'error', isEmpty),
      ],
      verify: (_) {
        verify(() => production.generateSerial(1)).called(1);
        verify(() => forms.loadMo(1)).called(1);
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'does not flash the whole-screen skeleton for a one-field change',
      build: () {
        when(
          () => production.generateSerial(1),
        ).thenAnswer((_) async => const ProduceDone());
        return buildBloc();
      },
      seed: loaded,
      act: (bloc) => bloc.add(const GenerateProducingLot(1)),
      verify: (bloc) =>
          expect(bloc.state.isLoading, isFalse, reason: 'isLoading stays off'),
    );

    blocTest<MoFormBloc, MoFormState>(
      'Odoo 19 hands back the serial-numbers wizard for the page to open',
      build: () {
        when(
          () => production.generateSerial(1),
        ).thenAnswer((_) async => const ProduceWizard(_wizard));
        return buildBloc();
      },
      seed: loaded,
      act: (bloc) => bloc.add(const GenerateProducingLot(1)),
      verify: (bloc) {
        expect(bloc.state.pendingProduceWizard, _wizard);
        expect(bloc.state.isLotBusy, isFalse);
        expect(bloc.state.errorMessage, isEmpty);
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'shows Odoo\'s message when it refuses',
      build: () {
        when(() => production.generateSerial(1)).thenAnswer(
          (_) async => const ProduceFailed(
            'Please set the first Serial Number or a default sequence',
          ),
        );
        return buildBloc();
      },
      seed: loaded,
      act: (bloc) => bloc.add(const GenerateProducingLot(1)),
      verify: (bloc) {
        expect(
          bloc.state.errorMessage,
          'Please set the first Serial Number or a default sequence',
        );
        expect(bloc.state.isLotBusy, isFalse);
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'an exception does not leave the field stuck on busy',
      build: () {
        when(
          () => production.generateSerial(1),
        ).thenThrow(Exception('Network error'));
        return buildBloc();
      },
      seed: loaded,
      act: (bloc) => bloc.add(const GenerateProducingLot(1)),
      verify: (bloc) {
        expect(bloc.state.isLotBusy, isFalse);
        expect(bloc.state.errorMessage, contains('Network error'));
      },
    );
  });

  group('Pick / clear', () {
    blocTest<MoFormBloc, MoFormState>(
      'picks an existing lot by id',
      build: () {
        when(
          () => production.setProducingLots(any(), 1, [7]),
        ).thenAnswer((_) async => const ProduceDone());
        return buildBloc();
      },
      seed: loaded,
      act: (bloc) => bloc.add(const SetProducingLot(1, lotId: 7)),
      verify: (_) {
        final info =
            verify(
                  () => production.setProducingLots(captureAny(), 1, [7]),
                ).captured.single
                as MoLotInfo;
        expect(info.major, 17);
        expect(info.isSerial, isTrue);
        expect(info.productId, 12);
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'a typed name uses (or creates) the lot of that name',
      build: () {
        when(
          () => production.useLotNamed(any(), 1, 'SN-0009'),
        ).thenAnswer((_) async => const ProduceDone());
        return buildBloc();
      },
      seed: loaded,
      act: (bloc) => bloc.add(const SetProducingLot(1, newName: 'SN-0009')),
      verify: (_) {
        verify(() => production.useLotNamed(any(), 1, 'SN-0009')).called(1);
        verifyNever(() => production.setProducingLots(any(), any(), any()));
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'clears the field',
      build: () {
        when(
          () => production.clearProducingLots(any(), 1),
        ).thenAnswer((_) async => const ProduceDone());
        return buildBloc();
      },
      seed: loaded,
      act: (bloc) => bloc.add(const ClearProducingLot(1)),
      verify: (_) =>
          verify(() => production.clearProducingLots(any(), 1)).called(1),
    );

    blocTest<MoFormBloc, MoFormState>(
      'refuses politely before the order has loaded',
      build: buildBloc,
      act: (bloc) => bloc.add(const ClearProducingLot(1)),
      verify: (bloc) {
        expect(bloc.state.errorMessage, contains('not loaded'));
        verifyNever(() => production.clearProducingLots(any(), any()));
      },
    );
  });

  group('Mass produce (Odoo 17)', () {
    blocTest<MoFormBloc, MoFormState>(
      'opens the wizard Odoo builds',
      build: () {
        when(
          () => production.openSerialMassProduce(1),
        ).thenAnswer((_) async => const ProduceWizard(_wizard));
        return buildBloc();
      },
      seed: loaded,
      act: (bloc) => bloc.add(const OpenSerialMassProduce(1)),
      verify: (bloc) => expect(bloc.state.pendingProduceWizard, _wizard),
    );
  });

  group('Wizard answers', () {
    blocTest<MoFormBloc, MoFormState>(
      'a finished answer clears the pending wizard and reloads',
      build: buildBloc,
      seed: () => loaded().copyWith(pendingProduceWizard: _wizard),
      act: (bloc) => bloc.add(const ProduceOutcomeReceived(1, ProduceDone())),
      verify: (bloc) {
        expect(bloc.state.pendingProduceWizard, isNull);
        expect(bloc.state.isLotBusy, isFalse);
        verify(() => forms.loadMo(1)).called(1);
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'an answer can lead to the next wizard in the chain',
      build: buildBloc,
      seed: () => loaded().copyWith(pendingProduceWizard: _wizard),
      act: (bloc) => bloc.add(
        const ProduceOutcomeReceived(
          1,
          ProduceWizard(OdooWizardAction(resModel: 'mrp.production.backorder')),
        ),
      ),
      verify: (bloc) => expect(
        bloc.state.pendingProduceWizard?.resModel,
        'mrp.production.backorder',
      ),
    );

    blocTest<MoFormBloc, MoFormState>(
      'a refused answer reports the message and drops the wizard',
      build: buildBloc,
      seed: () => loaded().copyWith(pendingProduceWizard: _wizard),
      act: (bloc) => bloc.add(
        const ProduceOutcomeReceived(
          1,
          ProduceFailed('Existing Serial Numbers'),
        ),
      ),
      verify: (bloc) {
        expect(bloc.state.pendingProduceWizard, isNull);
        expect(bloc.state.errorMessage, 'Existing Serial Numbers');
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'discarding drops the wizard without touching the server',
      build: buildBloc,
      seed: () => loaded().copyWith(pendingProduceWizard: _wizard),
      act: (bloc) => bloc.add(const DismissProduceWizard()),
      verify: (bloc) {
        expect(bloc.state.pendingProduceWizard, isNull);
        verifyNever(() => forms.loadMo(any()));
      },
    );
  });

  group('Overlap and reload safety', () {
    blocTest<MoFormBloc, MoFormState>(
      'a second Generate while one is running is ignored',
      build: () {
        final gate = Completer<ProduceOutcome>();
        when(() => production.generateSerial(1)).thenAnswer((_) => gate.future);
        // Finish the first one a moment after both have been dispatched.
        Future<void>.delayed(
          const Duration(milliseconds: 20),
          () => gate.complete(const ProduceDone()),
        );
        return buildBloc();
      },
      seed: loaded,
      act: (bloc) {
        bloc.add(const GenerateProducingLot(1));
        bloc.add(const GenerateProducingLot(1));
      },
      wait: const Duration(milliseconds: 80),
      verify: (_) => verify(() => production.generateSerial(1)).called(1),
    );

    blocTest<MoFormBloc, MoFormState>(
      'Produce All is ignored while a lot operation is running',
      build: buildBloc,
      seed: () => loaded().copyWith(isLotBusy: true),
      act: (bloc) => bloc.add(
        ProduceAllMo(const [
          {'id': 1},
        ]),
      ),
      verify: (_) => verifyNever(() => production.markDone(any())),
    );

    blocTest<MoFormBloc, MoFormState>(
      'says so when Odoo reports success but the order is still open',
      build: () {
        when(
          () => production.markDone(1),
        ).thenAnswer((_) async => const ProduceDone());
        return buildBloc();
      },
      seed: loaded,
      act: (bloc) => bloc.add(
        ProduceAllMo(const [
          {'id': 1},
        ]),
      ),
      verify: (bloc) {
        expect(bloc.state.errorMessage, contains('not done yet'));
        expect(bloc.state.isLoading, isFalse);
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'stays quiet when the order really is done',
      build: () {
        when(
          () => production.markDone(1),
        ).thenAnswer((_) async => const ProduceDone());
        when(() => forms.loadMo(any())).thenAnswer(
          (_) async => [
            {..._loadedOrder.first, 'state': 'done'},
          ],
        );
        return buildBloc();
      },
      seed: loaded,
      act: (bloc) => bloc.add(
        ProduceAllMo(const [
          {'id': 1},
        ]),
      ),
      verify: (bloc) {
        expect(bloc.state.errorMessage, isEmpty);
        expect(bloc.state.moItem.first['state'], 'done');
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'a reload that comes back empty keeps the order on screen',
      build: () {
        when(
          () => production.generateSerial(1),
        ).thenAnswer((_) async => const ProduceDone());
        when(() => forms.loadMo(any())).thenAnswer((_) async => []);
        return buildBloc();
      },
      seed: loaded,
      act: (bloc) => bloc.add(const GenerateProducingLot(1)),
      verify: (bloc) {
        expect(bloc.state.moItem, _loadedOrder);
        expect(bloc.state.isLotBusy, isFalse);
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'a failing refresh after a wizard answer does not leave the field busy',
      build: () {
        when(() => forms.loadMo(any())).thenThrow(Exception('offline'));
        return buildBloc();
      },
      seed: () => loaded().copyWith(pendingProduceWizard: _wizard),
      act: (bloc) => bloc.add(const ProduceOutcomeReceived(1, ProduceDone())),
      verify: (bloc) {
        expect(bloc.state.isLotBusy, isFalse);
        expect(bloc.state.errorMessage, contains('offline'));
      },
    );
  });

  group('Tracked component lines never get a typed quantity', () {
    final trackedMove = StockMove(
      id: 5,
      productId: const [12, 'Stool'],
      picked: false,
      hasTracking: 'serial',
    );
    final plainMove = StockMove(
      id: 6,
      productId: const [20, 'Screw'],
      picked: false,
    );

    MoFormState withLines() => const MoFormState(moItem: _loadedOrder).copyWith(
      moveProducts: [trackedMove, plainMove],
      products: [
        Product(id: 12, name: 'Stool', tracking: 'serial'),
        Product(id: 20, name: 'Screw'),
      ],
    );

    blocTest<MoFormBloc, MoFormState>(
      'editing a tracked component sends only the planned quantity',
      build: () {
        when(
          () => forms.updateProductMove(any(), any(), any(), any(), any()),
        ).thenAnswer((_) async => true);
        return buildBloc();
      },
      seed: withLines,
      act: (bloc) => bloc.add(
        const UpdateProductMove(
          productMoveId: 5,
          productId: 12,
          productName: 'Stool',
          quantity: 2,
          toConsume: 3,
        ),
      ),
      verify: (_) => verify(
        // `null` = leave quantity out: it is the sum of the lot lines, and a
        // typed one creates a line with no lot.
        () => forms.updateProductMove(5, 12, 'Stool', null, 3.0),
      ).called(1),
    );

    blocTest<MoFormBloc, MoFormState>(
      'an untracked component still gets its consumed quantity',
      build: () {
        when(
          () => forms.updateProductMove(any(), any(), any(), any(), any()),
        ).thenAnswer((_) async => true);
        return buildBloc();
      },
      seed: withLines,
      act: (bloc) => bloc.add(
        const UpdateProductMove(
          productMoveId: 6,
          productId: 20,
          productName: 'Screw',
          quantity: 4,
          toConsume: 4,
        ),
      ),
      verify: (_) => verify(
        () => forms.updateProductMove(6, 20, 'Screw', 4.0, 4.0),
      ).called(1),
    );

    blocTest<MoFormBloc, MoFormState>(
      'switching a line to a tracked product also drops the quantity',
      build: () {
        when(
          () => forms.updateProductMove(any(), any(), any(), any(), any()),
        ).thenAnswer((_) async => true);
        return buildBloc();
      },
      seed: withLines,
      act: (bloc) => bloc.add(
        const UpdateProductMove(
          productMoveId: 6,
          productId: 12,
          productName: 'Stool',
          quantity: 4,
          toConsume: 4,
        ),
      ),
      verify: (_) => verify(
        () => forms.updateProductMove(6, 12, 'Stool', null, 4.0),
      ).called(1),
    );

    blocTest<MoFormBloc, MoFormState>(
      'adding a tracked component sends no consumed quantity',
      build: () {
        when(
          () =>
              forms.addProductToLine(any(), any(), any(), any(), any(), any()),
        ).thenAnswer((_) async => 1);
        return buildBloc();
      },
      seed: withLines,
      act: (bloc) => bloc.add(
        const AddProductToLine(
          moId: 1,
          productId: 12,
          productName: 'Stool',
          toConsume: 2,
          quantity: 2,
          moProductId: 99,
        ),
      ),
      verify: (_) => verify(
        () => forms.addProductToLine(1, 12, 'Stool', 2.0, null, 99),
      ).called(1),
    );

    blocTest<MoFormBloc, MoFormState>(
      'adding an untracked component keeps its quantity',
      build: () {
        when(
          () =>
              forms.addProductToLine(any(), any(), any(), any(), any(), any()),
        ).thenAnswer((_) async => 1);
        return buildBloc();
      },
      seed: withLines,
      act: (bloc) => bloc.add(
        const AddProductToLine(
          moId: 1,
          productId: 20,
          productName: 'Screw',
          toConsume: 2,
          quantity: 2,
          moProductId: 99,
        ),
      ),
      verify: (_) => verify(
        () => forms.addProductToLine(1, 20, 'Screw', 2.0, 2.0, 99),
      ).called(1),
    );
  });
}
