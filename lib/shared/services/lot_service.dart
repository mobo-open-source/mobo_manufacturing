import 'package:shared_preferences/shared_preferences.dart';

import '../../core/company/session/company_session_manager.dart';

/// A single `stock.lot` record, as needed by lot/serial pickers.
class LotOption {
  final int id;
  final String name;

  /// `stock.lot.product_qty` — quantity currently on hand for this lot.
  final double onHand;

  const LotOption({required this.id, required this.name, this.onHand = 0});

  factory LotOption.fromJson(Map<String, dynamic> json) {
    final qty = json['product_qty'];
    return LotOption(
      id: json['id'] as int,
      name: (json['name'] ?? '').toString(),
      onHand: qty is num ? qty.toDouble() : 0,
    );
  }
}

/// Shared helpers for everything lot/serial related.
///
/// Mirrors how Odoo drives its own `lot_id` widgets:
/// • the field only appears when `product_id.tracking != 'none'`
/// • the field is hidden entirely for users without `stock.group_production_lot`
/// • candidate lots are restricted to the selected product
class LotService {
  /// Cached group check, keyed by server + database + user.
  ///
  /// Group membership does not change while the same user is logged in, but the
  /// key has to include the server and database: user id 2 on one Odoo instance
  /// is a different person from user id 2 on another, and keying on the id alone
  /// would hand the second one the first one's permissions.
  static final Map<String, bool> _hasLotGroupByUser = {};

  /// Forgets every cached group check.
  ///
  /// Called when the active account changes — see `UserScopedCache`.
  static void clearCache() => _hasLotGroupByUser.clear();

  /// True when the current user may see/set lot & serial numbers.
  ///
  /// Equivalent to `groups="stock.group_production_lot"` in the Odoo views.
  static Future<bool> hasLotGroup() async {
    int userId = 0;
    try {
      final session = await CompanySessionManager.getCurrentSession();
      final prefs = await SharedPreferences.getInstance();
      userId = session?.userId ?? prefs.getInt('userId') ?? 0;

      final cacheKey =
          '${prefs.getString('url') ?? ''}|'
          '${prefs.getString('database') ?? ''}|$userId';

      final cached = _hasLotGroupByUser[cacheKey];
      if (cached != null) return cached;

      // Odoo 18 dropped the implicit `self.env.user` and expects the user id.
      final args = (session?.version ?? 0) >= 18
          ? [userId, 'stock.group_production_lot']
          : ['stock.group_production_lot'];

      final response = await CompanySessionManager.callKwWithCompany({
        'model': 'res.users',
        'method': 'has_group',
        'args': args,
        'kwargs': {},
      });
      final granted = response == true;
      _hasLotGroupByUser[cacheKey] = granted;
      return granted;
    } catch (e) {
      // Assume granted: hiding the field on an error would silently block
      // scrapping a tracked product, which is worse than showing it.
      return true;
    }
  }

  /// Name of the lot model on the connected server.
  ///
  /// Odoo 17 renamed `stock.production.lot` to `stock.lot`.
  static Future<String> lotModel() async {
    final session = await CompanySessionManager.getCurrentSession();
    return (session?.version ?? 0) >= 17 ? 'stock.lot' : 'stock.production.lot';
  }

  /// Loads the lots/serials available for [productId].
  ///
  /// Matches the `[('product_id', '=', product_id)]` domain Odoo puts on
  /// `stock.scrap.lot_id`. Lots that are on hand are listed first so the
  /// operator does not have to hunt for a usable one. Any failure yields an
  /// empty list; use [searchLots] to see the error.
  ///
  /// [companyId], [query] and [limit] are described on [searchLots].
  static Future<List<LotOption>> loadLots(
    int productId, {
    int? companyId,
    String? query,
    int? limit,
  }) async {
    try {
      final lots = await searchLots(
        productId,
        companyId: companyId,
        query: query,
        limit: limit,
      );

      lots.sort((a, b) {
        final aHas = a.onHand > 0;
        final bHas = b.onHand > 0;
        if (aHas != bHas) return aHas ? -1 : 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });

      return lots;
    } catch (e) {
      return [];
    }
  }

