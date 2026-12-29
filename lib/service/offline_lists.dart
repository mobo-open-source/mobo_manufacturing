import 'package:hive_ce/hive.dart';

import '../MO/pages/MoForm/models/bom.dart';
import '../MO/pages/MoForm/models/product.dart';
import '../MO/pages/MoForm/models/user_model.dart';
import '../MO/pages/MoForm/models/work_center.dart';
import '../MO/pages/MoForm/service/mo_form_service.dart';
import '../MO/pages/MoList/service/hive/models.dart';

/// The products, bills of materials, users and work centers kept on the device,
/// so the order screens open with their pickers filled.
///
/// This is the only place that writes the four Hive boxes, and it runs in the
/// app's own isolate: two isolates writing the same Hive files can corrupt
/// them. Writes run one after another.
///
/// The lists belong to one account. [clear] is called when that account goes,
/// and anything still loading for it is dropped when it arrives instead of
/// being stored for the next account. A caller therefore takes [account] before
/// it asks the server and hands it back to [save].
class OfflineLists {
  const OfflineLists._();

  static int _account = 0;
  static Future<void>? _lastWrite;
  static Future<void>? _refreshing;

  /// Marks whose lists are being kept; changes with every [clear].
  static int get account => _account;

  /// Reads the four lists from Odoo and stores them. A second call while one is
  /// running waits for that one.
  static Future<void> refresh({MoFormService? service}) {
    final running = _refreshing;
    if (running != null) return running;

    late final Future<void> run;
    run = _refresh(service ?? MoFormService()).whenComplete(() {
      if (identical(_refreshing, run)) _refreshing = null;
    });
    return _refreshing = run;
  }

  static Future<void> _refresh(MoFormService service) async {
    final account = _account;
    try {
      await service.initializeClient();
      await save(account, products: await service.loadProducts(refresh: true));
      if (account != _account) return;
      await save(account, boms: await service.loadBom());
      if (account != _account) return;
      await save(account, users: await service.loadUsers());
      if (account != _account) return;
      await save(account, workCenters: await service.loadWorkCenters());
    } catch (_) {
      // Offline or signed out: the lists stored last time stay in use.
    }
  }

  /// Stores the lists given, unless [account] has gone in the meantime.
  ///
  /// An empty list is left out: the loaders answer with one when a request
  /// fails, and that must not wipe what is stored. A list equal to the stored
  /// one is not written again.
  static Future<void> save(
    int account, {
    List<Product> products = const [],
    List<Bom> boms = const [],
    List<UserModel> users = const [],
    List<WorkCenter> workCenters = const [],
  }) => _write(() async {
    if (account != _account) return;
    await _replace<HiveProduct>('products', [
      for (final p in products) HiveProduct(id: p.id, name: p.name),
    ], (p) => (p.id, p.name));
    await _replace<HiveBom>('bom', [
      for (final b in boms) HiveBom(id: b.id, name: b.name),
    ], (b) => (b.id, b.name));
    await _replace<HiveUserModel>('users', [
      for (final u in users) HiveUserModel(id: u.id, name: u.name),
    ], (u) => (u.id, u.name));
    await _replace<HiveWorkCenter>('workCenters', [
      for (final w in workCenters) HiveWorkCenter(id: w.id, name: w.name),
    ], (w) => (w.id, w.name));
  });

  /// Empties the four boxes and turns away whatever is still loading for the
  /// account they belonged to.
  static Future<void> clear() {
    _account++;
    _refreshing = null;
    return _write(() async {
      await (await _box<HiveProduct>('products')).clear();
      await (await _box<HiveBom>('bom')).clear();
      await (await _box<HiveUserModel>('users')).clear();
      await (await _box<HiveWorkCenter>('workCenters')).clear();
    });
  }

  /// Runs [action] once the write before it has finished.
  static Future<void> _write(Future<void> Function() action) {
    final before = _lastWrite;
    late final Future<void> write;
    write =
        (before == null
                ? action()
                : before.catchError((_) {}).then((_) => action()))
            .whenComplete(() {
              if (identical(_lastWrite, write)) _lastWrite = null;
            });
    return _lastWrite = write;
  }

  static Future<void> _replace<T>(
    String name,
    List<T> fresh,
    (int, String) Function(T item) key,
  ) async {
    if (fresh.isEmpty) return;
    final box = await _box<T>(name);
    final stored = box.values.toList();
    var same = stored.length == fresh.length;
    for (var i = 0; same && i < fresh.length; i++) {
      same = key(stored[i]) == key(fresh[i]);
    }
    if (same) return;
    await box.clear();
    await box.addAll(fresh);
  }

  /// Each box is typed, so it has to be opened with its own adapter type.
  static Future<Box<T>> _box<T>(String name) async =>
      Hive.isBoxOpen(name) ? Hive.box<T>(name) : await Hive.openBox<T>(name);
}
