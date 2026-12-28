import 'package:equatable/equatable.dart';

/// A modal `ir.actions.act_window` an Odoo method returned instead of finishing.
///
/// Many manufacturing buttons do not complete on their own: `button_mark_done`
/// answers with the *Create a Backorder?* wizard, `action_generate_serial` with
/// the *Assign Serial Numbers* wizard, and so on. The web client opens that
/// wizard as a dialog; the app has to do the same, because treating "the call
/// returned something" as success silently leaves the order unfinished.
///
/// Only modal windows (`target: new`) count. Redirects such as "open the
/// backorder" come back as `current`/`main` windows and are not wizards.
class OdooWizardAction extends Equatable {
  /// Model of the transient wizard, e.g. `mrp.production.backorder`.
  final String resModel;

  /// Existing wizard record to reuse; Odoo pre-creates some (consumption
  /// warning) and leaves others for the client to create from [context].
  final int? resId;

  /// Window title Odoo gave the wizard.
  final String name;

  /// Context the wizard must be created and run with. It carries the
  /// `default_*` values that point the wizard at the right orders, plus flags
  /// such as `always_backorder_mo_ids` that its buttons read back.
  final Map<String, dynamic> context;

  const OdooWizardAction({
    required this.resModel,
    this.resId,
    this.name = '',
    this.context = const {},
  });

  /// Reads a wizard out of a raw RPC result, or returns null when [raw] is
  /// `true`, `false`, `null`, a report/print action or a non-modal window.
  static OdooWizardAction? tryParse(dynamic raw) {
    if (raw is! Map) return null;
    if (raw['type'] != 'ir.actions.act_window') return null;
    if (raw['target'] != 'new') return null;

    final model = raw['res_model'];
    if (model is! String || model.isEmpty) return null;

    final rawContext = raw['context'];
    final resId = raw['res_id'];
    return OdooWizardAction(
      resModel: model,
      resId: resId is int && resId > 0 ? resId : null,
      name: raw['name'] is String ? raw['name'] as String : '',
      context: rawContext is Map
          ? rawContext.map((key, value) => MapEntry(key.toString(), value))
          : const {},
    );
  }

  /// A copy of [context] with [extra] layered on top.
  Map<String, dynamic> contextWith(Map<String, dynamic> extra) => {
    ...context,
    ...extra,
  };

  /// `default_<field>` entries of [context] as `{field: value}`.
  Map<String, dynamic> get defaults => {
    for (final entry in context.entries)
      if (entry.key.startsWith('default_'))
        entry.key.substring('default_'.length): entry.value,
  };

  @override
  List<Object?> get props => [resModel, resId, name, context];

  @override
  String toString() => 'OdooWizardAction($resModel, resId: $resId)';
}
