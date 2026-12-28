import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/bom.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/product.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/user_model.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/models/work_center.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoForm/service/mo_form_service.dart';
import 'package:mobo_manufacturing_app/MO/pages/MoList/service/hive/models.dart';
import 'package:mobo_manufacturing_app/service/offline_lists.dart';
import 'package:mocktail/mocktail.dart';

class _MockService extends Mock implements MoFormService {}

/// The offline lists belong to one account: what was still loading for it when
/// it was signed out must not be stored for the next one.
void main() {
  late Directory hiveDir;

  setUpAll(() async {
    hiveDir = await Directory.systemTemp.createTemp('offline_lists_');
    Hive.init(hiveDir.path);
    Hive.registerAdapter(HiveProductAdapter());
    Hive.registerAdapter(HiveWorkCenterAdapter());
    Hive.registerAdapter(HiveBomAdapter());
    Hive.registerAdapter(HiveUserModelAdapter());
  });

  tearDownAll(() async {
    await Hive.close();
    await hiveDir.delete(recursive: true);
  });

  setUp(OfflineLists.clear);

  /// A server whose rows all carry [owner]'s name.
  _MockService serverOf(String owner, {Future<List<Product>>? products}) {
    final service = _MockService();
    when(service.initializeClient).thenAnswer((_) async {});
    when(() => service.loadProducts(refresh: any(named: 'refresh'))).thenAnswer(
      (_) => products ?? Future.value([Product(id: 1, name: owner)]),
    );
    when(service.loadBom).thenAnswer((_) async => [Bom(id: 1, name: owner)]);
    when(
      service.loadUsers,
    ).thenAnswer((_) async => [UserModel(id: 1, name: owner)]);
    when(
      service.loadWorkCenters,
    ).thenAnswer((_) async => [WorkCenter(id: 1, name: owner)]);
    return service;
  }

  Future<List<String>> stored() async => [
    ...(await Hive.openBox<HiveProduct>('products')).values.map((p) => p.name),
    ...(await Hive.openBox<HiveBom>('bom')).values.map((b) => b.name),
    ...(await Hive.openBox<HiveUserModel>('users')).values.map((u) => u.name),
    ...(await Hive.openBox<HiveWorkCenter>(
      'workCenters',
    )).values.map((w) => w.name),
  ];

  test('stores the four lists', () async {
    await OfflineLists.refresh(service: serverOf('A'));

    expect(await stored(), ['A', 'A', 'A', 'A']);
  });

  test('an answer that arrives after a switch is dropped', () async {
    final slow = Completer<List<Product>>();
    final a = serverOf('A', products: slow.future);
    final running = OfflineLists.refresh(service: a);

    await OfflineLists.clear();
    slow.complete([Product(id: 1, name: 'A')]);
    await running;

    expect(await stored(), isEmpty);
    // Nor is anything more asked for the account that has gone.
    verifyNever(a.loadBom);
  });

  test('the next account does not wait for the one before', () async {
    final slow = Completer<List<Product>>();
    final before = OfflineLists.refresh(
      service: serverOf('A', products: slow.future),
    );
    await OfflineLists.clear();

    await OfflineLists.refresh(service: serverOf('B'));
    slow.complete([Product(id: 1, name: 'A')]);
    await before;

    expect(await stored(), ['B', 'B', 'B', 'B']);
  });

  test('clearing while a list is being written leaves nothing', () async {
    final writing = OfflineLists.save(
      OfflineLists.account,
      products: [for (var i = 0; i < 500; i++) Product(id: i, name: 'A')],
    );

    await OfflineLists.clear();
    await writing;

    expect(await stored(), isEmpty);
  });

  test('a failed load, answered with an empty list, wipes nothing', () async {
    await OfflineLists.refresh(service: serverOf('A'));

    await OfflineLists.refresh(
      service: serverOf('A', products: Future.value([])),
    );

    expect(await stored(), ['A', 'A', 'A', 'A']);
  });

  test('refreshing twice at once asks the server once', () async {
    final service = serverOf('A');

    await Future.wait([
      OfflineLists.refresh(service: service),
      OfflineLists.refresh(service: service),
    ]);

    verify(() => service.loadProducts(refresh: true)).called(1);
  });
}
