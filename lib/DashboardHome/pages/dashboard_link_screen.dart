import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../MO/pages/MoList/pages/mo_list.dart';
import '../../WorkOrders/pages/work_order_list_page.dart';
import '../dashboard_navigation.dart';
import '../model/dashboard_models.dart';
import '../../shared/widgets/safe_scaffold.dart';

/// The list a dashboard card leads to, on a screen of its own: the manufacturing
/// orders or work orders the card counted, filtered the way
/// it counted them, with a back arrow to the dashboard.
///
/// It shows the same list as the tab of the bottom bar, which is where the
/// filter lives. So the filter is set once the list is on screen, and taken off
/// again when the screen closes: the tab must not open already narrowed.
class DashboardLinkScreen extends StatefulWidget {
  final DashboardLink link;

  /// The list to show for a tab; the real lists unless a test supplies one.
  final Widget Function(DashboardTab tab)? bodyBuilder;

  const DashboardLinkScreen({super.key, required this.link, this.bodyBuilder});

  /// What the screen is called.
  static String titleOf(DashboardTab tab) => switch (tab) {
    DashboardTab.manufacturingOrders => 'Manufacturing Orders',
    DashboardTab.workOrders => 'Work Orders',
  };

  static Widget _list(DashboardTab tab) => switch (tab) {
    DashboardTab.manufacturingOrders => const MOListPage(),
    DashboardTab.workOrders => const WorkOrderListPage(),
  };

  @override
  State<DashboardLinkScreen> createState() => _DashboardLinkScreenState();
}

class _DashboardLinkScreenState extends State<DashboardLinkScreen> {
  VoidCallback? _reset;

  @override
  void initState() {
    super.initState();
    _reset = dashboardLinkResetter(context, widget.link);

    // After the list has been built: it asks for its own first load as it
    // opens, and a filter set before that would be overtaken by it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      applyDashboardLink(context, widget.link);
    });
  }

  @override
  void dispose() {
    // Not now: a screen is disposed while the framework is tearing the widget
    // tree down, when it forbids anything from asking to be rebuilt — and the
    // work orders' provider notifies its listeners as it clears. Right after
    // the frame the tree is open again.
    final reset = _reset;
    if (reset != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        try {
          reset();
        } catch (_) {
          // The app is shutting down and the list is already closed.
        }
      });
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tab = widget.link.tab;

    return SafeScaffold(
      backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
      appBar: AppBar(
        elevation: 0,
        backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
        title: Text(
          DashboardLinkScreen.titleOf(tab),
          style: TextStyle(
            color: isDark ? Colors.white : const Color(0xFF1A1A1A),
            fontWeight: FontWeight.w600,
          ),
        ),
        leading: IconButton(
          icon: Icon(
            HugeIcons.strokeRoundedArrowLeft01,
            color: isDark ? Colors.white : Colors.black,
            size: 28,
          ),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ),
      body: (widget.bodyBuilder ?? DashboardLinkScreen._list)(tab),
    );
  }
}
