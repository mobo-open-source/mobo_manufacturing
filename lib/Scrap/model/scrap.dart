/// Domain model representing a single Scrap record (stock.scrap in Odoo).
///
/// This class is used to:
/// - Parse JSON responses from Odoo RPC calls
/// - Display scrap items in lists/cards
/// - Pass data to detail screens
///
/// Handles Odoo-specific nested list format for many2one fields (e.g. product_id: [id, name]).
class ScrapItem {
  final String id;
  final String name;
  final String product;
  final int? productId;
  final String location;
  final String scrapLocation;
  final String manufacturingOrder;
  final String mo;
  final bool origin;
  final String company;
  final String date;

  /// `scrap_qty` — kept as a double: quantities can be fractional (kg, litres…).
  final double quantity;
  final String status;
  final bool replenish;

  /// `stock.scrap.lot_id` — the lot/serial being scrapped, empty when untracked.
  final String lot;

  /// `stock.scrap.lot_id` id, needed to preselect the lot in the form.
  final int? lotId;

  /// `product_id.tracking` — 'none', 'lot' or 'serial'.
  ///
  /// Decides whether the Lot/Serial field is shown at all, mirroring the
  /// `invisible="not product_id or tracking == 'none'"` rule in the Odoo view.
  final String tracking;

  ScrapItem({
    required this.id,
    required this.name,
    required this.product,
    required this.location,
    required this.scrapLocation,
    required this.manufacturingOrder,
    required this.mo,
    required this.origin,
    required this.company,
    required this.date,
    required this.quantity,
    required this.status,
    required this.replenish,
    this.productId,
    this.lot = '',
    this.lotId,
    this.tracking = 'none',
  });

  /// True when Odoo requires a lot/serial number for the scrapped product.
  bool get isTracked => tracking != 'none' && tracking.isNotEmpty;

  /// True when the product is serial tracked (quantity is always 1).
  bool get isSerialTracked => tracking == 'serial';

  /// [quantity] without a trailing `.0`, for display.
  String get quantityLabel => quantity == quantity.roundToDouble()
      ? quantity.toStringAsFixed(0)
      : quantity.toString();

  /// Factory constructor to safely parse Odoo JSON response into a ScrapItem.
  ///
  /// Handles:
  /// - Nested many2one fields (product_id, lot_id, location_id, etc.)
  /// - Safe fallback values ('', 0, false) when fields are missing/null
  /// - Date string preservation (no parsing — kept as-is for display)
  /// - Boolean parsing from various formats
  factory ScrapItem.fromJson(Map<String, dynamic> json) {
    String dateDone = '';
    if (json['date_done'] != null && json['date_done'] is String) {
      dateDone = json['date_done'];
    }

    final tracking = json['tracking'];

    return ScrapItem(
      id: json['id'].toString(),
      name: json['name'] ?? '',
      product: many2oneName(json['product_id']),
      productId: many2oneId(json['product_id']),
      location: many2oneName(json['location_id']),
      scrapLocation: many2oneName(json['scrap_location_id']),
      manufacturingOrder: many2oneName(json['production_id']),
      mo: many2oneName(json['production_id']),
      company: many2oneName(json['company_id']),
      lot: many2oneName(json['lot_id']),
      lotId: many2oneId(json['lot_id']),
      tracking: tracking is String && tracking.isNotEmpty ? tracking : 'none',
      origin: _parseBool(json['origin']),
      date: dateDone,
      quantity: (json['scrap_qty'] is num)
          ? (json['scrap_qty'] as num).toDouble()
          : 0,
      status: json['state'] ?? 'Unknown',
      replenish: _parseBool(json['should_replenish']),
    );
  }

  /// Reads the display name out of an Odoo many2one value (`[id, name]`).
  ///
  /// Returns '' for `false`/null (how Odoo encodes an empty many2one).
  static String many2oneName(dynamic value) {
    if (value is! List || value.length < 2) return '';
    final name = value[1];
    if (name is String) return name;
    if (name is List && name.isNotEmpty) return name[0].toString();
    return name?.toString() ?? '';
  }

  /// Reads the id out of an Odoo many2one value (`[id, name]`).
  static int? many2oneId(dynamic value) {
    if (value is! List || value.isEmpty) return null;
    final id = value[0];
    if (id is int) return id;
    return int.tryParse(id.toString());
  }

  /// Helper to parse boolean from various formats
  static bool _parseBool(dynamic value) {
    if (value is bool) return value;
    if (value is String) return value.toLowerCase() == 'true';
    return false;
  }
}
