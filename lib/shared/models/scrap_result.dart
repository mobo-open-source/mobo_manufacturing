import 'package:equatable/equatable.dart';

/// Details of the `stock.warn.insufficient.qty.scrap` wizard Odoo returns from
/// `stock.scrap.action_validate` when the product is not available in the
/// requested quantity (a very common case for lot/serial tracked products,
/// since availability is checked per lot).
///
/// The scrap record itself already exists at this point and stays in `draft`
/// until the user confirms.
///
/// Odoo 20 dropped the `stock.scrap` model — a scrap is a `stock.move` with
/// `is_scrap` and `stock.move.action_scrap` raises this same wizard — so on 20
/// [scrapId] is the id of that move.
class InsufficientScrapWarning extends Equatable {
  final int scrapId;
  final int? productId;
  final int? locationId;
  final double quantity;
  final String uomName;
  final String productName;

  const InsufficientScrapWarning({
    required this.scrapId,
    this.productId,
    this.locationId,
    this.quantity = 0,
    this.uomName = '',
    this.productName = '',
  });

  /// Builds the warning from the `ir.actions.act_window` dict Odoo returns.
  ///
  /// Falls back to [scrapId] / [product] values supplied by the caller when the
  /// action context is missing an entry.
  static InsufficientScrapWarning? fromAction(
    dynamic action, {
    required int scrapId,
    String productName = '',
  }) {
    if (action is! Map) return null;
    if (action['res_model'] != 'stock.warn.insufficient.qty.scrap') return null;

    final context = action['context'];
    final ctx = context is Map ? context : const {};
    final qty = ctx['default_quantity'];
    final name = action['name'];

    // `default_scrap_id` up to Odoo 19; 20 renamed it `default_scrap_move_id`
    // together with the wizard's `scrap_id` field.
    final ctxScrapId = ctx['default_scrap_id'] ?? ctx['default_scrap_move_id'];

    return InsufficientScrapWarning(
      scrapId: (ctxScrapId as int?) ?? scrapId,
      productId: ctx['default_product_id'] as int?,
      locationId: ctx['default_location_id'] as int?,
      quantity: qty is num ? qty.toDouble() : 0,
      uomName: (ctx['default_product_uom_name'] ?? '').toString(),
      productName: productName.isNotEmpty
          ? productName
          : (name is String ? name.split(':').first.trim() : ''),
    );
  }

  /// Message matching the wording of the Odoo wizard.
  String get message {
    final formattedQty = quantity == quantity.roundToDouble()
        ? quantity.toStringAsFixed(0)
        : quantity.toStringAsFixed(2);
    final unit = uomName.isEmpty ? '' : ' $uomName';
    return 'The product is not available in sufficient quantity.\n\n'
        'Do you confirm you want to scrap $formattedQty$unit?\n\n'
        'This may lead to inconsistencies in your inventory.';
  }

  @override
  List<Object?> get props => [
    scrapId,
    productId,
    locationId,
    quantity,
    uomName,
    productName,
  ];
}

/// Outcome of a `stock.scrap` write / validate call.
///
/// Carries the real Odoo error text so screens can show it instead of a
/// generic "something went wrong".
class ScrapResult {
  final bool success;

  /// User-facing failure reason (already cleaned up), null when [success].
  final String? error;

  /// Present when Odoo asked for confirmation instead of failing.
  final InsufficientScrapWarning? warning;

  const ScrapResult._({required this.success, this.error, this.warning});

  const ScrapResult.success() : this._(success: true);

  const ScrapResult.failure(String message)
    : this._(success: false, error: message);

  const ScrapResult.insufficientQty(InsufficientScrapWarning warning)
    : this._(success: false, warning: warning);

  /// True when the call neither succeeded nor produced a confirmation request.
  bool get isError => !success && warning == null;
}
