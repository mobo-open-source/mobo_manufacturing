/// Model class representing a single stock move in a Manufacturing Order (MO).
///
/// In Odoo MRP, stock moves track the movement of materials/components:
/// - From raw material locations → production location (consumption)
/// - From production location → finished goods location (production)
///
/// This class captures the essential fields needed for:
/// - Displaying component lists
/// - Tracking consumption (toConsume, picked)
/// - Showing traceability (locations, lots, quantities)
/// - Calculating costs and availability
class StockMove {
  final int id;
  final List<dynamic>? productId;
  final List<dynamic>? orderFinishedLotId;
  final List<dynamic>? locationId;
  final List<dynamic>? locationDestId;
  final List<dynamic>? byproductId;
  final double? toConsume;
  final double? quantity;
  final double? availability;
  late bool picked;
  final double? productVirtualAvailable;
  final double? priceUnit;
  final String? productType;

  /// `has_tracking` (related to `product_id.tracking`): `none`, `lot` or
  /// `serial`. A tracked component is consumed through lot/serial move lines;
  /// its quantity is the sum of those lines, never typed in directly.
  final String hasTracking;

  /// `lot_ids` — the lots/serials currently on the move's lines.
  final List<int> lotIds;

  /// `display_assign_serial` / `display_import_lot` — whether the operation
  /// type lets new lots/serials be generated or imported for this component
  /// ("Create New Lots/Serial Numbers for Components").
  final bool canGenerateLots;
  final bool canImportLots;

  /// `product_uom` as `[id, name]`.
  final List<dynamic>? productUom;

  /// `company_id` as `[id, name]`.
  final List<dynamic>? companyId;

  /// One entry per component line: which product and how much of it, so a
  /// line added, removed or changed makes a different list. The MO edit form
  /// compares these to tell whether its lines changed while editing.
  static List<String> lineSignature(List<StockMove> lines) => [
    for (final line in lines)
      '${line.id}:${line.productId?.firstOrNull}:${line.toConsume}:${line.quantity}',
  ];

  StockMove({
    required this.id,
    this.productId,
    this.orderFinishedLotId,
    this.locationId,
    this.locationDestId,
    this.byproductId,
    this.toConsume,
    this.quantity,
    this.availability,
    required this.picked,
    this.productVirtualAvailable,
    this.priceUnit,
    this.productType,
    this.hasTracking = 'none',
    this.lotIds = const [],
    this.canGenerateLots = false,
    this.canImportLots = false,
    this.productUom,
    this.companyId,
  });

  /// True when this component needs lot/serial numbers.
  bool get isTracked => hasTracking != 'none' && hasTracking.isNotEmpty;

  /// True when every unit is its own serial number.
  bool get isSerialTracked => hasTracking == 'serial';

  /// True when the component is consumed by lot (several units per lot).
  bool get isLotTracked => hasTracking == 'lot';

  /// Id of the product, or null for a line without one.
  int? get productIdValue =>
      productId != null && productId!.isNotEmpty && productId!.first is int
      ? productId!.first as int
      : null;

  /// Id of the source location, or null when unknown.
  int? get locationIdValue =>
      locationId != null && locationId!.isNotEmpty && locationId!.first is int
      ? locationId!.first as int
      : null;

  /// Id of the destination location, or null when unknown.
  int? get locationDestIdValue =>
      locationDestId != null &&
          locationDestId!.isNotEmpty &&
          locationDestId!.first is int
      ? locationDestId!.first as int
      : null;

  /// Id of the move's unit of measure, or null when unknown.
  int? get uomIdValue =>
      productUom != null && productUom!.isNotEmpty && productUom!.first is int
      ? productUom!.first as int
      : null;

  /// Id of the company, or null when unknown.
  int? get companyIdValue =>
      companyId != null && companyId!.isNotEmpty && companyId!.first is int
      ? companyId!.first as int
      : null;

  /// Factory constructor that safely parses an Odoo JSON response into a `StockMove`.
  ///
  /// Handles:
  /// - Missing/null fields with safe defaults
  /// - Type conversion (int → double, string → double, etc.)
  /// - Many2one fields stored as lists `[id, name]`
  /// - `picked` field (boolean or 0/1 from Odoo)
  factory StockMove.fromJson(Map<String, dynamic> json) {
    double parseDouble(dynamic value) {
      if (value == null) return 0.0;
      if (value is int) return value.toDouble();
      if (value is double) return value;
      if (value is String) return double.tryParse(value) ?? 0.0;
      return 0.0;
    }

    return StockMove(
      id: json['id'] is int
          ? json['id']
          : int.tryParse(json['id'].toString()) ?? 0,
      productId: (json['product_id'] is List)
          ? List<dynamic>.from(json['product_id'])
          : null,
      orderFinishedLotId: (json['order_finished_lot_id'] is List)
          ? List<dynamic>.from(json['order_finished_lot_id'])
          : null,
      locationId: (json['location_id'] is List)
          ? List<dynamic>.from(json['location_id'])
          : null,
      locationDestId: (json['location_dest_id'] is List)
          ? List<dynamic>.from(json['location_dest_id'])
          : null,
      byproductId: (json['byproduct_id'] is List)
          ? List<dynamic>.from(json['byproduct_id'])
          : null,
      toConsume: parseDouble(json['product_uom_qty']),
      quantity: parseDouble(json['quantity']),
      availability: parseDouble(json['availability']),
      priceUnit: parseDouble(json['price_unit']),
      productVirtualAvailable: parseDouble(json['product_virtual_available']),
      picked: (json['picked'] == true || json['picked'] == 1),
      productType: json['product_type']?.toString() ?? '',
      // Odoo reports an empty selection as `false`.
      hasTracking:
          json['has_tracking'] is String &&
              (json['has_tracking'] as String).isNotEmpty
          ? json['has_tracking'] as String
          : 'none',
      lotIds: json['lot_ids'] is List
          ? (json['lot_ids'] as List).whereType<int>().toList()
          : const [],
      canGenerateLots: json['display_assign_serial'] == true,
      canImportLots: json['display_import_lot'] == true,
      // Odoo 20 renamed `product_uom` to `uom_id`.
      productUom: (json['product_uom'] is List)
          ? List<dynamic>.from(json['product_uom'])
          : (json['uom_id'] is List
                ? List<dynamic>.from(json['uom_id'])
                : null),
      companyId: (json['company_id'] is List)
          ? List<dynamic>.from(json['company_id'])
          : null,
    );
  }

  /// Converts this `StockMove` instance back to a JSON-like map.
  ///
  /// Useful for:
  /// - Sending updates back to Odoo (write operations)
  /// - Passing data to UI components or BLoC events
  /// - Serialization/debugging
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'product_id': productId,
      'order_finished_lot_id': orderFinishedLotId,
      'location_id': locationId,
      'location_dest_id': locationDestId,
      'byproduct_id': byproductId,
      'product_uom_qty': toConsume,
      'quantity': quantity,
      'availability': availability,
      'price_unit': priceUnit,
      'product_virtual_available': productVirtualAvailable,
      'picked': picked,
      'product_type': productType,
      'has_tracking': hasTracking,
      'lot_ids': lotIds,
      'display_assign_serial': canGenerateLots,
      'display_import_lot': canImportLots,
      'product_uom': productUom,
      'company_id': companyId,
    };
  }
}