  /// Lots of [productId] in the server's own order (`name asc`), throwing when
  /// the lookup fails — for pickers that must tell "no lots" from "could not
  /// load".
  ///
  /// The optional arguments are for pickers that cannot afford to pull every
  /// lot of a busy product:
  /// • [companyId] adds what `check_company=True` adds in the web client — only
  ///   lots of that company, or shared ones
  /// • [query] narrows by name the way a many2one search box does (`ilike`)
  /// • [limit] caps the rows fetched
  static Future<List<LotOption>> searchLots(
    int productId, {
    int? companyId,
    String? query,
    int? limit,
  }) async {
    final domain = <dynamic>[
      ['product_id', '=', productId],
      if (companyId != null) ...[
        '|',
        ['company_id', '=', false],
        ['company_id', '=', companyId],
      ],
      if (query != null && query.trim().isNotEmpty)
        ['name', 'ilike', query.trim()],
    ];

    final response = await CompanySessionManager.callKwWithCompany({
      'model': await lotModel(),
      'method': 'search_read',
      'args': [domain],
      'kwargs': {
        'fields': ['id', 'name', 'product_qty'],
        'order': 'name asc',
        if (limit != null) 'limit': limit,
      },
    });

    if (response is! List) return [];
    return response
        .whereType<Map>()
        .map((json) => LotOption.fromJson(Map<String, dynamic>.from(json)))
        .toList();
  }

  /// True when the product requires a lot or serial number.
  static bool isTracked(String? tracking) =>
      tracking != null && tracking != 'none' && tracking.isNotEmpty;

  /// Label Odoo uses for the field, depending on the tracking mode.
  static String fieldLabel(String? tracking) =>
      tracking == 'serial' ? 'Serial Number' : 'Lot/Serial Number';

  /// Builds a run of [count] consecutive lot/serial names starting at
  /// [firstLot].
  ///
  /// Port of `stock.lot.generate_lot_names` (identical in Odoo 17-20), which every "Generate"
  /// button (MO serial wizard, receipts, inventory) goes through, so the series
  /// matches what the web client would produce character for character:
  /// • the series is counted on the **last** run of digits in [firstLot]
  /// • everything before it (prefix) and after it (suffix) is kept as typed
  /// • the counter keeps its zero padding (`SN009` → `SN010`) and simply grows
  ///   past it when it has to (`SN99` → `SN100`)
  /// • a name without any digit gets a `0` appended first (`LOT` → `LOT0`,
  ///   `LOT1`, …) — the first name is therefore `LOT0`, not `LOT`
  ///
  /// Digits are counted as [BigInt] because Odoo's Python integers are
  /// unbounded and long barcode-style serials overflow a 64-bit int.
  static List<String> generateLotNames(String firstLot, int count) {
    if (count <= 0) return const [];

    final numbers = RegExp(r'\d+').allMatches(firstLot);
    if (numbers.isEmpty) return generateLotNames('${firstLot}0', count);

    final initialNumber = numbers.last.group(0)!;
    final padding = initialNumber.length;

    // `str.split` mirrors `re.split` here: the digits are a literal pattern,
    // and when the same digits occur earlier (BAV023B00001S00001) every
    // occurrence but the last stays part of the prefix.
    final pieces = firstLot.split(initialNumber);
    final prefix = pieces.sublist(0, pieces.length - 1).join(initialNumber);
    final suffix = pieces.last;
    final start = BigInt.parse(initialNumber);

    return [
      for (var i = 0; i < count; i++)
        '$prefix${(start + BigInt.from(i)).toString().padLeft(padding, '0')}'
            '$suffix',
    ];
  }

  /// Splits the one-serial-per-line text box into clean serial numbers.
  ///
  /// Blank lines are dropped (Odoo filters them out too) and each line is
  /// trimmed so a stray space can never end up inside a serial name.
  static List<String> parseSerialNumbers(String text) => text
      .split(RegExp(r'\r?\n'))
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .toList();

  /// Serial numbers that appear more than once in [serials].
  ///
  /// Odoo 17 refuses duplicates outright (`Duplicate Serial Numbers (…)`), while
  /// 19 silently de-duplicates; either way the operator should see them.
  static List<String> duplicateSerials(List<String> serials) {
    final seen = <String>{};
    final duplicates = <String>{};
    for (final serial in serials) {
      if (!seen.add(serial)) duplicates.add(serial);
    }
    return duplicates.toList();
  }
}
