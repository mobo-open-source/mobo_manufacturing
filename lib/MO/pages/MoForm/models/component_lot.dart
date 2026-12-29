/// One lot/serial line of a component move — a `stock.move.line` of the
/// component's `stock.move`, as the *Details* popup of the MO components list
/// shows it.
class ComponentLotLine {
  final int id;

  /// `lot_id`, or null for a line that only carries a `lot_name` (a new lot
  /// that Odoo creates when the order is done).
  final int? lotId;

  /// Name of the lot/serial, from `lot_id` or else `lot_name`; empty when the
  /// line has neither (a reserved line the operator still has to complete).
  final String lotName;

  /// `quantity` — what this line consumes.
  final double quantity;

  /// Source location, `location_id`'s display name.
  final String locationName;

  /// Unit of measure name (`product_uom_id`).
  final String uomName;

  const ComponentLotLine({
    required this.id,
    required this.lotId,
    required this.lotName,
    required this.quantity,
    this.locationName = '',
    this.uomName = '',
  });

  /// True when the line names no lot/serial at all. Odoo refuses to finish the
  /// order with such a line (*You need to supply a Lot/Serial Number…*).
  bool get isMissingLot => lotName.isEmpty;

  factory ComponentLotLine.fromJson(Map<dynamic, dynamic> json) {
    final lot = json['lot_id'];
    final lotName = json['lot_name'];
    return ComponentLotLine(
      id: json['id'] as int,
      lotId: lot is List && lot.isNotEmpty && lot.first is int
          ? lot.first as int
          : null,
      lotName: lot is List && lot.length > 1
          ? lot[1].toString()
          : (lotName is String ? lotName : ''),
      quantity: json['quantity'] is num
          ? (json['quantity'] as num).toDouble()
          : 0,
      locationName: _name(json['location_id']),
      // Odoo 20 renamed `product_uom_id` to `uom_id`.
      uomName: _name(json['uom_id']).isNotEmpty
          ? _name(json['uom_id'])
          : _name(json['product_uom_id']),
    );
  }

  static String _name(dynamic many2one) =>
      many2one is List && many2one.length > 1 ? many2one[1].toString() : '';
}

/// A lot/serial that can be taken from stock for a component: one
/// `stock.quant` of the product in (a child of) the move's source location.
///
/// This is what the *Pick From* column of Odoo's Details popup offers.
class ComponentStock {
  final int quantId;
  final int lotId;
  final String lotName;
  final String locationName;

  /// `quantity` on hand.
  final double onHand;

  /// `available_quantity` — on hand minus what other moves have reserved.
  final double available;

  const ComponentStock({
    required this.quantId,
    required this.lotId,
    required this.lotName,
    required this.onHand,
    required this.available,
    this.locationName = '',
  });

  factory ComponentStock.fromJson(Map<dynamic, dynamic> json) {
    final lot = json['lot_id'];
    final location = json['location_id'];
    double number(dynamic value) => value is num ? value.toDouble() : 0;
    return ComponentStock(
      quantId: json['id'] as int,
      lotId: lot is List && lot.isNotEmpty ? lot.first as int : 0,
      lotName: lot is List && lot.length > 1 ? lot[1].toString() : '',
      locationName: location is List && location.length > 1
          ? location[1].toString()
          : '',
      onHand: number(json['quantity']),
      available: number(json['available_quantity']),
    );
  }
}
