import 'package:equatable/equatable.dart';

/// How an unbuild (`mrp.unbuild` create + `action_validate`) ended.
///
/// Odoo answers *Unbuild* in one of three ways, and the app used to report all
/// but the first as "Failed to unbuild manufacturing order":
/// • it unbuilds ([UnbuildDone])
/// • the finished product is not in stock in that quantity, so it asks the user
///   to confirm first ([UnbuildNeedsConfirmation]) — the
///   `stock.warn.insufficient.qty.unbuild` wizard, which is what a product that
///   is not tracked in inventory always gets
/// • it refuses with a `UserError` ([UnbuildFailed]), e.g. *You should provide
///   a lot number for the final product.*
sealed class UnbuildOutcome {
  const UnbuildOutcome();
}

final class UnbuildDone extends UnbuildOutcome {
  const UnbuildDone();
}

/// Odoo's *Insufficient Quantity To Unbuild* question. The unbuild order
/// [unbuildId] already exists as a draft: confirming unbuilds it anyway,
/// discarding deletes it, as the wizard's two buttons do.
final class UnbuildNeedsConfirmation extends UnbuildOutcome
    with EquatableMixin {
  final int unbuildId;
  final String productName;
  final double quantity;
  final String uomName;
  final String locationName;

  const UnbuildNeedsConfirmation({
    required this.unbuildId,
    this.productName = '',
    this.quantity = 0,
    this.uomName = '',
    this.locationName = '',
  });

  /// Reads the wizard action `action_validate` returned, or null when it is not
  /// that wizard. [productName] and [locationName] fill in what the action does
  /// not carry.
  static UnbuildNeedsConfirmation? fromAction(
    dynamic action, {
    required int unbuildId,
    String productName = '',
    String locationName = '',
  }) {
    if (action is! Map) return null;
    if (action['res_model'] != 'stock.warn.insufficient.qty.unbuild') {
      return null;
    }
    final context = action['context'];
    final ctx = context is Map ? context : const {};
    final quantity = ctx['default_quantity'];
    final title = action['name'];
    return UnbuildNeedsConfirmation(
      unbuildId: ctx['default_unbuild_id'] is int
          ? ctx['default_unbuild_id'] as int
          : unbuildId,
      // Odoo's title is "<product>: Insufficient Quantity To Unbuild".
      productName: productName.isNotEmpty
          ? productName
          : (title is String ? title.split(':').first.trim() : ''),
      quantity: quantity is num ? quantity.toDouble() : 0,
      uomName: (ctx['default_product_uom_name'] ?? '').toString(),
      locationName: locationName,
    );
  }

  /// The wizard's title.
  String get title => productName.isEmpty
      ? 'Insufficient Quantity To Unbuild'
      : '$productName: Insufficient Quantity To Unbuild';

  /// The wizard's question, in its own words.
  String get message {
    final qty = quantity.toStringAsFixed(2);
    final unit = uomName.isEmpty ? '' : ' $uomName';
    final from = locationName.isEmpty ? '' : ' from location $locationName';
    return 'The product is not available in sufficient quantity.\n\n'
        'Do you confirm you want to unbuild $qty$unit$from?\n\n'
        'This may lead to inconsistencies in your inventory.';
  }

  @override
  List<Object?> get props => [
    unbuildId,
    productName,
    quantity,
    uomName,
    locationName,
  ];
}

/// Odoo refused. [message] is its own text, safe to show as is.
final class UnbuildFailed extends UnbuildOutcome {
  final String message;

  const UnbuildFailed(this.message);
}
