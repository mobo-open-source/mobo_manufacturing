import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:intl/intl.dart';

import '../../../../BoM/widgets/bom_state_view.dart';
import '../../../../shared/widgets/mobo/mobo_list_card.dart';
import '../../../../shared/widgets/mobo/mobo_loader.dart';
import '../../../../shared/widgets/mobo/mobo_theme.dart';
import '../../../../shared/widgets/no_results_empty_state.dart';
import '../../../../shared/widgets/safe_scaffold.dart';
import '../../../widgets/mo_page_error.dart';
import '../bloc/mo_form/mo_form_state.dart';

/// The scrap orders of a manufacturing order.
class ScrapPage extends StatelessWidget {
  final List<dynamic> scrapProduct;

  /// Why the scrap orders could not be loaded, or null when they were. Shown
  /// with a Retry button in place of "No scrap orders found"; a list loaded
  /// before stays, with a notice above it.
  final String? loadError;

  /// Loads them again.
  final VoidCallback? onRetry;

  /// They are being loaded again.
  final bool isLoading;

  const ScrapPage({
    super.key,
    required this.scrapProduct,
    this.loadError,
    this.onRetry,
    this.isLoading = false,
  });

  /// Reads a many2one cell (`[id, display_name]`) as text.
  static String _displayName(dynamic value) {
    if (value is List && value.length > 1) {
      return value[1]?.toString() ?? 'N/A';
    }
    return 'N/A';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // The Lot/Serial column is only relevant when tracked products were
    // scrapped, so it is hidden entirely otherwise.
    final hasLots = scrapProduct.any(
      (item) => item['lot_id'] is List && (item['lot_id'] as List).length > 1,
    );

    return SafeScaffold(
      backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
      appBar: AppBar(
        elevation: 0,
        backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
        title: Text(
          'Scrap Orders',
          style: TextStyle(
            color: isDark ? Colors.white : Colors.black,
            fontWeight: FontWeight.w600,
            fontSize: 22,
          ),
        ),
        leading: IconButton(
          icon: Icon(
            HugeIcons.strokeRoundedArrowLeft01,
            color: isDark ? Colors.white : Colors.black,
            size: 28,
          ),
          onPressed: () {
            Navigator.of(context).pop();
          },
        ),
        automaticallyImplyLeading: false,
      ),
      body: _buildBody(hasLots),
    );
  }

  Widget _buildBody(bool hasLots) {
    final error = loadError;
    if (scrapProduct.isEmpty) {
      if (error == null) {
        return const NoResultsEmptyState(emptyTitle: 'No scrap orders found');
      }
      if (isLoading) return const Center(child: MoboLoader());
      return BomStateView.error(
        title: MoFormSection.scraps.loadFailedTitle,
        message: error,
        onAction: onRetry ?? () {},
      );
    }
    return Column(
      children: [
        if (error != null)
          MoOutOfDateNotice(onRetry: isLoading ? null : onRetry),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            itemCount: scrapProduct.length,
            itemBuilder: (context, index) =>
                _ScrapCard(item: scrapProduct[index], showLot: hasLots),
          ),
        ),
      ],
    );
  }
}

/// One scrap order, as a card of mobo CRM's lists: reference and status, the
/// product, its lot, quantity and company, then the date it was scrapped.
class _ScrapCard extends StatelessWidget {
  final dynamic item;

  /// Whether the lot line is shown; only when tracked products were scrapped.
  final bool showLot;

  const _ScrapCard({required this.item, required this.showLot});

  /// Odoo's `date_done` (UTC, no zone) in local time, or `N/A`.
  static String _date(dynamic raw) {
    if (raw == null || raw == false) return 'N/A';
    final text = raw.toString();
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(text)) return 'N/A';
    try {
      return DateFormat(
        'MM/dd/yyyy HH:mm:ss',
      ).format(DateTime.parse('${text}Z').toLocal());
    } catch (_) {
      return 'N/A';
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = item['state']?.toString();
    final label = state == 'done'
        ? 'Done'
        : state == 'draft'
        ? 'Draft'
        : state ?? 'N/A';
    final color = state == 'done'
        ? StatusColors.green
        : state == 'draft'
        ? StatusColors.orange
        : StatusColors.grey;
    final lot = ScrapPage._displayName(item['lot_id']);

    return MoboListCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MoboListCardHeader(
            title: item['name']?.toString() ?? 'N/A',
            badges: [StatusColors.buildStatusBadge(label, color)],
          ),
          MoboListCardLine(
            'Product: ${ScrapPage._displayName(item['product_id'])}',
            top: 8,
          ),
          if (showLot && lot != 'N/A') MoboListCardLine('Lot/Serial: $lot'),
          MoboListCardLine(
            'Quantity: ${item['scrap_qty']?.toString() ?? 'N/A'}',
          ),
          MoboListCardLine(ScrapPage._displayName(item['company_id'])),
          MoboListCardFooter(label: 'Date', value: _date(item['date_done'])),
        ],
      ),
    );
  }
}
