import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/Dashboard/services/settings_storage_service.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/bloc/mo_form/mo_form_bloc.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/bloc/mo_form/mo_form_event.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/bloc/mo_form/mo_form_state.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/mo_work_order.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/produce_outcome.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/product.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/stock_move.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/unbuild_outcome.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/service/mo_form_service.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/service/mo_production_service.dart';
import 'package:mobo_manufacturing_app/shared/models/odoo_wizard_action.dart';
import 'package:mocktail/mocktail.dart';

class MockMoFormService extends Mock implements MoFormService {}

class MockMoProductionService extends Mock implements MoProductionService {}

class MockSettingsStorageService extends Mock
    implements SettingsStorageService {}

/// Stubs every loader the bloc re-reads after an action.
///
/// Each action now refreshes the whole screen (header, components, work
/// orders, scraps, unbuilds) rather than just the part it touched, so a test
/// only has to stub the call it is actually about; a test that needs different
/// data stubs that loader again and wins.
void stubReload(MockMoFormService service) {
  when(() => service.loadMo(any())).thenAnswer(
    (_) async => [
      {'id': 1, 'state': 'confirmed'},
    ],
  );
  when(
    () => service.loadProductMoves(any()),
  ).thenAnswer((_) async => <StockMove>[]);
  when(
    () => service.loadWorkOrders(any()),
  ).thenAnswer((_) async => <MoWorkOrder>[]);
  when(() => service.loadStockScrap(any())).thenAnswer((_) async => []);
  when(() => service.loadUnbuildOrders(any())).thenAnswer((_) async => []);
  when(
    () => service.loadProductScrap(any(), any()),
  ).thenAnswer((_) async => <Product>[]);
}

