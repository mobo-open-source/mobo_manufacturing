import 'package:flutter_test/flutter_test.dart';
import 'package:mobo_manufacturing_app/Scrap/model/scrap.dart';
import 'package:mobo_manufacturing_app/Scrap/service/scrap_service.dart';
import 'package:mobo_manufacturing_app/shared/models/scrap_result.dart';
import 'package:mocktail/mocktail.dart';

class MockScrapService extends Mock implements ScrapService {}

class FakeScrapWarning extends Fake implements InsufficientScrapWarning {}

void main() {
  late MockScrapService mockScrapService;

  setUpAll(() {
    registerFallbackValue(FakeScrapWarning());
  });

  setUp(() {
    mockScrapService = MockScrapService();
  });

  group("Scrap Actions - ", () {
    test('Should succeed when scrap update is successful.', () async {
      when(() => mockScrapService.initializeClient()).thenAnswer((_) async {});
      when(
        () => mockScrapService.updateScrap(any(), any()),
      ).thenAnswer((_) async => const ScrapResult.success());

      final result = await mockScrapService.updateScrap(1, {
        'product_id': 1,
        'production_id': 1,
        'origin': 'demo',
        'date_done': DateTime.now().toString(),
        'company_id': 1,
        'scrap_qty': 1,
        'lot_id': 5,
      });

      expect(result.success, true);
      expect(result.error, isNull);
    });

    test('Should carry the server message when scrap update fails.', () async {
      when(() => mockScrapService.initializeClient()).thenAnswer((_) async {});
      when(() => mockScrapService.updateScrap(any(), any())).thenAnswer(
        (_) async => const ScrapResult.failure(
          'You need to supply a Lot/Serial Number.',
        ),
      );

      final result = await mockScrapService.updateScrap(1, {'scrap_qty': 1});

      expect(result.success, false);
      expect(result.isError, true);
      expect(result.error, 'You need to supply a Lot/Serial Number.');
    });

    test('Should propagate when server returns error response.', () async {
      when(() => mockScrapService.initializeClient()).thenAnswer((_) async {});
      when(
        () => mockScrapService.updateScrap(any(), any()),
      ).thenThrow(Exception("Internal Server Error"));

      expect(
        () => mockScrapService.updateScrap(1, {'scrap_qty': 1}),
        throwsException,
      );
    });
  });

  group("Validate Scrap - ", () {
    test('Should succeed when scrap validation is successful.', () async {
      when(() => mockScrapService.initializeClient()).thenAnswer((_) async {});
      when(
        () => mockScrapService.validateScrap(any()),
      ).thenAnswer((_) async => const ScrapResult.success());

      final result = await mockScrapService.validateScrap(1);

      expect(result.success, true);
    });

    test('Should report the reason when scrap validation fails.', () async {
      when(() => mockScrapService.initializeClient()).thenAnswer((_) async {});
      when(() => mockScrapService.validateScrap(any())).thenAnswer(
        (_) async => const ScrapResult.failure(
          'You can only enter positive quantities.',
        ),
      );

      final result = await mockScrapService.validateScrap(1);

      expect(result.success, false);
      expect(result.error, 'You can only enter positive quantities.');
    });

    test('Should ask for confirmation on insufficient quantity.', () async {
      const warning = InsufficientScrapWarning(
        scrapId: 1,
        productId: 2,
        locationId: 3,
        quantity: 4,
        uomName: 'Units',
      );
      when(() => mockScrapService.initializeClient()).thenAnswer((_) async {});
      when(
        () => mockScrapService.validateScrap(any()),
      ).thenAnswer((_) async => const ScrapResult.insufficientQty(warning));

      final result = await mockScrapService.validateScrap(1);

      expect(result.success, false);
      // Not an error — the caller has to show a confirmation dialog instead.
      expect(result.isError, false);
      expect(result.warning, warning);
    });

    test('Should propagate when server returns error response', () async {
      when(() => mockScrapService.initializeClient()).thenAnswer((_) async {});
      when(
        () => mockScrapService.validateScrap(any()),
      ).thenThrow(Exception("Internal Server Error"));

      expect(() => mockScrapService.validateScrap(1), throwsException);
    });
  });

  group("Confirm Scrap - ", () {
    const warning = InsufficientScrapWarning(
      scrapId: 1,
      productId: 1,
      locationId: 1,
      quantity: 1,
      uomName: 'demo',
    );

    test('Should succeed when scrap confirmation is successful.', () async {
      when(() => mockScrapService.initializeClient()).thenAnswer((_) async {});
      when(
        () => mockScrapService.confirmScrap(any()),
      ).thenAnswer((_) async => const ScrapResult.success());

      final result = await mockScrapService.confirmScrap(warning);

      expect(result.success, true);
    });

    test('Should report the reason when scrap confirmation fails', () async {
      when(() => mockScrapService.initializeClient()).thenAnswer((_) async {});
      when(() => mockScrapService.confirmScrap(any())).thenAnswer(
        (_) async => const ScrapResult.failure('Could not confirm the scrap.'),
      );

      final result = await mockScrapService.confirmScrap(warning);

      expect(result.success, false);
      expect(result.error, 'Could not confirm the scrap.');
    });

    test('Should propagate when server returns error response', () async {
      when(() => mockScrapService.initializeClient()).thenAnswer((_) async {});
      when(
        () => mockScrapService.confirmScrap(any()),
      ).thenThrow(Exception("Internal Server Error"));

      expect(() => mockScrapService.confirmScrap(warning), throwsException);
    });
  });

  group("ScrapItem parsing - ", () {
    test('Reads lot and tracking from an Odoo record', () {
      final item = ScrapItem.fromJson({
        'id': 9,
        'name': 'SP/00009',
        'scrap_qty': 2.5,
        'state': 'draft',
        'product_id': [4, 'Steel Sheet'],
        'lot_id': [11, 'LOT-0001'],
        'tracking': 'lot',
        'date_done': false,
        'production_id': false,
        'company_id': [1, 'My Company'],
        'origin': false,
        'should_replenish': false,
      });

      expect(item.product, 'Steel Sheet');
      expect(item.productId, 4);
      expect(item.lot, 'LOT-0001');
      expect(item.lotId, 11);
      expect(item.tracking, 'lot');
      expect(item.isTracked, true);
      expect(item.isSerialTracked, false);
      // Fractional quantities must survive parsing.
      expect(item.quantity, 2.5);
      expect(item.quantityLabel, '2.5');
      expect(item.date, '');
      expect(item.manufacturingOrder, '');
    });

    test('Treats an untracked product as having no lot', () {
      final item = ScrapItem.fromJson({
        'id': 10,
        'name': 'SP/00010',
        'scrap_qty': 3,
        'state': 'done',
        'product_id': [4, 'Bolt'],
        'lot_id': false,
        'tracking': 'none',
        'company_id': false,
        'date_done': '2026-07-28 09:00:00',
        'production_id': false,
        'origin': false,
        'should_replenish': false,
      });

      expect(item.lot, '');
      expect(item.lotId, isNull);
      expect(item.isTracked, false);
      expect(item.company, '');
      expect(item.quantityLabel, '3');
      expect(item.date, '2026-07-28 09:00:00');
    });
  });
}
