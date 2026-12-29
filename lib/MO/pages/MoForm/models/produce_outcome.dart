import '../../../../shared/models/odoo_wizard_action.dart';

/// How a production step (mark as done, generate a serial, apply serial
/// numbers…) ended.
///
/// Odoo's manufacturing buttons answer in one of three ways, and the app used
/// to collapse all of them into "worked":
/// • they finish ([ProduceDone])
/// • they raise a `UserError` ([ProduceFailed]) — e.g. *You need to supply a
///   Lot/Serial Number for product…*
/// • they hand back a wizard the user still has to answer ([ProduceWizard]) —
///   the backorder question, the consumption warning, the serial-number sheet
sealed class ProduceOutcome {
  const ProduceOutcome();
}

/// The call completed. Print/redirect actions Odoo may return alongside are
/// irrelevant to the app and count as completion.
final class ProduceDone extends ProduceOutcome {
  /// The orders Odoo opens next, as the web client does after *Create
  /// backorder*: the backorder(s) it just made. Empty for a plain finish.
  final List<int> openOrderIds;

  const ProduceDone({this.openOrderIds = const []});

  /// The manufacturing orders [result] tells the web client to open: an
  /// `mrp.production` window (one `res_id`, or a domain of ids), also when it
  /// comes inside the print action Odoo wraps it in (`do_multi_print`'s
  /// `anotherAction`). A wizard (`target: new`) is not one.
  static List<int> ordersToOpen(dynamic result) {
    if (result is! Map) return const [];
    if (result['type'] == 'ir.actions.client') {
      final params = result['params'];
      return params is Map ? ordersToOpen(params['anotherAction']) : const [];
    }
    if (result['type'] != 'ir.actions.act_window' ||
        result['res_model'] != 'mrp.production' ||
        result['target'] == 'new') {
      return const [];
    }
    final resId = result['res_id'];
    if (resId is int && resId > 0) return [resId];
    final domain = result['domain'];
    if (domain is List) {
      for (final term in domain) {
        if (term is List &&
            term.length == 3 &&
            term[0] == 'id' &&
            term[1] == 'in' &&
            term[2] is List) {
          return (term[2] as List).whereType<int>().toList();
        }
      }
    }
    return const [];
  }
}

/// Odoo wants an answer before it can continue; the app must open [action].
final class ProduceWizard extends ProduceOutcome {
  final OdooWizardAction action;

  const ProduceWizard(this.action);
}

/// Odoo refused. [message] is its own text, safe to show as is.
final class ProduceFailed extends ProduceOutcome {
  final String message;

  const ProduceFailed(this.message);
}
