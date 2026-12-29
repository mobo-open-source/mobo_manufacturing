import 'package:bloc_test/bloc_test.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoList/bloc/create_mo_bloc.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoList/bloc/create_mo_event.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoList/bloc/create_mo_state.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoList/service/mo_list_service.dart';
import 'package:mocktail/mocktail.dart';
import 'package:odoo_rpc/odoo_rpc.dart';

class MockMoListService extends Mock implements MoListService {}

void main() {
  late MockMoListService mockMoListService;

  setUp(() {
    mockMoListService = MockMoListService();
  });

  group('CreateMOBloC - Manufacturing Order creation', () {
    blocTest<CreateMOBloC, CreateMOState>(
      'emits loading and success state when manufacturing order is created',
      build: () {
        when(
          () => mockMoListService.initializeClient(),
        ).thenAnswer((_) async {});
        when(
          () => mockMoListService.createNewManufacturingOrder(any()),
        ).thenAnswer((_) async => true);

        return CreateMOBloC(mockMoListService);
      },
      act: (bloc) => bloc.add(
        CreateManufacturingOrder({
          'moCreate': {
            'product_id': 1,
            'product_qty': 1,
            'bom_id': 1,
            'user_id': 1,
            'date_start': DateTime.now(),
            'date_finished': DateTime.now(),
          },
          'productData': {'product_id': 1, 'product_uom_qty': 1},
          'workOrderData': {
            'name': 'demo',
            'workcenter_id': 1,
            'duration_expected': 2,
            'product_uom_id': 1,
          },
        }),
      ),
      expect: () => [
        isA<CreateMOState>().having((s) => s.isLoading, 'loading', true),
        isA<CreateMOState>()
            .having((s) => s.isLoading, 'loading', false)
            .having((s) => s.isSuccess, 'success', true),
      ],
      verify: (_) {
        verify(
          () => mockMoListService.createNewManufacturingOrder(any()),
        ).called(1);
      },
    );

    blocTest<CreateMOBloC, CreateMOState>(
      'emits validation error when product_id is not set',
      build: () {
        when(
          () => mockMoListService.initializeClient(),
        ).thenAnswer((_) async {});
        return CreateMOBloC(mockMoListService);
      },
      act: (bloc) => bloc.add(
        CreateManufacturingOrder({
          'moCreate': {'product_qty': 1, 'bom_id': 1, 'user_id': 1},
          'productData': {'product_uom_qty': 1},
          'workOrderData': {
            'name': 'demo',
            'workcenter_id': 1,
            'duration_expected': 2,
            'product_uom_id': 1,
          },
        }),
      ),
      expect: () => [
        isA<CreateMOState>().having((s) => s.isLoading, 'loading', true),
        isA<CreateMOState>()
            .having((s) => s.isLoading, 'loading', false)
            .having(
              (s) => s.errorMessage,
              'validation error',
              'Product is required',
            ),
      ],
      verify: (_) {
        verifyNever(() => mockMoListService.createNewManufacturingOrder(any()));
      },
    );

    blocTest<CreateMOBloC, CreateMOState>(
      'emits loading and error state when manufacturing order creation is failed',
      build: () {
        when(
          () => mockMoListService.initializeClient(),
        ).thenAnswer((_) async {});
        when(
          () => mockMoListService.createNewManufacturingOrder(any()),
        ).thenAnswer((_) async => false);

        return CreateMOBloC(mockMoListService);
      },
      act: (bloc) => bloc.add(
        CreateManufacturingOrder({
          'moCreate': {
            'product_id': 1,
            'product_qty': 1,
            'bom_id': 1,
            'user_id': 1,
            'date_start': DateTime.now(),
            'date_finished': DateTime.now(),
          },
          'productData': {'product_id': 1, 'product_uom_qty': 1},
          'workOrderData': {
            'name': 'demo',
            'workcenter_id': 1,
            'duration_expected': 2,
            'product_uom_id': 1,
          },
        }),
      ),
      expect: () => [
        isA<CreateMOState>().having((s) => s.isLoading, 'loading', true),
        isA<CreateMOState>()
            .having((s) => s.isLoading, 'loading', false)
            .having(
              (s) => s.errorMessage,
              'error',
              'Failed to create Manufacturing Order',
            ),
      ],
    );

    blocTest<CreateMOBloC, CreateMOState>(
      'emits loading and error state when createNewManufacturingOrder throws',
      build: () {
        when(
          () => mockMoListService.createNewManufacturingOrder(any()),
        ).thenThrow(Exception('Quantity must be positive'));
        return CreateMOBloC(mockMoListService);
      },
      act: (bloc) => bloc.add(
        CreateManufacturingOrder({
          'moCreate': {
            'product_id': 1,
            'product_qty': 1,
            'bom_id': 1,
            'user_id': 1,
            'date_start': DateTime.now(),
            'date_finished': DateTime.now(),
          },
          'productData': {'product_id': 1, 'product_uom_qty': 1},
          'workOrderData': {
            'name': 'demo',
            'workcenter_id': 1,
            'duration_expected': 2,
            'product_uom_id': 1,
          },
        }),
      ),
      expect: () => [
        isA<CreateMOState>().having((s) => s.isLoading, 'loading', true),
        isA<CreateMOState>()
            .having((s) => s.isLoading, 'loading', false)
            // Only the message — no "Exception:" class name, no label around it.
            .having(
              (s) => s.errorMessage,
              'error',
              'Quantity must be positive',
            ),
      ],
    );
    OdooException odooError(String name, String message) => OdooException({
      'code': 200,
      'message': 'Odoo Server Error',
      'data': {
        'name': name,
        'message': message,
        'arguments': [message],
      },
    });

    final order = {
      'moCreate': {
        'product_id': 1,
        'product_qty': 1,
        'bom_id': 1,
        'user_id': 1,
      },
      'productData': <Map<String, dynamic>>[],
      'workOrderData': <Map<String, dynamic>>[],
    };

    // Whatever Odoo refuses an order for reaches the screen exactly as Odoo
    // wrote it — not "Failed to create", and not reworded.
    const accessError =
        'Sorry, you are not allowed to create this document. Only users with '
        'the following access level are currently allowed to do that:\n'
        '- Manufacturing/Administrator\n'
        '(Document model: mrp.production)\n'
        '(Operation: create, User: 2)';
    const constraintError =
        'The operation cannot be completed:\n'
        '- Create/update: a mandatory field is not set.\n'
        '- Delete: another model requires the record being deleted. If '
        'possible, archive it instead.\n'
        'Model: Manufacturing Order (mrp.production), Field: product_id '
        '(Product)';

    final reasons = {
      'what Odoo said, as it was written': (
        odooError(
          'odoo.exceptions.UserError',
          'You cannot produce more than the quantity to produce.',
        ),
        'You cannot produce more than the quantity to produce.',
      ),
      'a missing required field, in Odoo\'s own words': (
        odooError('odoo.exceptions.ValidationError', constraintError),
        constraintError,
      ),
      'a refusal for access rights, in full': (
        odooError('odoo.exceptions.AccessError', accessError),
        accessError,
      ),
      'a message with no capital or full stop, unchanged': (
        odooError('odoo.exceptions.UserError', 'please define a bom first'),
        'please define a bom first',
      ),
    };

    for (final entry in reasons.entries) {
      blocTest<CreateMOBloC, CreateMOState>(
        'shows ${entry.key} when Odoo rejects the order',
        build: () {
          when(
            () => mockMoListService.createNewManufacturingOrder(any()),
          ).thenThrow(entry.value.$1);
          return CreateMOBloC(mockMoListService);
        },
        act: (bloc) => bloc.add(CreateManufacturingOrder(order)),
        verify: (bloc) {
          expect(bloc.state.isLoading, isFalse);
          expect(bloc.state.errorMessage, entry.value.$2);
        },
      );
    }

    blocTest<CreateMOBloC, CreateMOState>(
      'never shows the raw error text',
      build: () {
        when(
          () => mockMoListService.createNewManufacturingOrder(any()),
        ).thenThrow(OdooException('Cannot create the order.\n}]'));
        return CreateMOBloC(mockMoListService);
      },
      act: (bloc) => bloc.add(CreateManufacturingOrder(order)),
      verify: (bloc) {
        expect(bloc.state.errorMessage, 'Cannot create the order.');
      },
    );
  });
}
