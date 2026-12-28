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
import 'package:mobo_manufacturing_app/MO/pages/MoForm/widgets/mo_form/dialogs/mo_quantity_dialog.dart';
import 'package:mobo_manufacturing_app/MO/services/mo_display.dart';
import 'package:mobo_manufacturing_app/shared/models/odoo_wizard_action.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockMoFormService extends Mock implements MoFormService {}

class _MockProductionService extends Mock implements MoProductionService {}

class _MockSettings extends Mock implements SettingsStorageService {}

/// Records every `call_kw` payload and answers from a table keyed by
/// `model.method`.
class _FakeOdoo {
  final calls = <Map<String, dynamic>>[];
  final handlers = <String, dynamic Function(Map<String, dynamic>)>{};

  Future<dynamic> call(Map<String, dynamic> payload) async {
    calls.add(payload);
    final key = '${payload['model']}.${payload['method']}';
    final handler = handlers[key];
    if (handler == null) throw StateError('Unexpected call: $key');
    return handler(payload);
  }

  void on(String key, dynamic Function(Map<String, dynamic>) handler) =>
      handlers[key] = handler;

  List<String> get methods => [
    for (final c in calls) '${c['model']}.${c['method']}',
  ];

  Map<String, dynamic> first(String key) =>
      calls.firstWhere((c) => '${c['model']}.${c['method']}' == key);
}

const _order = {
  'id': 1,
  'name': 'WH/MO/00008',
  'state': 'progress',
  'priority': '0',
};

