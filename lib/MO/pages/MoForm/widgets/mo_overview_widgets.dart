import 'package:flutter/material.dart';
import '../models/mo_work_order.dart';
import '../models/stock_move.dart';
import '../service/mo_form_service.dart';
import 'package:intl/intl.dart';
import 'status_chip.dart';
import 'mo_table_card.dart';

/// Builds the header summary card widget for the MO Overview page.
///
/// This card displays:
/// • MO name/title
/// • Produced product name + status chip
/// • Ordered quantity
/// • Unit cost of the main product
/// • Total estimated MO cost (based on component availability or to-consume qty)
/// • Total real cost (based on to-consume qty)
/// • Expected receipt/finish date (formatted)
///
/// Fetches the unit costs of the produced product and the components from
/// Odoo, in one request.
/// Uses dark/light theme awareness for styling.
Future<Widget> buildHeaderCard(
  bool isDark,
  List<dynamic> moItem,
  List<StockMove> moveProducts,
  List<MoWorkOrder> workOrders,
) async {
  final odooMoService = MoFormService();
  await odooMoService.initializeClient();

  // The cost of the produced product and of every component, in one request.
  final mainProductId = moItem[0]['product_id'][0] as int?;
  final unitCosts = await odooMoService.loadUnitCosts([
    mainProductId,
    for (final product in moveProducts) product.productId?[0] as int?,
  ]);
  final mainUnitCost = unitCosts[mainProductId] ?? 0.0;

  // ─── Calculate total costs ──────────────────────────────────────────────
  double totalMoCost = 0;
  double totalRealCost = 0;

  for (var product in moveProducts) {
    double unitCost = unitCosts[product.productId?[0]] ?? 0.0;

    // MO cost: use available qty if present, else planned to-consume
    double moCost = (product.availability != null && product.availability! > 0)
        ? product.availability! * unitCost
        : unitCost * (product.toConsume ?? 0.0);

    // Real cost: always based on to-consume (planned consumption)
    double realCost = unitCost * (product.toConsume ?? 0.0);

    totalMoCost += moCost;
    totalRealCost += realCost;
  }

  // ─── Format expected finish/receipt date ────────────────────────────────
  String formattedDate;
  if (moItem[0]['date_finished'] != null) {
    final rawDateFinished = moItem[0]['date_finished'];
    DateTime parsedDateFinished = DateTime.parse(
      "${rawDateFinished}Z",
    ).toLocal();
    formattedDate = DateFormat('MM/dd/yyyy').format(parsedDateFinished);
  } else {
    formattedDate = '-';
  }

  return MoTableCard(
    title: moItem[0]['name'] ?? 'Item Name',
    trailing: buildStatusMrp(moItem[0]['state'], isDark),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Produced product name
        Text(
          moItem[0]['product_id'][1] ?? '',
          style: TextStyle(
            fontSize: 16,
            color: isDark ? Colors.white : Colors.black87,
          ),
        ),
        const SizedBox(height: 16),

        // Quantity + Unit Cost
        Row(
          children: [
            Expanded(
              child: RichText(
                text: TextSpan(
                  style: TextStyle(
                    fontSize: 16,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                  children: [
                    TextSpan(
                      text: 'Quantity: ',
                      style: TextStyle(
                        fontSize: 16,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                    TextSpan(
                      text: '${moItem[0]['product_qty'] ?? 0}',
                      style: TextStyle(
                        fontSize: 16,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: RichText(
                text: TextSpan(
                  style: TextStyle(
                    fontSize: 16,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                  children: [
                    TextSpan(
                      text: 'Unit Cost: ',
                      style: TextStyle(
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                    TextSpan(
                      text: mainUnitCost.toStringAsFixed(2),
                      style: TextStyle(
                        fontWeight: FontWeight.normal,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),

        // Total MO Cost + Real Cost
        Row(
          children: [
            Expanded(
              child: RichText(
                text: TextSpan(
                  style: TextStyle(
                    fontSize: 16,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                  children: [
                    TextSpan(
                      text: 'MO Cost: ',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                    TextSpan(
                      text: totalMoCost.toStringAsFixed(2),
                      style: TextStyle(
                        fontWeight: FontWeight.normal,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: RichText(
                text: TextSpan(
                  style: TextStyle(
                    fontSize: 16,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                  children: [
                    TextSpan(
                      text: 'Real Cost: ',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                    TextSpan(
                      text: totalRealCost.toStringAsFixed(2),
                      style: TextStyle(
                        fontWeight: FontWeight.normal,
                        color: isDark ? Colors.white : Colors.black87,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),

        // Expected Receipt / Finish Date
        RichText(
          text: TextSpan(
            style: TextStyle(
              fontSize: 16,
              color: isDark ? Colors.white : Colors.black87,
            ),
            children: [
              TextSpan(
                text: 'Receipt: ',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: isDark ? Colors.white : Colors.black,
                ),
              ),
              TextSpan(
                text: "Expected $formattedDate",
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Colors.orange,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// Builds the horizontal-scrollable material/components table for the MO Overview page.
///
/// Displays:
/// • Header row: Description, Status, Quantity, Unit Cost, MO Cost, Real Cost
/// • One row per component (stock move)
/// • Operations section (work orders) with status chips and durations
/// • Total row with aggregated costs and operation hours
///
/// Fetches the unit costs of the components from Odoo, in one request.
/// Calculates MO cost (availability-aware) and real cost (planned consumption).
Future<Widget> buildMaterialTable(
  bool isDark,
  List<StockMove> moveProducts,
  List<MoWorkOrder> workOrders,
) async {
  final odooMoService = MoFormService();
  await odooMoService.initializeClient();

  // The cost of every component, in one request.
  final unitCosts = await odooMoService.loadUnitCosts([
    for (final product in moveProducts) product.productId?[0] as int?,
  ]);

  // ─── Prepare component rows ─────────────────────────────────────────────
  List<Map<String, dynamic>> materialsData = [];
  double totalMoCost = 0;
  double totalRealCost = 0;

  // ─── Calculate total operation time (in hours) ──────────────────────────
  double totalOperationQuantity = 0;

  for (var product in moveProducts) {
    double unitCost = unitCosts[product.productId?[0]] ?? 0.0;

    // MO cost prefers available qty if present
    double moCost = (product.availability != null && product.availability! > 0)
        ? product.availability! * unitCost
        : unitCost * (product.toConsume ?? 0.0);
    double realCost = unitCost * (product.toConsume ?? 0.0);

    totalMoCost += moCost;
    totalRealCost += realCost;

    materialsData.add({
      'description': product.productId?[1] ?? 'Unnamed Product',
      'quantity': product.toConsume ?? 0.0,
      'unitCost': unitCost,
      'moCost': moCost,
      'realCost': realCost,
    });
  }
  for (var operation in workOrders) {
    final opQuantityStr = operation.formattedDuration;
    final parts = opQuantityStr.split(':');

    if (parts.length == 2) {
      final hours = double.tryParse(parts[0]) ?? 0.0;
      final minutes = double.tryParse(parts[1]) ?? 0.0;

      totalOperationQuantity += hours + (minutes / 60);
    }
  }
  final headTextStyle = TextStyle(
    fontWeight: FontWeight.w600,
    fontSize: 13,
    color: isDark ? Colors.white : Colors.black87,
  );
  final dataTextStyle = TextStyle(
    fontSize: 13,
    color: isDark ? Colors.white70 : Colors.black87,
  );
  final sectionHeaderColor = isDark ? Colors.grey[800] : Colors.grey[100];

  return MoTableCard(
    title: 'Components & Operations',
    child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      // Same outlined frame and grid rules as every other MO table. This one
      // stays a raw Table rather than buildCleanDataTable because its section
      // header rows are interleaved with the data rows, which DataTable can't
      // express.
      child: tableGridFrame(
        isDark: isDark,
        child: Table(
          columnWidths: const {
            0: FixedColumnWidth(200),
            1: FixedColumnWidth(180),
            2: FixedColumnWidth(100),
            3: FixedColumnWidth(100),
            4: FixedColumnWidth(100),
            5: FixedColumnWidth(100),
          },
          border: tableGridInsideBorder(isDark),
          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
          children: [
            // ─── Header Row (only if there are materials) ─────────────────────
            if (materialsData.isNotEmpty)
              TableRow(
                decoration: BoxDecoration(color: sectionHeaderColor),
                children: [
                  Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Text('Description', style: headTextStyle),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Text('Status', style: headTextStyle),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Text('Quantity', style: headTextStyle),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Text('Unit Cost', style: headTextStyle),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Text('MO Cost', style: headTextStyle),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Text('Real Cost', style: headTextStyle),
                  ),
                ],
              ),

            // ─── Component Rows ─────────────────────────────────────────────────
            ...materialsData.map(
              (data) => TableRow(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Text(data['description'], style: dataTextStyle),
                  ),
                  const Padding(padding: EdgeInsets.all(8.0), child: Text('')),
                  Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Text(
                      data['quantity'].toStringAsFixed(2),
                      style: dataTextStyle,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Text(
                      data['unitCost'].toStringAsFixed(2),
                      style: dataTextStyle,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Text(
                      data['moCost'].toStringAsFixed(2),
                      style: dataTextStyle,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Text(
                      data['realCost'].toStringAsFixed(2),
                      style: dataTextStyle,
                    ),
                  ),
                ],
              ),
            ),

            // ─── Operations Section Header ──────────────────────────────────────
            if (workOrders.isNotEmpty)
              TableRow(
                decoration: BoxDecoration(color: sectionHeaderColor),
                children: [
                  Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Text(
                      'Operations',
                      style: headTextStyle.copyWith(fontSize: 14),
                    ),
                  ),
                  const Padding(padding: EdgeInsets.all(8.0), child: Text('')),
                  const Padding(padding: EdgeInsets.all(8.0), child: Text('')),
                  const Padding(padding: EdgeInsets.all(8.0), child: Text('')),
                  const Padding(padding: EdgeInsets.all(8.0), child: Text('')),
                  const Padding(padding: EdgeInsets.all(8.0), child: Text('')),
                ],
              ),

            // ─── Work Order Rows ────────────────────────────────────────────────
            ...workOrders.map(
              (operation) => TableRow(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Text(
                      operation.operation ?? 'Unnamed Operation',
                      style: dataTextStyle,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Text(operation.state ?? ""),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Text(
                      operation.formattedDuration,
                      style: dataTextStyle,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Text(
                      operation.costsHour?.toStringAsFixed(2) ?? '0.00',
                      style: dataTextStyle,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Text('-', style: dataTextStyle),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(8.0),
                    child: Text('-', style: dataTextStyle),
                  ),
                ],
              ),
            ),

            // ─── Total Row ──────────────────────────────────────────────────────
            TableRow(
              decoration: BoxDecoration(color: sectionHeaderColor),
              children: [
                Padding(
                  padding: const EdgeInsets.all(8.0),
                  child: Text('Total', style: headTextStyle),
                ),
                const Padding(padding: EdgeInsets.all(8.0), child: Text('')),
                Padding(
                  padding: const EdgeInsets.all(8.0),
                  child: Text(
                    totalOperationQuantity.toStringAsFixed(2),
                    style: headTextStyle,
                  ),
                ),
                const Padding(padding: EdgeInsets.all(8.0), child: Text('')),
                Padding(
                  padding: const EdgeInsets.all(8.0),
                  child: Text(
                    totalMoCost.toStringAsFixed(2),
                    style: headTextStyle,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(8.0),
                  child: Text(
                    totalRealCost.toStringAsFixed(2),
                    style: headTextStyle,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}
