import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../BoM/model/bom_models.dart' show formatTableQuantity;
import '../../BoM/widgets/bom_fields.dart';
import '../../BoM/widgets/bom_sections.dart' show BomEmptyTab;
import '../../MO/pages/MoForm/widgets/mo_table_card.dart';
import '../../globals.dart';
import '../model/work_center_models.dart';

/// The Product Capacities of a work center as a table — product, capacity,
/// unit, setup and cleanup time — drawn like the Components table of a bill of
/// materials or a manufacturing order.
///
/// One widget for the detail screen (read-only) and for the form, so the two
/// cannot drift apart. It is editable when it is given [onAdd] / [onEdit]:
/// tapping a row edits it, and the Add button is in the card's heading — or, in
/// place of the table, in the empty state until there is a first row.
class WorkCenterCapacityTable extends StatelessWidget {
  final List<WorkCenterCapacity> capacities;

  final VoidCallback? onAdd;
  final ValueChanged<int>? onEdit;

  /// A problem with the rows, shown under the table.
  final String? problem;

  const WorkCenterCapacityTable({
    super.key,
    required this.capacities,
    this.onAdd,
    this.onEdit,
    this.problem,
  });

  bool get _editable => onAdd != null;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final problem = this.problem;

    return BomSectionCard(
      title: 'Product Capacities',
      // Headed as the MO form's Components: bold 18, no count.
      prominentTitle: true,
      trailing: _editable && capacities.isNotEmpty ? _addButton(isDark) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (capacities.isEmpty)
            BomEmptyTab(
              icon: HugeIcons.strokeRoundedPackage,
              title: 'No specific capacity',
              subtitle: _editable
                  ? 'The work center uses its own capacity. Add one to set it '
                        'for a product.'
                  : 'The work center uses its own capacity',
              addLabel: _editable ? 'Add Capacity' : null,
              onAdd: onAdd,
              addKey: const ValueKey('addCapacity'),
              margin: EdgeInsets.zero,
            )
          else
            buildCleanDataTable(
              isDark: isDark,
              // Five short columns: tighter than the default so a phone shows
              // as much of the row as it can before it has to scroll.
              columnSpacing: 16,
              horizontalMargin: 12,
              columns: const [
                DataColumn(label: Text('Product')),
                DataColumn(label: Text('Capacity'), numeric: true),
                DataColumn(label: Text('Unit')),
                DataColumn(label: Text('Setup'), numeric: true),
                DataColumn(label: Text('Cleanup'), numeric: true),
              ],
              rows: [
                for (var i = 0; i < capacities.length; i++)
                  _row(capacities[i], i),
              ],
            ),
          if (problem != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                problem,
                style: const TextStyle(
                  color: Colors.red,
                  fontSize: 12,
                  height: 1.3,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _addButton(bool isDark) {
    final color = AppStyle.primaryColor;

    return OutlinedButton.icon(
      key: const ValueKey('addCapacity'),
      onPressed: onAdd,
      icon: Icon(HugeIcons.strokeRoundedPackageAdd, size: 18, color: color),
      label: Text(
        'Add',
        style: TextStyle(fontWeight: FontWeight.w600, color: color),
      ),
      style: OutlinedButton.styleFrom(
        side: BorderSide(color: color),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  DataRow _row(WorkCenterCapacity row, int index) {
    final callback = onEdit;
    final VoidCallback? edit = callback == null ? null : () => callback(index);

    return DataRow(
      cells: [
        DataCell(
          // The keyed widget is what a row is found, and tapped, by.
          Text(
            row.productName.isEmpty ? 'All Products' : row.productName,
            key: ValueKey('capacityRow-$index'),
            style: const TextStyle(fontWeight: FontWeight.w500),
          ),
          onTap: edit,
        ),
        DataCell(Text(formatTableQuantity(row.capacity)), onTap: edit),
        DataCell(Text(row.uomName.isEmpty ? '-' : row.uomName), onTap: edit),
        DataCell(Text(formatWorkMinutes(row.timeStart)), onTap: edit),
        DataCell(Text(formatWorkMinutes(row.timeStop)), onTap: edit),
      ],
    );
  }
}
