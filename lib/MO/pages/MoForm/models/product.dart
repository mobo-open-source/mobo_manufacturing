/// Simple model class representing a product record from Odoo (`product.product` model).
///
/// Used throughout the app for:
/// • Dropdown selections (components, produced item, scrap products, etc.)
/// • Displaying product names in tables/lists
/// • Passing product references in events and API calls
///
/// Keeps only the minimal fields needed: `id`, `name` and `tracking`.
class Product {
  final int id;
  final String name;

  /// `product.product.tracking` — 'none', 'lot' or 'serial'.
  ///
  /// Drives whether a Lot/Serial field has to be filled in (scrap, moves…).
  final String tracking;

  Product({required this.id, required this.name, this.tracking = 'none'});

  /// True when Odoo requires a lot/serial number for this product.
  bool get isTracked => tracking != 'none' && tracking.isNotEmpty;

  /// True when each unit is uniquely identified, so the quantity is always 1.
  bool get isSerialTracked => tracking == 'serial';

  /// Factory constructor that creates a `Product` from an Odoo JSON response.
  ///
  /// Expected minimal JSON structure:
  /// ```json
  /// {
  ///   "id": 123,
  ///   "name": "Widget A",
  ///   "tracking": "lot"
  /// }
  /// ```
  ///
  /// - Uses `id` directly
  /// - Uses `name` directly
  /// - Falls back to 0, empty string or 'none' if fields are missing
  ///
  /// The label is Odoo's `display_name` when the answer carries it — the
  /// reference and the variant, `[D_0045_G] Stool (Green)` — as Odoo's own
  /// product fields show it; three variants of one product share a `name`.
  factory Product.fromJson(Map<String, dynamic> json) {
    final tracking = json['tracking'];
    final displayName = json['display_name'];
    return Product(
      id: json['id'] ?? 0,
      name: displayName is String && displayName.isNotEmpty
          ? displayName
          : (json['name'] ?? ''),
      tracking: tracking is String && tracking.isNotEmpty ? tracking : 'none',
    );
  }

  Map<String, dynamic> toJson() {
    return {'id': id, 'name': name, 'tracking': tracking};
  }
}