void main() {
  late _MockMoFormService forms;
  late _MockProductionService production;
  late _MockSettings settings;

  MoFormBloc buildBloc() =>
      MoFormBloc(forms, settings, productionService: production);

  setUpAll(() {
    registerFallbackValue(<StockMove>[]);
  });

  setUp(() {
    forms = _MockMoFormService();
    production = _MockProductionService();
    settings = _MockSettings();
    SharedPreferences.setMockInitialValues({});

    when(() => settings.initialize()).thenAnswer((_) async {});
    when(() => settings.getBool(any())).thenReturn(null);
    when(() => forms.initializeClient()).thenAnswer((_) async {});
    when(() => forms.loadMo(any())).thenAnswer((_) async => [_order]);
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
    when(() => forms.loadProducts()).thenAnswer((_) async => <Product>[]);
    when(() => forms.loadLostReason()).thenAnswer((_) async => []);
    when(() => forms.loadMoStamp(any())).thenAnswer((_) async => 'A');
  });

  group('Opening the form', () {
    blocTest<MoFormBloc, MoFormState>(
      'shows the order before the product list, and reads no BoMs or users',
      build: buildBloc,
      act: (bloc) => bloc.add(const LoadMoFormData(1)),
      expect: () => [
        isA<MoFormState>().having((s) => s.isLoading, 'isLoading', true),
        // The form: the order is in, the products not yet.
        isA<MoFormState>()
            .having((s) => s.isLoading, 'isLoading', false)
            .having((s) => s.moItem, 'moItem', [_order]),
      ],
      verify: (_) {
        // Every BoM and every user, all fields, none of them shown.
        verifyNever(() => forms.loadBom());
        verifyNever(() => forms.loadUsers());
        verify(() => forms.loadProducts()).called(1);
      },
    );
  });

  group('Changes made elsewhere', () {
    blocTest<MoFormBloc, MoFormState>(
      'are re-read when the order changed on the server',
      build: () {
        // Changed in Odoo between the first check and the second.
        final stamps = ['A', 'B'];
        when(
          () => forms.loadMoStamp(1),
        ).thenAnswer((_) async => stamps.length > 1 ? stamps.removeAt(0) : 'B');
        when(() => forms.loadMo(1)).thenAnswer(
          (_) async => [
            {..._order, 'state': 'to_close'},
          ],
        );
        return buildBloc();
      },
      seed: () => const MoFormState(moItem: [_order]),
      act: (bloc) async {
        bloc.add(const SyncMoFormIfChanged(1)); // first look: A
        await Future<void>.delayed(const Duration(milliseconds: 10));
        bloc.add(const SyncMoFormIfChanged(1)); // B: re-read
      },
      wait: const Duration(milliseconds: 50),
      expect: () => [
        isA<MoFormState>().having(
          (s) => (s.moItem.first as Map)['state'],
          'state',
          'to_close',
        ),
      ],
    );

    blocTest<MoFormBloc, MoFormState>(
      'are not re-read while nothing changed',
      build: buildBloc,
      seed: () => const MoFormState(moItem: [_order]),
      act: (bloc) async {
        bloc.add(const SyncMoFormIfChanged(1));
        await Future<void>.delayed(const Duration(milliseconds: 10));
        bloc.add(const SyncMoFormIfChanged(1));
      },
      wait: const Duration(milliseconds: 50),
      expect: () => const <MoFormState>[],
      verify: (_) => verifyNever(() => forms.loadMo(any())),
    );

    blocTest<MoFormBloc, MoFormState>(
      'pull-to-refresh re-reads the order and says when it is done',
      build: buildBloc,
      seed: () => const MoFormState(
        moItem: [
          {'id': 1, 'state': 'confirmed'},
        ],
      ),
      act: (bloc) async {
        final done = Completer<void>();
        bloc.add(RefreshMoFormData(1, done: done));
        await done.future;
      },
      expect: () => [
        isA<MoFormState>().having((s) => s.moItem, 'moItem', [_order]),
      ],
    );
  });

  group('Priority star', () {
    blocTest<MoFormBloc, MoFormState>(
      'stars the order at once and writes it',
      build: () {
        when(() => forms.setPriority(1, true)).thenAnswer((_) async {});
        return buildBloc();
      },
      seed: () => const MoFormState(moItem: [_order]),
      act: (bloc) => bloc.add(const ToggleMoPriority(1)),
      expect: () => [
        isA<MoFormState>().having(
          (s) => (s.moItem.first as Map)['priority'],
          'priority',
          '1',
        ),
      ],
      verify: (_) => verify(() => forms.setPriority(1, true)).called(1),
    );

    blocTest<MoFormBloc, MoFormState>(
      'puts the star back when the write fails',
      build: () {
        when(
          () => forms.setPriority(1, false),
        ).thenThrow(Exception('Access denied'));
        return buildBloc();
      },
      seed: () => MoFormState(
        moItem: [
          {...Map<String, dynamic>.of(_order), 'priority': '1'},
        ],
      ),
      act: (bloc) => bloc.add(const ToggleMoPriority(1)),
      expect: () => [
        isA<MoFormState>().having(
          (s) => (s.moItem.first as Map)['priority'],
          'unstarred',
          '0',
        ),
        isA<MoFormState>()
            .having((s) => (s.moItem.first as Map)['priority'], 'back', '1')
            .having((s) => s.errorMessage, 'error', contains('Access denied')),
      ],
    );
  });

  group('Produce a part of the order', () {
    const backorder = OdooWizardAction(
      resModel: 'mrp.production.backorder',
      context: {
        'default_mrp_production_ids': [1],
      },
    );

    blocTest<MoFormBloc, MoFormState>(
      "opens Odoo's backorder question",
      build: () {
        when(
          () => production.produceQuantity(1, 2),
        ).thenAnswer((_) async => const ProduceWizard(backorder));
        return buildBloc();
      },
      seed: () => const MoFormState(moItem: [_order]),
      act: (bloc) => bloc.add(const ProduceQuantityMo(1, 2)),
      expect: () => [
        isA<MoFormState>().having((s) => s.isLoading, 'isLoading', true),
        isA<MoFormState>()
            .having((s) => s.isLoading, 'isLoading', false)
            .having((s) => s.pendingProduceWizard, 'wizard', backorder),
      ],
    );
  });

  group('MoProductionService.produceQuantity', () {
    test(
      'sets the quantity, lets the components follow, then produces',
      () async {
        final odoo = _FakeOdoo()
          ..on('mrp.production.write', (_) => true)
          ..on('mrp.production.set_qty_producing', (_) => null)
          ..on(
            'mrp.production.button_mark_done',
            (_) => {
              'type': 'ir.actions.act_window',
              'res_model': 'mrp.production.backorder',
              'target': 'new',
              'context': {
                'default_mrp_production_ids': [1],
              },
            },
          );
        final service = MoProductionService(
          call: odoo.call,
          serverMajor: () async => 18,
        );

        final outcome = await service.produceQuantity(1, 2);

        expect(odoo.methods, [
          'mrp.production.write',
          'mrp.production.set_qty_producing',
          'mrp.production.button_mark_done',
        ]);
        expect((odoo.first('mrp.production.write')['args'] as List)[1], {
          'qty_producing': 2.0,
        });
        expect(outcome, isA<ProduceWizard>());
      },
    );
  });

  group('MoFormService', () {
    late _FakeOdoo odoo;

    MoFormService serviceFor(int major) => MoFormService(
      call: odoo.call,
      serverMajor: () async => major,
      hasField: (model, field) async =>
          major >= 20 && '$model.$field' == 'mrp.production.uom_id',
    );

    setUp(() => odoo = _FakeOdoo());

    test("a link's orders are the ones Odoo's own button points at", () async {
      odoo
        ..on(
          'mrp.production.action_view_mrp_production_backorders',
          (_) => {
            'res_model': 'mrp.production',
            'domain': [
              [
                'id',
                'in',
                [7, 8],
              ],
            ],
          },
        )
        ..on(
          'mrp.production.search_read',
          (_) => [
            {'id': 7, 'name': 'WH/MO/00017-001'},
            {'id': 8, 'name': 'WH/MO/00017-002'},
          ],
        );

      final orders = await serviceFor(
        18,
      ).loadRelatedOrders(17, 'action_view_mrp_production_backorders');

      expect(orders.map((o) => o['id']), [7, 8]);
      final read = odoo.first('mrp.production.search_read');
      expect(read['args'], [
        [
          [
            'id',
            'in',
            [7, 8],
          ],
        ],
      ]);
      expect((read['kwargs'] as Map)['fields'], contains('product_uom_id'));
    });

    test('Odoo 20 reads the unit as uom_id', () async {
      odoo
        ..on(
          'mrp.production.action_view_mrp_production_sources',
          (_) => {'res_model': 'mrp.production', 'res_id': 3},
        )
        ..on('mrp.production.search_read', (_) => []);

      await serviceFor(
        20,
      ).loadRelatedOrders(4, 'action_view_mrp_production_sources');

      final read = odoo.first('mrp.production.search_read');
      expect(read['args'], [
        [
          ['id', '=', 3],
        ],
      ]);
      expect((read['kwargs'] as Map)['fields'], contains('uom_id'));
      expect(
        (read['kwargs'] as Map)['fields'],
        isNot(contains('product_uom_id')),
      );
    });

    test('the fingerprint covers the order and its component lines', () async {
      odoo
        ..on(
          'mrp.production.search_read',
          (_) => [
            {'id': 1, 'write_date': '2026-12-02 10:00:00'},
          ],
        )
        ..on(
          'stock.move.search_read',
          (_) => [
            {'id': 5, 'write_date': '2026-12-02 10:01:00'},
          ],
        );

      final first = await serviceFor(18).loadMoStamp(1);
      odoo.on(
        'stock.move.search_read',
        (_) => [
          {'id': 5, 'write_date': '2026-12-02 10:05:00'},
        ],
      );
      final second = await serviceFor(18).loadMoStamp(1);

      expect(first, isNotNull);
      expect(second, isNot(first));
    });

    test('the star is the priority field', () async {
      odoo.on('mrp.production.write', (_) => true);
      await serviceFor(18).setPriority(1, true);
      expect(odoo.first('mrp.production.write')['args'], [
        [1],
        {'priority': '1'},
      ]);
    });
  });

  group('Component Status', () {
    test('is not shown on a done order (Odoo has none for it)', () {
      expect(
        moComponentStatus({'state': 'done', 'components_availability': false}),
        isNull,
      );
      expect(
        moComponentStatus({
          'state': 'draft',
          'components_availability': 'Available',
        }),
        isNull,
      );
    });

    test("shows Odoo's own text, e.g. the date a child MO is due", () {
      final status = moComponentStatus({
        'state': 'confirmed',
        'components_availability': 'Exp 12/03/2026',
        'components_availability_state': 'expected',
        'reservation_state': 'confirmed',
      });
      expect(status?.text, 'Exp 12/03/2026');
      expect(status?.tone, MoAvailabilityTone.warning);
    });

    test('colours as Odoo does', () {
      MoAvailabilityTone? tone(String state, {String reservation = ''}) =>
          moComponentStatus({
            'state': 'progress',
            'components_availability': 'x',
            'components_availability_state': state,
            'reservation_state': reservation,
          })?.tone;

      expect(tone('available'), MoAvailabilityTone.success);
      expect(tone('unavailable'), MoAvailabilityTone.danger);
      expect(tone('late'), MoAvailabilityTone.danger);
      expect(tone('late', reservation: 'assigned'), MoAvailabilityTone.success);
    });
  });

  group('Links on the form', () {
    test('only those Odoo shows, with their counts', () {
      final links = moRelatedLinks({
        'mrp_production_child_count': 2,
        'mrp_production_source_count': 1,
        'mrp_production_backorder_count': 1, // the order alone
        'unbuild_count': 1,
        'scrap_count': 0,
      });
      expect(links.map((l) => '${l.label} ${l.count}'), [
        'Child MO 2',
        'Source MO 1',
        'Unbuilds 1',
      ]);
      expect(links.first.method, 'action_view_mrp_production_childs');
    });

    test('Backorders once the order was split', () {
      final links = moRelatedLinks({'mrp_production_backorder_count': 3});
      expect(links.single.key, 'backorders');
      expect(links.single.method, 'action_view_mrp_production_backorders');
    });

    test('Odoo 20 counts and opens every level of child orders', () {
      final links = moRelatedLinks({
        'mrp_production_child_count': 1,
        'mrp_production_all_child_count': 2,
      });
      expect(links.single.count, 2);
      expect(links.single.method, 'action_view_mrp_production_all_childs');
    });

    test('Source and the quantity left', () {
      expect(moSource({'origin': ' WH/MO/00003 '}), 'WH/MO/00003');
      expect(moSource({'origin': false}), '');
      expect(moRemainingQuantity({'product_qty': 5.0, 'qty_produced': 2.0}), 3);
      expect(moRemainingQuantity({'product_qty': 1.0, 'qty_produced': 2.0}), 0);
    });
  });

  group('Quantity dialog', () {
    test('takes a positive quantity, up to the limit', () {
      expect(MoQuantityDialog.validate('2'), isNull);
      expect(MoQuantityDialog.validate('1,5'), isNull);
      expect(MoQuantityDialog.validate(''), isNotNull);
      expect(MoQuantityDialog.validate('0'), isNotNull);
      expect(MoQuantityDialog.validate('6', max: 5), isNotNull);
      expect(MoQuantityDialog.validate('5', max: 5), isNull);
    });
  });
}
