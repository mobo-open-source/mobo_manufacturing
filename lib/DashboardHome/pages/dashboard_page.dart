import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../BoM/widgets/bom_state_view.dart';
import '../../core/navigation/global_keys.dart';
import '../../shared/widgets/connectivity_banner.dart';
import '../bloc/dashboard_bloc.dart';
import '../bloc/dashboard_event.dart';
import '../bloc/dashboard_state.dart';
import '../../WorkCenters/pages/work_center_list_page.dart';
import '../../WorkCenters/service/work_center_service.dart';
import '../model/dashboard_models.dart';
import '../widgets/dashboard_analytics.dart';
import '../widgets/dashboard_cards.dart';
import '../widgets/dashboard_work_centers.dart';
import '../widgets/dashboard_greeting.dart';

/// The Dashboard tab: a greeting, the counts of manufacturing orders, the work
/// centers as Odoo's overview shows them, then charts of what was produced.
///
/// Every card opens the list it counts, filtered to those very rows, through
/// [onOpen]; the page itself knows nothing of the other tabs.
///
/// The bloc outlives the page — the shell builds a fresh one on every tab
/// switch — and the page is only on screen when nothing is open over it, so
/// whatever was done in the app happened while it was away. Each time it comes
/// back into view it therefore renews its numbers (see [_renew]), without ever
/// putting a placeholder over the numbers it already has.
class DashboardPage extends StatefulWidget {
  /// The signed-in user's name, for the greeting.
  final String? userName;

  /// The user's picture, drawn in the greeting; the greeting's own placeholder
  /// when null.
  final Widget? userAvatar;

  /// The user's details are still on their way.
  final bool userLoading;

  /// Opens the list a card leads to.
  final ValueChanged<DashboardLink> onOpen;

  /// The clock, replaceable in tests.
  final DateTime Function()? clock;

  /// What the Work Centers screen reads with, replaceable in tests.
  final WorkCenterService? workCenterService;

  const DashboardPage({
    super.key,
    required this.onOpen,
    this.userName,
    this.userAvatar,
    this.userLoading = false,
    this.clock,
    this.workCenterService,
  });

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage>
    with WidgetsBindingObserver, RouteAware {
  ModalRoute<dynamic>? _route;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _renew();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != null && route != _route) {
      routeObserver.unsubscribe(this);
      routeObserver.subscribe(this, route);
      _route = route;
    }
  }

  @override
  void dispose() {
    routeObserver.unsubscribe(this);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Back from the background: the numbers may have moved meanwhile.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _renew();
  }

  /// A screen opened over the dashboard (the work centers, say) was closed:
  /// whatever was created, changed or deleted there is not in the numbers yet.
  @override
  void didPopNext() => _renew();

  /// Asks for the numbers again, quietly: nobody pulled, so nothing flashes.
  ///
  /// Every time, not only when the numbers are old: a number is old the moment
  /// something is done, and the user who creates an order and goes back to the
  /// dashboard must see it counted. The counts are small requests, and a request
  /// made while another is still running is queued behind it by the bloc, so
  /// the last answer always reflects the last action.
  void _renew() {
    final bloc = context.read<DashboardBloc>();
    if (!bloc.state.started) {
      bloc.add(const DashboardStarted());
      return;
    }
    bloc.add(const DashboardRefreshed(silent: true));
  }

  Future<void> _refresh() {
    final done = Completer<void>();
    context.read<DashboardBloc>().add(DashboardRefreshed(done: done));
    return done.future;
  }

  void _retry(DashboardMetric metric) =>
      context.read<DashboardBloc>().add(DashboardMetricRetried(metric));

  /// Opens the Work Centers screen. Work orders asked for from it (a work
  /// center's button, a count) open on top of it, as for any card, so back goes
  /// to the work center the user came from — not all the way to the dashboard.
  void _openWorkCenters() {
    Navigator.of(context).push<void>(
      workCenterRoute(
        context,
        WorkCentersPage(
          service: widget.workCenterService,
          onOpenWorkOrders: widget.onOpen,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<DashboardBloc, DashboardState>(
      builder: (context, state) {
        return ConnectivityBanner(
          onReconnected: () {
            final bloc = context.read<DashboardBloc>();
            if (bloc.state.firstError != null) {
              bloc.add(const DashboardRefreshed());
            }
          },
          child: state.allFailed
              ? BomStateView.error(
                  title: 'Could not load the dashboard',
                  message: state.firstError ?? 'Please try again.',
                  onAction: () => context.read<DashboardBloc>().add(
                    const DashboardRefreshed(),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _refresh,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    // Room at the bottom for the create button over the last card.
                    padding: const EdgeInsets.fromLTRB(20, 20, 20, 88),
                    children: _content(state),
                  ),
                ),
        );
      },
    );
  }

  List<Widget> _content(DashboardState state) {
    final stale = DashboardMetric.values.any(
      (metric) => state.valueOf(metric).isStale,
    );

    Widget section(
      DashboardSection section, {
      Widget? footer,
      bool first = false,
    }) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DashboardSectionTitle(section.title, first: first),
        DashboardCardRows(
          metrics: DashboardMetric.of(section),
          state: state,
          onOpen: (metric) => widget.onOpen(metric.link),
          onRetry: _retry,
        ),
        if (footer != null) ...[const SizedBox(height: 12), footer],
      ],
    );

    return [
      DashboardGreetingCard(
        userName: widget.userName,
        userAvatarWidget: widget.userAvatar,
        isLoading: widget.userLoading,
        // The numbers on screen are from before a refresh that failed.
        isOffline: stale,
        clock: widget.clock,
      ),
      section(DashboardSection.manufacturingOrders, first: true),
      // The work centers come first: what is running on the floor right now.
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DashboardSectionTitle(
            'Work Centers',
            actionLabel: 'View all',
            onAction: _openWorkCenters,
          ),
          DashboardWorkCenters(
            board: state.workCenters,
            onOpen: widget.onOpen,
            onRetry: () => context.read<DashboardBloc>().add(
              const DashboardWorkCentersRetried(),
            ),
          ),
        ],
      ),
      // What was produced lately, below the shop floor as it is right now.
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const DashboardSectionTitle('Analytics & Insights'),
          DashboardAnalytics(
            board: state.analytics,
            onRetry: () => context.read<DashboardBloc>().add(
              const DashboardAnalyticsRetried(),
            ),
          ),
        ],
      ),
    ];
  }
}
