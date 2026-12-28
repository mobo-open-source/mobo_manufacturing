import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../../../core/colors/app_colors.dart';
import '../../../../shared/utils/odoo_error.dart';
import '../../../../shared/widgets/mobo/mobo_theme.dart';
import '../../../../shared/widgets/safe_scaffold.dart';
import '../../../../shared/widgets/skeleton.dart';
import '../../../services/mo_display.dart';
import '../../../widgets/mo_page_error.dart';
import '../service/mo_form_service.dart';
import '../widgets/status_chip.dart';
import 'mo_form_view_page.dart';

/// The orders behind one of the form's links (Child MO, Source MO,
/// Backorders): Odoo's own button [method] is pressed for order [moId], and
/// the orders its action points at are listed. Like Odoo, a link to a single
/// order opens that order straight away.
class RelatedMoPage extends StatefulWidget {
  final String title;
  final int moId;
  final String method;

  /// Loads the orders; the real server unless a test passes another.
  final Future<List<Map<String, dynamic>>> Function(int moId, String method)?
  loader;

  const RelatedMoPage({
    super.key,
    required this.title,
    required this.moId,
    required this.method,
    this.loader,
  });

  @override
  State<RelatedMoPage> createState() => _RelatedMoPageState();
}

class _RelatedMoPageState extends State<RelatedMoPage> {
  List<Map<String, dynamic>>? _orders;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final load =
          widget.loader ??
          (int moId, String method) async {
            final service = MoFormService();
            await service.initializeClient();
            return service.loadRelatedOrders(moId, method);
          };
      final orders = await load(widget.moId, widget.method);
      if (!mounted) return;
      if (orders.length == 1) {
        // Odoo opens the one order's form instead of a list of one.
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(
            builder: (_) => MOFormViewPage(moItem: orders.first),
          ),
        );
        return;
      }
      setState(() {
        _orders = orders;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(
        () => _error = odooErrorMessage(
          e,
          fallback: 'Could not load the manufacturing orders.',
        ),
      );
    }
  }

  Future<void> _open(Map<String, dynamic> order) async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => MOFormViewPage(moItem: order)));
    // The order may have changed while it was open.
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final orders = _orders;
    final error = _error;

    final Widget body;
    if (error != null) {
      body = MoPageError(error);
    } else if (orders == null) {
      body = ListView(
        padding: const EdgeInsets.all(16),
        children: const [
          SkeletonCard(height: 96, margin: EdgeInsets.only(bottom: 12)),
          SkeletonCard(height: 96, margin: EdgeInsets.only(bottom: 12)),
          SkeletonCard(height: 96, margin: EdgeInsets.only(bottom: 12)),
        ],
      );
    } else if (orders.isEmpty) {
      body = const MoPageError('No manufacturing orders to show.');
    } else {
      body = RefreshIndicator(
        onRefresh: _load,
        child: ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          itemCount: orders.length,
          itemBuilder: (context, index) => _RelatedMoCard(
            order: orders[index],
            isDark: isDark,
            onTap: () => _open(orders[index]),
          ),
        ),
      );
    }

    return SafeScaffold(
      backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
      appBar: AppBar(
        elevation: 0,
        backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
        surfaceTintColor: Colors.transparent,
        automaticallyImplyLeading: false,
        leading: IconButton(
          icon: Icon(
            HugeIcons.strokeRoundedArrowLeft01,
            color: isDark ? Colors.white : Colors.black,
            size: 28,
          ),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          widget.title,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: isDark ? Colors.white : Colors.black,
          ),
        ),
      ),
      body: body,
    );
  }
}

/// One order, as the Manufacturing Orders list shows it.
class _RelatedMoCard extends StatelessWidget {
  final Map<String, dynamic> order;
  final bool isDark;
  final VoidCallback onTap;

  const _RelatedMoCard({
    required this.order,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final product = order['product_id'];
    final productName = product is List && product.length > 1
        ? product[1].toString()
        : '';
    final start = moStartLabel(order['date_start']);
    final meta = isDark ? Colors.white60 : Colors.black54;
    final startColor = start == null
        ? meta
        : start.isPast
        ? StatusColors.red
        : start.isToday
        ? StatusColors.orange
        : meta;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: isDark ? Colors.grey[850] : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? Colors.grey[850]! : Colors.grey[200]!,
          width: 0.5,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0D000000),
            offset: Offset(0, 6),
            blurRadius: 16,
            spreadRadius: 2,
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (order['priority'] == '1') ...[
                      const Icon(
                        Icons.star_rounded,
                        size: 18,
                        color: StatusColors.star,
                      ),
                      const SizedBox(width: 4),
                    ],
                    Expanded(
                      child: Text(
                        (order['name'] ?? '').toString(),
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: AppColors.primary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    buildStatusMrp(order['state']?.toString(), isDark),
                  ],
                ),
                if (productName.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    productName,
                    style: TextStyle(fontSize: 13, color: meta),
                  ),
                ],
                const SizedBox(height: 8),
                Wrap(
                  spacing: 14,
                  runSpacing: 4,
                  children: [
                    Text(
                      'To Produce: ${moQuantityText(order['product_qty'], order)}',
                      style: TextStyle(fontSize: 12, color: meta),
                    ),
                    if (start != null)
                      Text(
                        start.text,
                        style: TextStyle(fontSize: 12, color: startColor),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
