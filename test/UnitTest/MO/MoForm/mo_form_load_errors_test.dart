import 'dart:async';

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
import 'package:mobo_manufacturing_app/MO/pages/MoForm/service/mo_form_service.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/service/mo_production_service.dart';
import 'package:mocktail/mocktail.dart';

class _MockForms extends Mock implements MoFormService {}

class _MockProduction extends Mock implements MoProductionService {}

class _MockSettings extends Mock implements SettingsStorageService {}

const _order = {'id': 1, 'name': 'WH/MO/00008', 'state': 'progress'};

StockMove _bolt({bool picked = false}) =>
    StockMove(id: 5, productId: const [2, 'Bolt'], picked: picked);

MoWorkOrder _workOrder() => MoWorkOrder.fromJson({
  'id': 7,
  'name': 'Cutting',
  'state': 'progress',
  'workcenter_id': [3, 'Assembly'],
  'duration': 0.0,
  'duration_expected': 30.0,
});

void main() {
  late _MockForms forms;
  late _MockProduction production;
  late _MockSettings settings;

  MoFormBloc buildBloc() =>
      MoFormBloc(forms, settings, productionService: production);

  setUpAll(() => registerFallbackValue(<StockMove>[]));

  setUp(() {
    forms = _MockForms();
    production = _MockProduction();
    settings = _MockSettings();
    when(() => settings.initialize()).thenAnswer((_) async {});
    when(() => settings.getBool(any())).thenReturn(null);
    when(() => forms.initializeClient()).thenAnswer((_) async {});
    when(() => forms.loadMo(any())).thenAnswer((_) async => [_order]);
    when(
      () => forms.loadProductMoves(any()),
    ).thenAnswer((_) async => [_bolt()]);
    when(
      () => forms.loadWorkOrders(any()),
    ).thenAnswer((_) async => [_workOrder()]);
    when(() => forms.loadStockScrap(any())).thenAnswer(
      (_) async => [
        {'id': 1, 'name': 'SP/1'},
      ],
    );
    when(() => forms.loadUnbuildOrders(any())).thenAnswer(
      (_) async => [
        {'id': 1, 'name': 'UB/1'},
      ],
    );
    when(
      () => forms.loadProductScrap(any(), any()),
    ).thenAnswer((_) async => [Product(id: 2, name: 'Bolt')]);
    when(
      () => forms.loadProducts(),
    ).thenAnswer((_) async => [Product(id: 2, name: 'Bolt')]);
    when(() => forms.loadLostReason()).thenAnswer((_) async => []);
    when(() => forms.loadMoStamp(any())).thenAnswer((_) async => 'A');
  });

  MoFormState loaded() => MoFormState(
    moItem: const [_order],
    moveProducts: [_bolt()],
    workOrders: [_workOrder()],
  );

  group('Opening the order', () {
    /// One section fails; the others are there, and only it has an error.
    void onlyFails(
      MoFormSection section,
      void Function() fail,
      List<dynamic> Function(MoFormState) list,
    ) {
      blocTest<MoFormBloc, MoFormState>(
        '${section.name} cannot be loaded: the others are shown',
        build: () {
          fail();
          return buildBloc();
        },
        act: (bloc) => bloc.add(const LoadMoFormData(1)),
        verify: (bloc) {
          final state = bloc.state;
          expect(state.isLoading, isFalse);
          expect(state.errorMessage, isEmpty);
          expect(state.loadErrors, {section: 'offline'});
          expect(list(state), isEmpty);
          final others = [
            state.moItem,
            state.moveProducts,
            state.workOrders,
            state.scrapProduct,
            state.unbuildOrders,
          ].where((other) => !identical(other, list(state)));
          expect(others, hasLength(4));
          expect(others.every((other) => other.isNotEmpty), isTrue);
        },
      );
    }

    onlyFails(
      MoFormSection.workOrders,
      () => when(
        () => forms.loadWorkOrders(any()),
      ).thenThrow(Exception('offline')),
      (s) => s.workOrders,
    );
    onlyFails(
      MoFormSection.scraps,
      () => when(
        () => forms.loadStockScrap(any()),
      ).thenThrow(Exception('offline')),
      (s) => s.scrapProduct,
    );
    onlyFails(
      MoFormSection.unbuilds,
      () => when(
        () => forms.loadUnbuildOrders(any()),
      ).thenThrow(Exception('offline')),
      (s) => s.unbuildOrders,
    );

    blocTest<MoFormBloc, MoFormState>(
      'without the components, what can be scrapped is not known either',
      build: () {
        when(
          () => forms.loadProductMoves(any()),
        ).thenThrow(Exception('offline'));
        return buildBloc();
      },
      act: (bloc) => bloc.add(const LoadMoFormData(1)),
      verify: (bloc) {
        expect(bloc.state.loadErrors, {
          MoFormSection.components: 'offline',
          MoFormSection.scrapProducts: 'offline',
        });
        expect(bloc.state.workOrders, isNotEmpty);
        verifyNever(() => forms.loadProductScrap(any(), any()));
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'the order itself cannot be loaded: nothing else is waited for',
      build: () {
        when(() => forms.loadMo(any())).thenThrow(Exception('offline'));
        return buildBloc();
      },
      act: (bloc) => bloc.add(const LoadMoFormData(1)),
      verify: (bloc) {
        expect(bloc.state.isLoading, isFalse);
        expect(bloc.state.loadErrors, {MoFormSection.order: 'offline'});
        verifyNever(() => forms.loadProductMoves(any()));
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'no session: the page says so instead of showing an empty form',
      build: () {
        when(
          () => forms.initializeClient(),
        ).thenThrow(Exception('No active session'));
        return buildBloc();
      },
      act: (bloc) => bloc.add(const LoadMoFormData(1)),
      verify: (bloc) {
        expect(bloc.state.isLoading, isFalse);
        expect(bloc.state.loadErrors, {
          MoFormSection.order: 'No active session',
        });
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'loading again clears the error once it works',
      build: buildBloc,
      seed: () => const MoFormState(
        moItem: [_order],
        loadErrors: {MoFormSection.components: 'offline'},
      ),
      act: (bloc) => bloc.add(const LoadMoFormData(1)),
      verify: (bloc) {
        expect(bloc.state.loadErrors, isEmpty);
        expect(bloc.state.moveProducts, hasLength(1));
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'an order with no components has no error',
      build: () {
        when(
          () => forms.loadProductMoves(any()),
        ).thenAnswer((_) async => <StockMove>[]);
        return buildBloc();
      },
      act: (bloc) => bloc.add(const LoadMoFormData(1)),
      verify: (bloc) {
        expect(bloc.state.moveProducts, isEmpty);
        expect(bloc.state.loadErrors, isEmpty);
      },
    );
  });

  group('A refresh that fails', () {
    void allFail() {
      when(() => forms.loadProductMoves(any())).thenThrow(Exception('offline'));
      when(() => forms.loadWorkOrders(any())).thenThrow(Exception('offline'));
    }

    blocTest<MoFormBloc, MoFormState>(
      'keeps the lists on screen and marks them',
      build: () {
        allFail();
        return buildBloc();
      },
      seed: loaded,
      act: (bloc) async {
        final done = Completer<void>();
        bloc.add(RefreshMoFormData(1, done: done));
        await done.future;
      },
      verify: (bloc) {
        expect(bloc.state.moveProducts, hasLength(1));
        expect(bloc.state.workOrders, hasLength(1));
        expect(
          bloc.state.loadErrors.keys,
          containsAll([MoFormSection.components, MoFormSection.workOrders]),
        );
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'does not forget what already was wrong when the order fails too',
      build: () {
        when(() => forms.loadMo(any())).thenThrow(Exception('offline'));
        return buildBloc();
      },
      seed: () => const MoFormState(
        moItem: [_order],
        loadErrors: {MoFormSection.components: 'offline'},
      ),
      act: (bloc) => bloc.add(const RefreshMoFormData(1)),
      verify: (bloc) {
        expect(bloc.state.moItem, [_order]);
        expect(
          bloc.state.loadErrors.keys,
          unorderedEquals([MoFormSection.order, MoFormSection.components]),
        );
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'does not make an action that went through look failed',
      build: () {
        when(() => forms.deleteProductMove(any())).thenAnswer((_) async {});
        when(() => forms.loadMo(any())).thenThrow(Exception('offline'));
        return buildBloc();
      },
      seed: loaded,
      act: (bloc) async {
        expect(
          await bloc.addAndWaitForError(const DeleteProductMove(5)),
          isNull,
        );
      },
      verify: (bloc) {
        expect(bloc.state.errorMessage, isEmpty);
        expect(bloc.state.loadErrors, contains(MoFormSection.order));
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'after Produce All does not claim the order is still open',
      build: () {
        when(
          () => production.markDone(1),
        ).thenAnswer((_) async => const ProduceDone());
        when(() => forms.loadMo(any())).thenThrow(Exception('offline'));
        return buildBloc();
      },
      seed: loaded,
      act: (bloc) => bloc.add(const ProduceAllMo([_order])),
      verify: (bloc) {
        expect(
          bloc.state.errorMessage,
          'Could not refresh the manufacturing order. offline',
        );
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      'in the background is tried again at the next check',
      build: () {
        final stamps = ['A', 'B', 'B'];
        when(
          () => forms.loadMoStamp(1),
        ).thenAnswer((_) async => stamps.removeAt(0));
        var reads = 0;
        when(() => forms.loadMo(1)).thenAnswer((_) async {
          if (reads++ == 0) throw Exception('offline');
          return [
            {..._order, 'state': 'to_close'},
          ];
        });
        return buildBloc();
      },
      seed: loaded,
      act: (bloc) async {
        for (var i = 0; i < 3; i++) {
          bloc.add(const SyncMoFormIfChanged(1));
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      },
      verify: (bloc) =>
          expect((bloc.state.moItem.first as Map)['state'], 'to_close'),
    );
  });

  group('A component change Odoo refuses', () {
    const reason = 'Please cancel the Manufacture Order first.';

    void refuses(String name, MoFormEvent event, void Function() refuse) {
      blocTest<MoFormBloc, MoFormState>(
        '$name gives the reason, keeps the lines and reloads nothing',
        build: () {
          refuse();
          return buildBloc();
        },
        seed: loaded,
        act: (bloc) async =>
            expect(await bloc.addAndWaitForError(event), reason),
        verify: (bloc) {
          expect(bloc.state.errorMessage, reason);
          expect(bloc.state.isLoading, isFalse);
          expect(bloc.state.moveProducts.single.id, 5);
          expect(bloc.state.moveProducts.single.picked, isFalse);
          verifyNever(() => forms.loadMo(any()));
        },
      );
    }

    refuses(
      'add',
      const AddProductToLine(
        moId: 1,
        productId: 2,
        productName: 'Bolt',
        toConsume: 1,
        quantity: 0,
        moProductId: 9,
      ),
      () => when(
        () => forms.addProductToLine(any(), any(), any(), any(), any(), any()),
      ).thenThrow(Exception(reason)),
    );
    refuses(
      'delete',
      const DeleteProductMove(5),
      () => when(
        () => forms.deleteProductMove(any()),
      ).thenThrow(Exception(reason)),
    );
    refuses(
      'consume',
      const UpdateConsume(5, true),
      () => when(
        () => forms.updateConsume(any(), any()),
      ).thenThrow(Exception(reason)),
    );
  });

  test('a bloc that is closed answers instead of throwing', () async {
    final bloc = buildBloc();
    await bloc.close();
    expect(
      await bloc.addAndWaitForError(const DeleteProductMove(5)),
      isNotNull,
    );
  });
}