void main() {
  late MockMoFormService mockMoFormService;
  late MockSettingsStorageService mockSettingsStorageService;
  late MockMoProductionService mockProductionService;

  setUpAll(() {
    registerFallbackValue(<StockMove>[]);
  });

  setUp(() {
    mockMoFormService = MockMoFormService();
    mockSettingsStorageService = MockSettingsStorageService();
    mockProductionService = MockMoProductionService();
    stubReload(mockMoFormService);
  });

  group("Manufacturing Update - ", () {
    /// Manufacturing Update ///

    blocTest<MoFormBloc, MoFormState>(
      'emits loading and success state when manufacturing order is updated',
      build: () {
        when(
          () => mockMoFormService.initializeClient(),
        ).thenAnswer((_) async {});
        when(
          () => mockMoFormService.updateManufacturingDetails(any(), any()),
        ).thenAnswer((_) async => true);
        when(() => mockMoFormService.loadMo(any())).thenAnswer(
          (_) async => [
            {'id': 1},
          ],
        );

        return MoFormBloc(mockMoFormService, mockSettingsStorageService);
      },
      act: (bloc) => bloc.add(
        UpdateManufacturingDetails({
          'product_id': 1,
          'bom_id': 1,
          'user_id': 1,
          'product_qty': 1,
          'qty_produced': 1,
          'date_start': DateTime.now(),
          'date_finished': DateTime.now(),
        }, 1),
      ),
      expect: () => [
        const MoFormState(isLoading: true),

        isA<MoFormState>()
            .having((s) => s.isLoading, 'isLoading', false)
            .having((s) => s.moItem.isNotEmpty, 'moItem', true),
      ],
      verify: (_) {
        verify(
          () => mockMoFormService.updateManufacturingDetails(any(), any()),
        ).called(1);
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'emits loading and error state when manufacturing order update is failed',
      build: () {
        when(
          () => mockMoFormService.initializeClient(),
        ).thenAnswer((_) async {});
        when(
          () => mockMoFormService.updateManufacturingDetails(any(), any()),
        ).thenAnswer((_) async => false);
        when(() => mockMoFormService.loadMo(any())).thenAnswer(
          (_) async => [
            {'id': 1},
          ],
        );

        return MoFormBloc(mockMoFormService, mockSettingsStorageService);
      },
      act: (bloc) => bloc.add(
        UpdateManufacturingDetails({
          'product_id': 1,
          'bom_id': 1,
          'user_id': 1,
          'product_qty': 1,
          'qty_produced': 1,
          'date_start': DateTime.now(),
          'date_finished': DateTime.now(),
        }, 1),
      ),
      expect: () => [
        const MoFormState(isLoading: true),

        isA<MoFormState>()
            .having((s) => s.isLoading, 'isLoading', false)
            .having(
              (s) => s.errorMessage,
              'errorMessage',
              'Failed to update manufacturing details',
            )
            .having((s) => s.moItem.isEmpty, 'moItem', true),
      ],
      verify: (_) {
        verify(
          () => mockMoFormService.updateManufacturingDetails(any(), any()),
        ).called(1);
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'emits loading and error state when exception is thrown',
      build: () {
        when(
          () => mockMoFormService.initializeClient(),
        ).thenAnswer((_) async {});
        when(
          () => mockMoFormService.updateManufacturingDetails(any(), any()),
        ).thenThrow(Exception('Network error'));

        return MoFormBloc(mockMoFormService, mockSettingsStorageService);
      },
      act: (bloc) => bloc.add(
        UpdateManufacturingDetails({
          'product_id': 1,
          'bom_id': 1,
          'user_id': 1,
          'product_qty': 1,
          'qty_produced': 1,
          'date_start': DateTime.now(),
          'date_finished': DateTime.now(),
        }, 1),
      ),
      expect: () => [
        const MoFormState(isLoading: true),

        isA<MoFormState>()
            .having((s) => s.isLoading, 'isLoading', false)
            .having(
              (s) => s.errorMessage,
              'errorMessage',
              contains('Network error'),
            ),
      ],
      verify: (_) {
        verify(
          () => mockMoFormService.updateManufacturingDetails(any(), any()),
        ).called(1);
        verifyNever(() => mockMoFormService.loadMo(any()));
      },
    );
  });

  group("Work order actions - ", () {
    /// Start work order ///

    blocTest<MoFormBloc, MoFormState>(
      'emits loading and success state when work order is started',
      build: () {
        when(
          () => mockMoFormService.initializeClient(),
        ).thenAnswer((_) async {});
        when(
          () => mockMoFormService.startWorkOrder(any(), any()),
        ).thenAnswer((_) async => true);
        when(
          () => mockMoFormService.loadWorkOrders(any()),
        ).thenAnswer((_) async => []);

        return MoFormBloc(mockMoFormService, mockSettingsStorageService);
      },
      act: (bloc) => bloc.add(StartWorkOrder(1, 10)),
      expect: () => [
        const MoFormState(isLoading: true),

        isA<MoFormState>()
            .having((s) => s.isLoading, 'isLoading', false)
            .having((s) => s.workOrderStarted[10], 'workOrderStarted', true)
            .having(
              (s) => s.workOrderStartTimes.containsKey(10),
              'workOrderStartTimes',
              true,
            ),
      ],
      verify: (_) {
        verify(() => mockMoFormService.startWorkOrder(1, 10)).called(1);
        verify(() => mockMoFormService.loadWorkOrders(1)).called(1);
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'emits loading and error state when exception is thrown',
      build: () {
        when(
          () => mockMoFormService.initializeClient(),
        ).thenAnswer((_) async {});
        when(
          () => mockMoFormService.startWorkOrder(any(), any()),
        ).thenThrow(Exception('Network error'));

        return MoFormBloc(mockMoFormService, mockSettingsStorageService);
      },
      act: (bloc) => bloc.add(StartWorkOrder(1, 10)),
      expect: () => [
        const MoFormState(isLoading: true),

        isA<MoFormState>()
            .having((s) => s.isLoading, 'isLoading', false)
            .having(
              (s) => s.errorMessage,
              'errorMessage',
              contains('Network error'),
            ),
      ],
      verify: (_) {
        verify(() => mockMoFormService.startWorkOrder(1, 10)).called(1);
      },
    );

    /// Pause work order ///

    blocTest<MoFormBloc, MoFormState>(
      'emits loading and success state when work order is paused',
      build: () {
        when(
          () => mockMoFormService.initializeClient(),
        ).thenAnswer((_) async {});
        when(
          () => mockMoFormService.pauseWorkOrder(any(), any()),
        ).thenAnswer((_) async => true);
        when(
          () => mockMoFormService.loadWorkOrders(any()),
        ).thenAnswer((_) async => []);

        return MoFormBloc(mockMoFormService, mockSettingsStorageService);
      },
      act: (bloc) => bloc.add(PauseWorkOrder(1, 10)),
      expect: () => [
        const MoFormState(isLoading: true),
        // A pause re-reads the whole order, not only the work-order list.
        isA<MoFormState>()
            .having((s) => s.isLoading, 'isLoading', false)
            .having((s) => s.workOrders, 'workOrders', isEmpty)
            .having((s) => s.moItem.isNotEmpty, 'moItem reloaded', true),
      ],
      verify: (_) {
        verify(() => mockMoFormService.pauseWorkOrder(1, 10)).called(1);
        verify(() => mockMoFormService.loadWorkOrders(1)).called(1);
        verify(() => mockMoFormService.loadMo(1)).called(1);
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'emits loading and error state when exception is thrown',
      build: () {
        when(
          () => mockMoFormService.initializeClient(),
        ).thenAnswer((_) async {});
        when(
          () => mockMoFormService.pauseWorkOrder(any(), any()),
        ).thenThrow(Exception('Network error'));

        return MoFormBloc(mockMoFormService, mockSettingsStorageService);
      },
      act: (bloc) => bloc.add(PauseWorkOrder(1, 10)),
      expect: () => [
        const MoFormState(isLoading: true),

        isA<MoFormState>()
            .having((s) => s.isLoading, 'isLoading', false)
            .having(
              (s) => s.errorMessage,
              'errorMessage',
              contains('Network error'),
            ),
      ],
      verify: (_) {
        verify(() => mockMoFormService.pauseWorkOrder(1, 10)).called(1);
      },
    );

    /// Stop work order ///

    blocTest<MoFormBloc, MoFormState>(
      'emits loading and success state when work order is stopped',
      build: () {
        when(
          () => mockMoFormService.initializeClient(),
        ).thenAnswer((_) async {});
        when(
          () => mockMoFormService.stopWorkOrder(any(), any()),
        ).thenAnswer((_) async => true);
        when(
          () => mockMoFormService.loadWorkOrders(any()),
        ).thenAnswer((_) async => []);

        return MoFormBloc(mockMoFormService, mockSettingsStorageService);
      },
      act: (bloc) => bloc.add(StopWorkOrder(1, 10)),
      expect: () => [
        isA<MoFormState>().having((s) => s.isLoading, 'isLoading', true),
        isA<MoFormState>(),
        isA<MoFormState>().having((s) => s.isLoading, 'isLoading', false),
      ],
      verify: (_) {
        verify(() => mockMoFormService.stopWorkOrder(1, 10)).called(1);
        verify(() => mockMoFormService.loadWorkOrders(1)).called(1);
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'emits loading and error state when exception is thrown',
      build: () {
        when(
          () => mockMoFormService.initializeClient(),
        ).thenAnswer((_) async {});
        when(
          () => mockMoFormService.stopWorkOrder(any(), any()),
        ).thenThrow(Exception('Network error'));

        return MoFormBloc(mockMoFormService, mockSettingsStorageService);
      },
      act: (bloc) => bloc.add(StopWorkOrder(1, 10)),
      expect: () => [
        const MoFormState(isLoading: true),

        isA<MoFormState>()
            .having((s) => s.isLoading, 'isLoading', false)
            .having(
              (s) => s.errorMessage,
              'errorMessage',
              contains('Network error'),
            ),
      ],
      verify: (_) {
        verify(() => mockMoFormService.stopWorkOrder(1, 10)).called(1);
      },
    );
  });

  group("Manufacturing button actions - ", () {
    /// Unbuild MO ///

    blocTest<MoFormBloc, MoFormState>(
      'emits loading and success state when unbuild manufacturing',
      build: () {
        when(
          () => mockMoFormService.initializeClient(),
        ).thenAnswer((_) async {});
        when(
          () => mockMoFormService.unbuildMo(
            any(),
            quantity: any(named: 'quantity'),
          ),
        ).thenAnswer((_) async => const UnbuildDone());
        when(() => mockMoFormService.loadMo(any())).thenAnswer((_) async => []);

        when(
          () => mockMoFormService.loadUnbuildOrders(any()),
        ).thenAnswer((_) async => []);

        return MoFormBloc(mockMoFormService, mockSettingsStorageService);
      },
      act: (bloc) => bloc.add(
        UnbuildMo([
          {"id": 1},
        ]),
      ),
      expect: () => [
        isA<MoFormState>().having((s) => s.isLoading, 'isLoading', true),
        isA<MoFormState>().having((s) => s.isLoading, 'isLoading', false),
      ],
      verify: (_) {
        verify(
          () => mockMoFormService.unbuildMo([
            {'id': 1},
          ], quantity: null),
        ).called(1);
        verify(() => mockMoFormService.loadMo(1)).called(1);
        verify(() => mockMoFormService.loadUnbuildOrders(1)).called(1);
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'emits loading and error state when unbuild manufacturing',
      build: () {
        when(
          () => mockMoFormService.initializeClient(),
        ).thenAnswer((_) async {});
        when(
          () => mockMoFormService.unbuildMo(
            any(),
            quantity: any(named: 'quantity'),
          ),
        ).thenAnswer(
          (_) async => const UnbuildFailed(
            'You should provide a lot number for the final product.',
          ),
        );

        return MoFormBloc(mockMoFormService, mockSettingsStorageService);
      },
      act: (bloc) => bloc.add(
        UnbuildMo([
          {"id": 1},
        ]),
      ),
      expect: () => [
        isA<MoFormState>().having((s) => s.isLoading, 'isLoading', true),
        isA<MoFormState>()
            .having((s) => s.isLoading, 'isLoading', false)
            .having(
              (s) => s.errorMessage,
              'errorMessage',
              'You should provide a lot number for the final product.',
            ),
      ],
      verify: (_) {
        verify(
          () => mockMoFormService.unbuildMo([
            {'id': 1},
          ], quantity: null),
        ).called(1);
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'emits loading and error state when exception is thrown',
      build: () {
        when(
          () => mockMoFormService.initializeClient(),
        ).thenAnswer((_) async {});
        when(
          () => mockMoFormService.unbuildMo(
            any(),
            quantity: any(named: 'quantity'),
          ),
        ).thenThrow(Exception('Network error'));

        return MoFormBloc(mockMoFormService, mockSettingsStorageService);
      },
      act: (bloc) => bloc.add(
        UnbuildMo([
          {"id": 1},
        ]),
      ),
      expect: () => [
        isA<MoFormState>().having((s) => s.isLoading, 'isLoading', true),
        isA<MoFormState>()
            .having((s) => s.isLoading, 'isLoading', false)
            .having(
              (s) => s.errorMessage,
              'errorMessage',
              contains('Network error'),
            ),
      ],
      verify: (_) {
        verify(
          () => mockMoFormService.unbuildMo([
            {'id': 1},
          ], quantity: null),
        ).called(1);
      },
    );

    const question = UnbuildNeedsConfirmation(
      unbuildId: 5,
      productName: 'Bacon Burger',
      quantity: 1,
      uomName: 'Units',
    );

    blocTest<MoFormBloc, MoFormState>(
      "keeps Odoo's insufficient-quantity question for the user to answer",
      build: () {
        when(
          () => mockMoFormService.initializeClient(),
        ).thenAnswer((_) async {});
        when(
          () => mockMoFormService.unbuildMo(
            any(),
            quantity: any(named: 'quantity'),
          ),
        ).thenAnswer((_) async => question);
        return MoFormBloc(mockMoFormService, mockSettingsStorageService);
      },
      act: (bloc) => bloc.add(
        const UnbuildMo([
          {'id': 1},
        ], quantity: 1),
      ),
      expect: () => [
        isA<MoFormState>().having((s) => s.isLoading, 'isLoading', true),
        isA<MoFormState>()
            .having((s) => s.isLoading, 'isLoading', false)
            .having((s) => s.errorMessage, 'errorMessage', '')
            .having((s) => s.pendingUnbuildWarning, 'question', question),
      ],
    );

    blocTest<MoFormBloc, MoFormState>(
      'Confirm unbuilds the draft and reloads the order',
      build: () {
        when(
          () => mockMoFormService.initializeClient(),
        ).thenAnswer((_) async {});
        when(
          () => mockMoFormService.confirmUnbuild(5),
        ).thenAnswer((_) async => const UnbuildDone());
        return MoFormBloc(mockMoFormService, mockSettingsStorageService);
      },
      seed: () => const MoFormState(pendingUnbuildWarning: question),
      act: (bloc) => bloc.add(const ConfirmInsufficientUnbuild(question, 1)),
      expect: () => [
        isA<MoFormState>()
            .having((s) => s.isLoading, 'isLoading', true)
            .having((s) => s.pendingUnbuildWarning, 'question', isNull),
        isA<MoFormState>()
            .having((s) => s.isLoading, 'isLoading', false)
            .having((s) => s.moItem, 'moItem', isNotEmpty),
      ],
      verify: (_) {
        verify(() => mockMoFormService.confirmUnbuild(5)).called(1);
        verify(() => mockMoFormService.loadUnbuildOrders(1)).called(1);
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'Discard deletes the draft unbuild',
      build: () {
        when(
          () => mockMoFormService.discardUnbuild(5),
        ).thenAnswer((_) async => true);
        return MoFormBloc(mockMoFormService, mockSettingsStorageService);
      },
      seed: () => const MoFormState(pendingUnbuildWarning: question),
      act: (bloc) => bloc.add(const DismissInsufficientUnbuild(question)),
      expect: () => [
        isA<MoFormState>().having(
          (s) => s.pendingUnbuildWarning,
          'question',
          isNull,
        ),
      ],
      verify: (_) {
        verify(() => mockMoFormService.discardUnbuild(5)).called(1);
      },
    );

    /// Cancel MO ///
    blocTest<MoFormBloc, MoFormState>(
      'emits loading and success state when cancel manufacturing',
      build: () {
        when(
          () => mockMoFormService.initializeClient(),
        ).thenAnswer((_) async {});
        when(
          () => mockMoFormService.cancelMo(any()),
        ).thenAnswer((_) async => true);
        when(() => mockMoFormService.loadMo(any())).thenAnswer((_) async => []);

        return MoFormBloc(mockMoFormService, mockSettingsStorageService);
      },
      act: (bloc) => bloc.add(
        CancelMo([
          {"id": 1},
        ]),
      ),
      expect: () => [
        isA<MoFormState>().having((s) => s.isLoading, 'isLoading', true),
        isA<MoFormState>().having((s) => s.isLoading, 'isLoading', false),
      ],
      verify: (_) {
        verify(() => mockMoFormService.cancelMo(1)).called(1);
        verify(() => mockMoFormService.loadMo(1)).called(1);
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'emits loading and error state when cancel manufacturing',
      build: () {
        when(
          () => mockMoFormService.initializeClient(),
        ).thenAnswer((_) async {});
        when(
          () => mockMoFormService.cancelMo(any()),
        ).thenAnswer((_) async => false);

        return MoFormBloc(mockMoFormService, mockSettingsStorageService);
      },
      act: (bloc) => bloc.add(
        CancelMo([
          {'id': 1},
        ]),
      ),
      expect: () => [
        isA<MoFormState>().having((s) => s.isLoading, 'isLoading', true),
        isA<MoFormState>().having((s) => s.isLoading, 'isLoading', false),
      ],
      verify: (_) {
        verify(() => mockMoFormService.cancelMo(1)).called(1);
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'emits loading and error state when exception is thrown',
      build: () {
        when(
          () => mockMoFormService.initializeClient(),
        ).thenAnswer((_) async {});
        when(
          () => mockMoFormService.cancelMo(any()),
        ).thenThrow(Exception("Network error"));

        return MoFormBloc(mockMoFormService, mockSettingsStorageService);
      },
      act: (bloc) => bloc.add(
        CancelMo([
          {'id': 1},
        ]),
      ),
      expect: () => [
        isA<MoFormState>().having((s) => s.isLoading, 'isLoading', true),
        isA<MoFormState>()
            .having((s) => s.isLoading, 'isLoading', false)
            .having(
              (s) => s.errorMessage,
              'errorMessage',
              contains('Network error'),
            ),
      ],
      verify: (_) {
        verify(() => mockMoFormService.cancelMo(1)).called(1);
      },
    );

    /// Confirm MO ///
    blocTest<MoFormBloc, MoFormState>(
      'emits loading and success state when confirm manufacturing order',
      build: () {
        when(
          () => mockMoFormService.initializeClient(),
        ).thenAnswer((_) async {});
        when(
          () => mockMoFormService.confirmMo(any()),
        ).thenAnswer((_) async => true);
        when(() => mockMoFormService.loadMo(any())).thenAnswer((_) async => []);
        return MoFormBloc(mockMoFormService, mockSettingsStorageService);
      },
      act: (bloc) => bloc.add(
        ConfirmMo([
          {'id': 1},
        ]),
      ),
      expect: () => [
        isA<MoFormState>().having((s) => s.isLoading, 'isLoading', true),
        isA<MoFormState>().having((s) => s.isLoading, 'isLoading', false),
      ],
      verify: (_) {
        verify(() => mockMoFormService.confirmMo(1)).called(1);
        verify(() => mockMoFormService.loadMo(1)).called(1);
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'emits loading and error state when confirm manufacturing order',
      build: () {
        when(
          () => mockMoFormService.initializeClient(),
        ).thenAnswer((_) async {});
        when(
          () => mockMoFormService.confirmMo(any()),
        ).thenAnswer((_) async => false);
        return MoFormBloc(mockMoFormService, mockSettingsStorageService);
      },
      act: (bloc) => bloc.add(
        ConfirmMo([
          {'id': 1},
        ]),
      ),
      expect: () => [
        isA<MoFormState>().having((s) => s.isLoading, 'isLoading', true),
        isA<MoFormState>().having((s) => s.isLoading, 'isLoading', false),
      ],
      verify: (_) {
        verify(() => mockMoFormService.confirmMo(1)).called(1);
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'emits loading and error state when exception is thrown',
      build: () {
        when(
          () => mockMoFormService.initializeClient(),
        ).thenAnswer((_) async {});
        when(
          () => mockMoFormService.confirmMo(any()),
        ).thenThrow(Exception("Network error"));

        return MoFormBloc(mockMoFormService, mockSettingsStorageService);
      },
      act: (bloc) => bloc.add(
        ConfirmMo([
          {'id': 1},
        ]),
      ),
      expect: () => [
        isA<MoFormState>().having((s) => s.isLoading, 'isLoading', true),
        isA<MoFormState>()
            .having((s) => s.isLoading, 'isLoading', false)
            .having(
              (s) => s.errorMessage,
              'errorMessage',
              contains('Network error'),
            ),
      ],
      verify: (_) {
        verify(() => mockMoFormService.confirmMo(1)).called(1);
      },
    );

    /// Produce All MO ///
    blocTest<MoFormBloc, MoFormState>(
      'emits loading and success state when produce all manufacturing order',
      build: () {
        when(
          () => mockMoFormService.initializeClient(),
        ).thenAnswer((_) async {});
        when(
          () => mockProductionService.markDone(any()),
        ).thenAnswer((_) async => const ProduceDone());
        when(() => mockMoFormService.loadMo(any())).thenAnswer((_) async => []);
        when(
          () => mockMoFormService.loadProductMoves(any()),
        ).thenAnswer((_) async => []);
        return MoFormBloc(
          mockMoFormService,
          mockSettingsStorageService,
          productionService: mockProductionService,
        );
      },
      act: (bloc) => bloc.add(
        ProduceAllMo([
          {'id': 1},
        ]),
      ),
      expect: () => [
        isA<MoFormState>().having((s) => s.isLoading, 'isLoading', true),
        isA<MoFormState>().having((s) => s.isLoading, 'isLoading', false),
      ],
      verify: (_) {
        verify(() => mockProductionService.markDone(1)).called(1);
        verify(() => mockMoFormService.loadMo(1)).called(1);
      },
    );

    // Regression: an order marked Done kept every component at "Consumed
    // 0.00" because only the header was re-read after Produce All.
    blocTest<MoFormBloc, MoFormState>(
      'produce all re-reads the consumed quantities, not just the header',
      build: () {
        when(
          () => mockMoFormService.initializeClient(),
        ).thenAnswer((_) async {});
        when(
          () => mockProductionService.markDone(any()),
        ).thenAnswer((_) async => const ProduceDone());
        when(() => mockMoFormService.loadMo(any())).thenAnswer(
          (_) async => [
            {'id': 1, 'state': 'done'},
          ],
        );
        when(() => mockMoFormService.loadProductMoves(any())).thenAnswer(
          (_) async => [
            StockMove.fromJson({
              'id': 7,
              'product_id': [5, 'Stool Top'],
              'product_uom_qty': 10.0,
              'quantity': 10.0,
              'picked': true,
            }),
          ],
        );
        return MoFormBloc(
          mockMoFormService,
          mockSettingsStorageService,
          productionService: mockProductionService,
        );
      },
      seed: () => MoFormState(
        moItem: const [
          {'id': 1, 'state': 'progress'},
        ],
        moveProducts: [
          StockMove.fromJson({
            'id': 7,
            'product_id': [5, 'Stool Top'],
            'product_uom_qty': 10.0,
            'quantity': 0.0,
            'picked': false,
          }),
        ],
      ),
      act: (bloc) => bloc.add(
        ProduceAllMo([
          {'id': 1},
        ]),
      ),
      expect: () => [
        isA<MoFormState>().having((s) => s.isLoading, 'isLoading', true),
        isA<MoFormState>()
            .having((s) => s.isLoading, 'isLoading', false)
            .having((s) => s.moItem.first['state'], 'state', 'done')
            .having((s) => s.moveProducts.single.quantity, 'consumed', 10.0),
      ],
      verify: (_) {
        // Everything the screen shows is refreshed together.
        verify(() => mockMoFormService.loadProductMoves(1)).called(1);
        verify(() => mockMoFormService.loadWorkOrders(1)).called(1);
        verify(() => mockMoFormService.loadStockScrap(1)).called(1);
        verify(() => mockMoFormService.loadUnbuildOrders(1)).called(1);
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'shows Odoo\'s own message when produce all is refused',
      build: () {
        when(
          () => mockMoFormService.initializeClient(),
        ).thenAnswer((_) async {});
        when(() => mockProductionService.markDone(any())).thenAnswer(
          (_) async => const ProduceFailed(
            'You need to supply a Lot/Serial Number for product:\n'
            '- [D_0045_N] Stool (Navy)',
          ),
        );
        when(() => mockMoFormService.loadMo(any())).thenAnswer((_) async => []);
        when(
          () => mockMoFormService.loadProductMoves(any()),
        ).thenAnswer((_) async => []);
        return MoFormBloc(
          mockMoFormService,
          mockSettingsStorageService,
          productionService: mockProductionService,
        );
      },
      act: (bloc) => bloc.add(
        ProduceAllMo([
          {'id': 1},
        ]),
      ),
      expect: () => [
        isA<MoFormState>().having((s) => s.isLoading, 'isLoading', true),
        isA<MoFormState>()
            .having((s) => s.isLoading, 'isLoading', false)
            .having(
              (s) => s.errorMessage,
              'errorMessage',
              contains('You need to supply a Lot/Serial Number'),
            ),
      ],
      verify: (_) {
        verify(() => mockProductionService.markDone(1)).called(1);
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'hands the backorder wizard to the UI instead of reporting success',
      build: () {
        when(
          () => mockMoFormService.initializeClient(),
        ).thenAnswer((_) async {});
        when(() => mockProductionService.markDone(any())).thenAnswer(
          (_) async => const ProduceWizard(
            OdooWizardAction(resModel: 'mrp.production.backorder'),
          ),
        );
        when(() => mockMoFormService.loadMo(any())).thenAnswer((_) async => []);
        when(
          () => mockMoFormService.loadProductMoves(any()),
        ).thenAnswer((_) async => []);
        return MoFormBloc(
          mockMoFormService,
          mockSettingsStorageService,
          productionService: mockProductionService,
        );
      },
      act: (bloc) => bloc.add(
        ProduceAllMo([
          {'id': 1},
        ]),
      ),
      expect: () => [
        isA<MoFormState>().having((s) => s.isLoading, 'isLoading', true),
        isA<MoFormState>()
            .having((s) => s.isLoading, 'isLoading', false)
            .having(
              (s) => s.pendingProduceWizard?.resModel,
              'pending wizard',
              'mrp.production.backorder',
            )
            .having((s) => s.errorMessage, 'errorMessage', isEmpty),
      ],
    );

    blocTest<MoFormBloc, MoFormState>(
      'emits loading and error state when exception is thrown',
      build: () {
        when(
          () => mockMoFormService.initializeClient(),
        ).thenAnswer((_) async {});
        when(
          () => mockProductionService.markDone(any()),
        ).thenThrow(Exception("Network error"));

        return MoFormBloc(
          mockMoFormService,
          mockSettingsStorageService,
          productionService: mockProductionService,
        );
      },
      act: (bloc) => bloc.add(
        ProduceAllMo([
          {'id': 1},
        ]),
      ),
      expect: () => [
        isA<MoFormState>().having((s) => s.isLoading, 'isLoading', true),
        isA<MoFormState>()
            .having((s) => s.isLoading, 'isLoading', false)
            .having(
              (s) => s.errorMessage,
              'errorMessage',
              contains('Network error'),
            ),
      ],
      verify: (_) {
        verify(() => mockProductionService.markDone(1)).called(1);
      },
    );
  });

  group('Product line actions - ', () {
    /// Update product line ///

    blocTest<MoFormBloc, MoFormState>(
      'emit loading and success state when product line updated',
      build: () {
        when(
          () => mockMoFormService.initializeClient(),
        ).thenAnswer((_) async {});
        when(
          () => mockMoFormService.updateProductMove(
            any(),
            any(),
            any(),
            any(),
            any(),
          ),
        ).thenAnswer((_) async => true);
        when(
          () => mockMoFormService.loadProductMoves(any()),
        ).thenAnswer((_) async => []);
        return MoFormBloc(mockMoFormService, mockSettingsStorageService);
      },
      act: (bloc) => bloc.add(
        UpdateProductMove(
          productMoveId: 1,
          productId: 1,
          productName: 'demo',
          quantity: 1,
          toConsume: 1,
        ),
      ),
      expect: () => [
        isA<MoFormState>().having((s) => s.isLoading, 'isLoading', true),
        isA<MoFormState>()
            .having((s) => s.isLoading, 'isLoading', false)
            .having((s) => s.moveProducts, 'moveProducts', []),
      ],
      verify: (_) {
        verify(
          () => mockMoFormService.updateProductMove(
            any(),
            any(),
            any(),
            any(),
            any(),
          ),
        );
        verify(() => mockMoFormService.loadProductMoves(any()));
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'emit loading and error state when exception is thrown',
      build: () {
        when(
          () => mockMoFormService.initializeClient(),
        ).thenAnswer((_) async {});
        when(
          () => mockMoFormService.updateProductMove(
            any(),
            any(),
            any(),
            any(),
            any(),
          ),
        ).thenThrow(Exception('Network error'));

        return MoFormBloc(mockMoFormService, mockSettingsStorageService);
      },
      act: (bloc) => bloc.add(
        UpdateProductMove(
          productMoveId: 1,
          productId: 1,
          productName: 'demo',
          quantity: 1,
          toConsume: 1,
        ),
      ),
      expect: () => [
        isA<MoFormState>().having((s) => s.isLoading, 'isLoading', true),
        isA<MoFormState>()
            .having((s) => s.isLoading, 'isLoading', false)
            .having(
              (s) => s.errorMessage,
              'errorMessage',
              contains('Network error'),
            ),
      ],
      verify: (_) {
        verify(
          () => mockMoFormService.updateProductMove(
            any(),
            any(),
            any(),
            any(),
            any(),
          ),
        );
      },
    );

    /// Add product line ///

    blocTest<MoFormBloc, MoFormState>(
      'emit loading and success state when product line added',
      build: () {
        when(
          () => mockMoFormService.initializeClient(),
        ).thenAnswer((_) async {});
        when(
          () => mockMoFormService.addProductToLine(
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
          ),
        ).thenAnswer((_) async => 1);
        when(
          () => mockMoFormService.loadProductMoves(any()),
        ).thenAnswer((_) async => []);
        return MoFormBloc(mockMoFormService, mockSettingsStorageService);
      },
      act: (bloc) => bloc.add(
        AddProductToLine(
          moId: 1,
          productId: 1,
          productName: 'demo',
          toConsume: 1,
          quantity: 1,
          moProductId: 1,
        ),
      ),
      expect: () => [
        isA<MoFormState>().having((s) => s.isLoading, 'isLoading', true),
        isA<MoFormState>()
            .having((s) => s.isLoading, 'isLoading', false)
            .having((s) => s.moveProducts, 'moveProducts', []),
      ],
      verify: (_) {
        verify(
          () => mockMoFormService.addProductToLine(
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
          ),
        );
        verify(() => mockMoFormService.loadProductMoves(any()));
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'emit loading and error state when exception is thrown',
      build: () {
        when(
          () => mockMoFormService.initializeClient(),
        ).thenAnswer((_) async {});
        when(
          () => mockMoFormService.addProductToLine(
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
          ),
        ).thenThrow(Exception('Network error'));

        return MoFormBloc(mockMoFormService, mockSettingsStorageService);
      },
      act: (bloc) => bloc.add(
        AddProductToLine(
          moId: 1,
          productId: 1,
          productName: 'demo',
          toConsume: 1,
          quantity: 1,
          moProductId: 1,
        ),
      ),
      expect: () => [
        isA<MoFormState>().having((s) => s.isLoading, 'isLoading', true),
        isA<MoFormState>()
            .having((s) => s.isLoading, 'isLoading', false)
            .having(
              (s) => s.errorMessage,
              'errorMessage',
              contains('Network error'),
            ),
      ],
      verify: (_) {
        verify(
          () => mockMoFormService.addProductToLine(
            any(),
            any(),
            any(),
            any(),
            any(),
            any(),
          ),
        );
      },
    );

    /// Delete product line ///

    blocTest<MoFormBloc, MoFormState>(
      'emit loading and success state when product line deleted',
      build: () {
        when(
          () => mockMoFormService.initializeClient(),
        ).thenAnswer((_) async {});
        when(
          () => mockMoFormService.deleteProductMove(any()),
        ).thenAnswer((_) async => true);
        when(
          () => mockMoFormService.loadProductMoves(any()),
        ).thenAnswer((_) async => []);
        return MoFormBloc(mockMoFormService, mockSettingsStorageService);
      },
      act: (bloc) => bloc.add(DeleteProductMove(1)),
      expect: () => [
        isA<MoFormState>().having((s) => s.isLoading, 'isLoading', true),
        isA<MoFormState>()
            .having((s) => s.isLoading, 'isLoading', false)
            .having((s) => s.moveProducts, 'moveProducts', []),
      ],
      verify: (_) {
        verify(() => mockMoFormService.deleteProductMove(any()));
        verify(() => mockMoFormService.loadProductMoves(any()));
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'emit loading and error state when exception is thrown',
      build: () {
        when(
          () => mockMoFormService.initializeClient(),
        ).thenAnswer((_) async {});
        when(
          () => mockMoFormService.deleteProductMove(any()),
        ).thenThrow(Exception('Network error'));

        return MoFormBloc(mockMoFormService, mockSettingsStorageService);
      },
      act: (bloc) => bloc.add(DeleteProductMove(1)),
      expect: () => [
        isA<MoFormState>().having((s) => s.isLoading, 'isLoading', true),
        isA<MoFormState>()
            .having((s) => s.isLoading, 'isLoading', false)
            .having(
              (s) => s.errorMessage,
              'errorMessage',
              contains('Network error'),
            ),
      ],
      verify: (_) {
        verify(() => mockMoFormService.deleteProductMove(any()));
      },
    );
  });
}
