import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import '../../../../BoM/widgets/bom_state_view.dart';
import '../../../../shared/widgets/mobo/mobo_loader.dart';
import '../../../widgets/mo_page_error.dart';
import '../bloc/mo_form/mo_form_state.dart';
import '../widgets/mo_table_card.dart';
import '../../../../shared/widgets/safe_scaffold.dart';

/// Full-screen page displaying the list of unbuild orders related to a Manufacturing Order (MO).
///
/// Shows a horizontal-scrollable `DataTable` with the following columns:
/// • Reference
/// • Product
/// • Bill of Material
/// • Manufacturing Order
/// • Lot/Serial Number
/// • Quantity
/// • Company
/// • Status (with colored background: green for done, orange for draft, grey otherwise)
///
/// Supports dark/light theme.
/// Includes back button in AppBar.
/// Assumes `unbuildOrders` contains Odoo-style records from `mrp.unbuild` model.
class UnbuildPage extends StatelessWidget {
  final List<dynamic> unbuildOrders;

  /// Why the unbuild orders could not be loaded, or null when they were. Shown
  /// with a Retry button in place of an empty table; a list loaded before
  /// stays, with a notice above it.
  final String? loadError;

  /// Loads them again.
  final VoidCallback? onRetry;

  /// They are being loaded again.
  final bool isLoading;

  const UnbuildPage({
    super.key,
    required this.unbuildOrders,
    this.loadError,
    this.onRetry,
    this.isLoading = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return SafeScaffold(
      backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
      appBar: AppBar(
        elevation: 0,
        backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
        title: Text(
          'Unbuild Orders',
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
      body: _buildBody(isDark),
    );
  }

  Widget _buildBody(bool isDark) {
    final error = loadError;
    if (error == null) return _buildTable(isDark);
    if (unbuildOrders.isEmpty) {
      if (isLoading) return const Center(child: MoboLoader());
      return BomStateView.error(
        title: MoFormSection.unbuilds.loadFailedTitle,
        message: error,
        onAction: onRetry ?? () {},
      );
    }
    return Column(
      children: [
        MoOutOfDateNotice(onRetry: isLoading ? null : onRetry),
        Expanded(child: _buildTable(isDark)),
      ],
    );
  }

  Widget _buildTable(bool isDark) {
    return SingleChildScrollView(
      child: MoTableCard(
        title: 'Unbuild Orders',
        child: buildCleanDataTable(
          isDark: isDark,
          columns: const [
            DataColumn(label: Text('Reference')),
            DataColumn(label: Text('Product')),
            DataColumn(label: Text('Bill of Material')),
            DataColumn(label: Text('Manufacturing Order')),
            DataColumn(label: Text('Lot/Serial Number')),
            DataColumn(label: Text('Quantity')),
            DataColumn(label: Text('Company')),
            DataColumn(label: Text('Status')),
          ],

          // ─── Table Rows ─────────────────────────────────────────────────
          rows: unbuildOrders.map((item) {
            return DataRow(
              cells: [
                DataCell(Text(item['name']?.toString() ?? 'N/A')),
                DataCell(
                  Text(
                    item['product_id'] is List
                        ? (item['product_id'][1]?.toString() ?? 'N/A')
                        : 'N/A',
                  ),
                ),
                DataCell(
                  Text(
                    item['bom_id'] is List
                        ? (item['bom_id'][1]?.toString() ?? 'N/A')
                        : 'N/A',
                  ),
                ),
                DataCell(
                  Text(
                    item['mo_id'] is List
                        ? (item['mo_id'][1]?.toString() ?? 'N/A')
                        : 'N/A',
                  ),
                ),
                DataCell(
                  Text(
                    item['lot_id'] is List
                        ? (item['lot_id'][1]?.toString() ?? 'N/A')
                        : 'N/A',
                  ),
                ),
                DataCell(Text(item['product_qty']?.toString() ?? 'N/A')),
                DataCell(
                  Text(
                    item['company_id'] is List
                        ? (item['company_id'][1]?.toString() ?? 'N/A')
                        : 'N/A',
                  ),
                ),
                DataCell(
                  buildStatusPill(
                    (item['state'] == 'done')
                        ? 'Done'
                        : (item['state'] == 'draft')
                        ? 'Draft'
                        : item['state']?.toString() ?? 'N/A',
                    (item['state'] == 'done')
                        ? Colors.green
                        : (item['state'] == 'draft')
                        ? Colors.orange
                        : Colors.grey,
                    isDark,
                  ),
                ),
              ],
            );
          }).toList(),
        ),
      ),
    );
  }
}
