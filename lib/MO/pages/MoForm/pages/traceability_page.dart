import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:intl/intl.dart';
import '../bloc/traceability/traceability_bloc.dart';
import '../bloc/traceability/traceability_event.dart';
import '../bloc/traceability/traceability_state.dart';
import '../models/stock_move.dart';
import '../../../widgets/mo_page_error.dart';
import '../../../widgets/shimmer_table_loading.dart';
import '../widgets/mo_table_card.dart';
import '../../../../shared/widgets/safe_scaffold.dart';

/// Full-screen traceability report page for a Manufacturing Order (MO).
///
/// Displays a horizontal-scrollable `DataTable` showing the full traceability chain:
/// • MO-level produced item row (with lot/serial if available)
/// • One row per component/raw material move
/// • Expandable sub-row for inventory adjustment/stock effect (when expanded)
///
/// Uses `TraceabilityBloc` to load detailed move line information (especially lot/serial numbers).
/// Supports dark/light theme, includes back button, and handles loading/error states.
class TraceabilityPage extends StatelessWidget {
  final List<dynamic> moItem;
  final List<StockMove> moveProducts;

  const TraceabilityPage({
    super.key,
    required this.moItem,
    required this.moveProducts,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return BlocProvider(
      // Initialize bloc with MO and moves data
      create: (_) =>
          TraceabilityBloc(moItem: moItem, moveProducts: moveProducts)
            ..add(LoadTraceabilityEvent()),
      child: SafeScaffold(
        backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
        appBar: AppBar(
          elevation: 0,
          backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
          title: Text(
            'Traceability Report',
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
        body: BlocBuilder<TraceabilityBloc, TraceabilityState>(
          builder: (context, state) {
            if (state is TraceabilityLoading) {
              return const MoTablePageShimmer(columns: 4);
            } else if (state is TraceabilityError) {
              return MoPageError(state.message);
            } else if (state is TraceabilityLoaded) {
              return TraceabilityDataTable(
                moItem: moItem,
                moveProducts: moveProducts,
                productDetails: state.productDetails,
                moveLines: state.moveLines,
                producedLot: state.producedLot,
              );
            }
            return const SizedBox.shrink();
          },
        ),
      ),
    );
  }
}

/// Expandable `DataTable` widget that displays traceability information for the MO.
///
/// Features:
/// • First row: MO produced item (with lot/serial if available)
/// • One row per component move, with expand/collapse icon
/// • When expanded: shows inventory adjustment/stock effect row
/// • Horizontal scrolling for wide content
/// • Dark/light theme support
class TraceabilityDataTable extends StatefulWidget {
  final List<dynamic> moItem;
  final List<StockMove> moveProducts;
  final List<dynamic> productDetails;
  final List<dynamic> moveLines;

  /// Name of the lot/serial the order produced (see `producedLotLabel`).
  final String producedLot;

  const TraceabilityDataTable({
    super.key,
    required this.moItem,
    required this.moveProducts,
    required this.productDetails,
    required this.moveLines,
    this.producedLot = '-',
  });

  @override
  State<TraceabilityDataTable> createState() => _TraceabilityDataTableState();
}

class _TraceabilityDataTableState extends State<TraceabilityDataTable> {
  /// Tracks which component rows are expanded (shows inventory adjustment sub-row)
  late List<bool> isExpanded;

  @override
  void initState() {
    super.initState();

    // Initialize all rows as collapsed
    isExpanded = List.filled(widget.moveProducts.length, false);
  }

  /// Lot/serial name of a move's first move line, or '-' when none is set.
  ///
  /// Odoo reports an empty many2one as `false`, which must not be shown.
  String _lotLabel(dynamic moveLine) {
    if (moveLine is! List || moveLine.isEmpty) return '-';
    final lot = moveLine[0]['lot_id'];
    if (lot is List && lot.length > 1) return lot[1].toString();
    return '-';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // ─── Build table rows ─────────────────────────────────────────────────
    List<DataRow> dataRows = [];

    // Odoo returns `false` for an unset date, which must show as '-'.
    final rawDate = widget.moItem[0]['date_finished'];
    final parsedDate = rawDate is String
        ? DateTime.tryParse("${rawDate}Z")?.toLocal()
        : null;
    final String formattedDate = parsedDate != null
        ? DateFormat('MM/dd/yyyy HH:mm:ss').format(parsedDate)
        : '-';

    // 1. MO-level produced item row (always shown)
    dataRows.add(
      DataRow(
        cells: [
          DataCell(
            Text(
              widget.moItem[0]['name'] ?? '-',
              style: TextStyle(
                fontWeight: FontWeight.w500,
                color: isDark ? Colors.white : Colors.black,
              ),
            ),
          ),
          DataCell(
            Text(
              widget.productDetails.isNotEmpty
                  ? widget.productDetails[0]['name'] ?? '-'
                  : '-',
              style: TextStyle(
                fontWeight: FontWeight.w500,
                color: isDark ? Colors.white : Colors.black,
              ),
            ),
          ),
          DataCell(
            Text(
              formattedDate,
              style: TextStyle(
                fontWeight: FontWeight.w500,
                color: isDark ? Colors.white : Colors.black,
              ),
            ),
          ),
          DataCell(
            Text(
              widget.producedLot,
              style: TextStyle(
                fontWeight: FontWeight.w500,
                color: isDark ? Colors.white : Colors.black,
              ),
            ),
          ),
          DataCell(
            Text(
              'Production',
              style: TextStyle(
                fontWeight: FontWeight.w500,
                color: isDark ? Colors.white : Colors.black,
              ),
            ),
          ),
          DataCell(
            Text(
              widget.moItem[0]['location_dest_id'] is List
                  ? (widget.moItem[0]['location_dest_id'][1] ?? '-')
                  : '-',
              style: TextStyle(
                fontWeight: FontWeight.w500,
                color: isDark ? Colors.white : Colors.black,
              ),
            ),
          ),
          DataCell(
            Text(
              widget.moItem[0]['product_qty'].toString(),
              style: TextStyle(
                fontWeight: FontWeight.w500,
                color: isDark ? Colors.white : Colors.black,
              ),
            ),
          ),
        ],
      ),
    );

    // 2. Component move rows (expandable)
    for (int i = 0; i < widget.moveProducts.length; i++) {
      final move = widget.moveProducts[i];
      final moveLine = widget.moveLines.length > i ? widget.moveLines[i] : null;

      dataRows.add(
        DataRow(
          cells: [
            // Expand/collapse icon
            DataCell(
              IconButton(
                icon: Icon(
                  isExpanded[i]
                      ? Icons.keyboard_arrow_up
                      : Icons.keyboard_arrow_down,
                ),
                onPressed: () {
                  setState(() {
                    isExpanded[i] = !isExpanded[i];
                  });
                },
              ),
            ),
            DataCell(Text(move.productId?[1] ?? '-')),
            DataCell(Text(formattedDate)),
            DataCell(Text(_lotLabel(moveLine))),
            DataCell(Text(move.locationId?[1] ?? '-')),
            DataCell(Text(move.locationDestId?[1] ?? '-')),
            DataCell(Text(move.quantity.toString())),
          ],
        ),
      );

      // ─── Expanded inventory adjustment row ──────────────────────────────
      if (isExpanded[i]) {
        dataRows.add(
          DataRow(
            cells: [
              const DataCell(Text('')),
              DataCell(Text('Inventory Adjustment')),

              DataCell(Text(formattedDate)),
              DataCell(Text(_lotLabel(moveLine))),
              const DataCell(Text("Inventory adjustment")),
              const DataCell(Text('Stock')),
              DataCell(
                Text(
                  ((move.productVirtualAvailable ?? 0) + (move.quantity ?? 0))
                      .toString(),
                ),
              ),
            ],
          ),
        );
      }
    }

    return SingleChildScrollView(
      child: MoTableCard(
        title: 'Traceability Report',
        child: buildCleanDataTable(
          isDark: isDark,
          columns: const [
            DataColumn(label: Text('Reference')),
            DataColumn(label: Text('Product')),
            DataColumn(label: Text('Date')),
            DataColumn(label: Text('Lot/Serial #')),
            DataColumn(label: Text('From')),
            DataColumn(label: Text('To')),
            DataColumn(label: Text('Quantity')),
          ],
          rows: dataRows,
        ),
      ),
    );
  }
}
