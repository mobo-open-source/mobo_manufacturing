import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:provider/provider.dart';

import '../MO/pages/MoList/bloc/mo_list_bloc.dart';
import '../MO/pages/MoList/bloc/mo_list_event.dart';
import '../WorkOrders/providers/work_order_provider.dart';
import 'model/dashboard_models.dart';

/// Where each tab sits in the bottom bar of the dashboard shell.
abstract final class ShellTab {
  static const int dashboard = 0;
  static const int manufacturingOrders = 1;
  static const int billsOfMaterials = 2;
  static const int workOrders = 3;
  static const int scrap = 4;
}

/// Shows [link]'s list the way the card counted it: the filter is set on the
/// list's own bloc or provider, exactly as its filter sheet would set it.
///
/// Call it **after** the list has been built. Each list asks for what it needs
/// when its page opens (a first load, a refresh), and a filter sent before that
/// would be answered by an unfiltered request queued behind it.
void applyDashboardLink(BuildContext context, DashboardLink link) {
  switch (link.tab) {
    case DashboardTab.manufacturingOrders:
      context.read<MOListBloc>().add(
        ApplyFiltersAndGroupBy(filters: List.of(link.filters)),
      );

    case DashboardTab.workOrders:
      // Both are plain setters; the second reloads with the first in place.
      final provider = context.read<WorkOrderProvider>();
      provider.setWorkCenterFilter(link.workCenterId);
      provider.setStatusFilter(List.of(link.filters));
  }
}

/// What puts the list [link] opens back as it was: the filter it opens with
/// (*To Do* for manufacturing orders, none for work orders). The lists are
/// shared with the tabs of the bottom bar, so a filter left behind by the
/// dashboard would still be on the tab.
///
/// The bloc or provider is read now, not when the closure runs, so it can be
/// called from a screen's `dispose`, when its context is no longer usable.
VoidCallback dashboardLinkResetter(BuildContext context, DashboardLink link) {
  switch (link.tab) {
    case DashboardTab.manufacturingOrders:
      final bloc = context.read<MOListBloc>();
      return () => bloc.add(const RestoreDefaultFilters());

    case DashboardTab.workOrders:
      final provider = context.read<WorkOrderProvider>();
      return provider.clearFilters;
  }
}
