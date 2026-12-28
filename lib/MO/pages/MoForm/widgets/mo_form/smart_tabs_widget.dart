import 'package:flutter/material.dart';

import '../../../../../shared/navigation/app_page_route.dart';
import '../../bloc/mo_form/mo_form_state.dart';
import '../../pages/mo_overview_page.dart';
import '../../pages/product_move_page.dart';
import '../../pages/traceability_page.dart';

/// One of the order's related pages (Overview, Product Move, Traceability), listed in the app bar's popup menu beside the order's own
/// actions.
///
/// Built by [smartTabActions] from the order's state and the user's settings,
/// so a page that does not apply — no unbuilds yet, or a tab switched off in
/// Settings — is simply not in the list.
class SmartTabAction {
  /// Popup-menu value. Always starts with [valuePrefix], which keeps it apart
  /// from the order's own actions ('confirm', 'cancel', …).
  final String value;
  final String label;
  final IconData icon;

  /// The page this entry opens.
  final Widget Function() page;

  const SmartTabAction({
    required this.value,
    required this.label,
    required this.icon,
    required this.page,
  });

  static const valuePrefix = 'smart_';
}

/// The related pages that apply to the order in [state], in menu order.
///
/// Context-sensitive:
/// • Overview — when its Settings toggle is on
///
/// Unbuilds and Scraps are not here: they are links on the form itself, with
/// Child MO, Source MO and Backorders, where Odoo has them.
/// • Product Move / Traceability — only once the order is done, and when their
///   Settings toggles are on
List<SmartTabAction> smartTabActions(MoFormState state) {
  if (state.moItem.isEmpty) return const [];

  final order = state.moItem.first;
  if (order is! Map) return const [];

  final isDone = order['state'] == 'done';

  return [
    if (state.showOverviewSmartTab)
      SmartTabAction(
        value: '${SmartTabAction.valuePrefix}overview',
        label: 'Overview',
        icon: Icons.dashboard_outlined,
        page: () => MOOverviewPage(
          moItem: state.moItem,
          moveProducts: state.moveProducts,
          workOrders: state.workOrders,
        ),
      ),
    if (isDone && state.showProductMoveSmartTab)
      SmartTabAction(
        value: '${SmartTabAction.valuePrefix}product_move',
        label: 'Product Move',
        icon: Icons.move_to_inbox_outlined,
        page: () => ProductMovePage(
          moItem: state.moItem,
          moveProducts: state.moveProducts,
        ),
      ),
    if (isDone && state.showTraceabilitySmartTab)
      SmartTabAction(
        value: '${SmartTabAction.valuePrefix}traceability',
        label: 'Traceability',
        icon: Icons.track_changes,
        page: () => TraceabilityPage(
          moItem: state.moItem,
          moveProducts: state.moveProducts,
        ),
      ),
  ];
}

/// Opens [action]'s page with the app's route: a fade (none with reduce
/// motion), and on iOS the slide with its back swipe.
void openSmartTab(BuildContext context, SmartTabAction action) {
  Navigator.of(context).push(AppPageRoute<void>.of(context, action.page()));
}
