import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../MO/pages/MoForm/widgets/mo_form/pill_tab_bar.dart';
import '../../MO/pages/MoForm/widgets/mo_table_card.dart';
import '../../globals.dart';
import '../model/bom_models.dart';

/// The Components, Operations and By-products of a bill of materials, drawn
/// the way the manufacturing order draws its own Components and Work Orders:
/// pill tabs over one card, a heading with a grey *Add* button, a clean data
/// table for the components, cards for the operations (which become the work
/// orders) and a centred empty state with its own call to action.
///
/// Shared by the detail screen (read-only) and the form (editable), so the two
/// cannot drift apart — a section is editable when it is given callbacks.

/// One tab of a [BomTabsCard].
class BomTab {
  final String label;
  final Widget content;

  const BomTab({required this.label, required this.content});
}

/// Pill tabs and the card under them — `PillTabBar` and the same card chrome as
/// the manufacturing order's Components / Work Orders tabs.
///
/// Unlike there, the card is as tall as its content instead of a fixed 300
/// logical pixels, since a bill of materials can have any number of rows.
class BomTabsCard extends StatelessWidget {
  final List<BomTab> tabs;

  const BomTabsCard({super.key, required this.tabs});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (tabs.isEmpty) return const SizedBox.shrink();

    return DefaultTabController(
      // A different set of tabs is a different controller: the by-products tab
      // appears and goes with the BoM type.
      key: ValueKey(tabs.map((tab) => tab.label).join('|')),
      length: tabs.length,
      child: Builder(
        builder: (context) {
          final controller = DefaultTabController.of(context);

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Scrolls sideways where three pills do not fit a narrow phone.
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: PillTabBar(tabs: [for (final tab in tabs) tab.label]),
                ),
              ),
              Container(
                margin: const EdgeInsets.only(top: 8),
                decoration: BoxDecoration(
                  color: isDark ? Colors.grey[850] : Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: [
                    BoxShadow(
                      color: isDark
                          ? Colors.black.withValues(alpha: 0.18)
                          : Colors.black.withValues(alpha: 0.06),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Padding(
                  padding: const EdgeInsets.all(3),
                  child: AnimatedBuilder(
                    animation: controller,
                    builder: (context, _) => tabs[controller.index].content,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// The heading of a tab, with the grey *Add* button at its end once there is
/// something to add to (an empty tab has its own call to action instead, so
/// there is always exactly one way to add on screen).
class _TabHeading extends StatelessWidget {
  final String title;
  final VoidCallback? onAdd;

  const _TabHeading({required this.title, this.onAdd});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
                color: isDark ? Colors.white : Colors.black87,
              ),
            ),
          ),
          if (onAdd != null)
            OutlinedButton.icon(
              onPressed: onAdd,
              icon: Icon(
                HugeIcons.strokeRoundedPackageAdd,
                size: 18,
                color: AppStyle.primaryColor,
              ),
              label: Text(
                'Add',
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: AppStyle.primaryColor,
                ),
              ),
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: AppStyle.primaryColor),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// What a tab shows when it has no rows: a round icon, what is missing, and —
/// where rows can be added — the button that adds the first.
class BomEmptyTab extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final String? addLabel;
  final VoidCallback? onAdd;

  /// The key of the add button, for a screen that has to find it.
  final Key? addKey;

  /// Space around the box: a tab sits it inside a padded card, a section card
  /// pads its own content and takes none.
  final EdgeInsetsGeometry margin;

  const BomEmptyTab({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.addLabel,
    this.onAdd,
    this.addKey,
    this.margin = const EdgeInsets.fromLTRB(12, 0, 12, 12),
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final label = addLabel;

    return Container(
      margin: margin,
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 12),
      width: double.infinity,
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.05)
            : Colors.grey.shade100,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? Colors.white12 : Colors.grey.shade300,
        ),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.06)
                    : Colors.grey.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(
                icon,
                size: 32,
                color: isDark ? Colors.white38 : Colors.grey.shade400,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white70 : Colors.grey.shade700,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: isDark ? Colors.white38 : Colors.grey.shade500,
              ),
            ),
            if (label != null && onAdd != null) ...[
              const SizedBox(height: 16),
              ElevatedButton.icon(
                key: addKey,
                onPressed: onAdd,
                icon: Icon(
                  HugeIcons.strokeRoundedPackageAdd,
                  size: 18,
                  color: isDark ? Colors.white : Colors.black87,
                ),
                label: Text(
                  label,
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: isDark ? Colors.grey[700] : Colors.grey[200],
                  elevation: 0,

                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 12,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// A product cell: the name, and small notes under it.
class _ProductCell extends StatelessWidget {
  final String name;
  final List<String> notes;

  const _ProductCell(this.name, {this.notes = const []});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          name.isEmpty ? '-' : name,
          style: const TextStyle(fontWeight: FontWeight.w500),
        ),
        if (notes.isNotEmpty)
          Text(
            notes.join(' · '),
            style: TextStyle(
              fontSize: 11,
              color: isDark ? Colors.white54 : Colors.black45,
            ),
          ),
      ],
    );
  }
}

/// The Components tab: a clean data table of product, quantity and unit.
///
/// Editable when [onAdd] / [onEdit] are given: tapping a row edits it, as in
/// the manufacturing order.
class BomComponentsTab extends StatelessWidget {
  final List<BomComponent> components;

  final VoidCallback? onAdd;
  final ValueChanged<int>? onEdit;

  /// A problem with the rows, shown under the table.
  final String? problem;

  const BomComponentsTab({
    super.key,
    required this.components,
    this.onAdd,
    this.onEdit,
    this.problem,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final editable = onAdd != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TabHeading(
          title: 'Components',
          onAdd: editable && components.isNotEmpty ? onAdd : null,
        ),
        if (components.isEmpty)
          BomEmptyTab(
            icon: Icons.inventory_2_outlined,
            title: 'No components yet',
            subtitle: editable
                ? 'Add the products this bill of materials consumes'
                : 'This bill of materials consumes nothing yet',
            addLabel: editable ? 'Add Component' : null,
            onAdd: onAdd,
          )
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: buildCleanDataTable(
              isDark: isDark,
              columns: [
                const DataColumn(label: Text('Product')),
                const DataColumn(label: Text('Quantity'), numeric: true),
                const DataColumn(label: Text('Unit')),
              ],
              rows: [
                for (var i = 0; i < components.length; i++)
                  _row(components[i], i),
              ],
            ),
          ),
        if (problem case final text?) _Problem(text),
      ],
    );
  }

  DataRow _row(BomComponent component, int index) {
    final callback = onEdit;
    void edit() => callback?.call(index);

    return DataRow(
      cells: [
        DataCell(
          _ProductCell(
            component.productName,
            notes: [
              if (component.hasSubBom) 'Sub-assembly',
              if (component.operationName.isNotEmpty)
                'Consumed in ${component.operationName}',
            ],
          ),
          onTap: callback == null ? null : edit,
        ),
        DataCell(
          Text(formatTableQuantity(component.quantity)),
          onTap: callback == null ? null : edit,
        ),
        DataCell(
          Text(component.uomName.isEmpty ? '-' : component.uomName),
          onTap: callback == null ? null : edit,
        ),
      ],
    );
  }
}

/// The By-products tab: product, quantity and the share of the cost it takes.
class BomByproductsTab extends StatelessWidget {
  final List<BomByproduct> byproducts;
  final VoidCallback? onAdd;
  final ValueChanged<int>? onEdit;
  final String? problem;

  const BomByproductsTab({
    super.key,
    required this.byproducts,
    this.onAdd,
    this.onEdit,
    this.problem,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final editable = onAdd != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TabHeading(
          title: 'By-products',
          onAdd: editable && byproducts.isNotEmpty ? onAdd : null,
        ),
        if (byproducts.isEmpty)
          BomEmptyTab(
            icon: Icons.recycling_outlined,
            title: 'No by-products yet',
            subtitle: editable
                ? 'Add what else this bill of materials produces'
                : 'This bill of materials produces nothing else',
            addLabel: editable ? 'Add By-product' : null,
            onAdd: onAdd,
          )
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: buildCleanDataTable(
              isDark: isDark,
              columns: [
                const DataColumn(label: Text('Product')),
                const DataColumn(label: Text('Quantity'), numeric: true),
                const DataColumn(label: Text('Unit')),
                const DataColumn(label: Text('Cost Share (%)'), numeric: true),
              ],
              rows: [
                for (var i = 0; i < byproducts.length; i++)
                  _row(byproducts[i], i),
              ],
            ),
          ),
        if (problem case final text?) _Problem(text),
      ],
    );
  }

  DataRow _row(BomByproduct byproduct, int index) {
    final callback = onEdit;
    void edit() => callback?.call(index);

    return DataRow(
      cells: [
        DataCell(
          _ProductCell(byproduct.productName),
          onTap: callback == null ? null : edit,
        ),
        DataCell(
          Text(formatTableQuantity(byproduct.quantity)),
          onTap: callback == null ? null : edit,
        ),
        DataCell(
          Text(byproduct.uomName.isEmpty ? '-' : byproduct.uomName),
          onTap: callback == null ? null : edit,
        ),
        DataCell(
          Text(formatTableQuantity(byproduct.costShare)),
          onTap: callback == null ? null : edit,
        ),
      ],
    );
  }
}

/// The Operations tab: one card per operation, like the manufacturing order's
/// Work Orders — an operation becomes a work order on every order made from the
/// bill of materials.
class BomOperationsTab extends StatelessWidget {
  final List<BomOperation> operations;
  final VoidCallback? onAdd;
  final ValueChanged<int>? onEdit;
  final String? problem;

  const BomOperationsTab({
    super.key,
    required this.operations,
    this.onAdd,
    this.onEdit,
    this.problem,
  });

  @override
  Widget build(BuildContext context) {
    final editable = onAdd != null;
    final edit = onEdit;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _TabHeading(
          title: 'Operations',
          onAdd: editable && operations.isNotEmpty ? onAdd : null,
        ),
        if (operations.isEmpty)
          BomEmptyTab(
            icon: Icons.engineering_outlined,
            title: 'No operations yet',
            subtitle: editable
                ? 'Add operations to define the manufacturing process'
                : 'Orders made from this bill of materials have no work orders',
            addLabel: editable ? 'Add Operation' : null,
            onAdd: onAdd,
          )
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: Column(
              // Full width: a column centres what it holds, which left each
              // card as wide as its text, floating in the middle.
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < operations.length; i++)
                  _OperationCard(
                    operation: operations[i],
                    onTap: edit == null ? null : () => edit(i),
                  ),
              ],
            ),
          ),
        if (problem case final text?) _Problem(text),
      ],
    );
  }
}

/// One operation, drawn like a work order card of the manufacturing order:
/// "Operation: …" in the brand colour, then the work center and the expected
/// duration.
class _OperationCard extends StatelessWidget {
  final BomOperation operation;
  final VoidCallback? onTap;

  const _OperationCard({required this.operation, this.onTap});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final muted = TextStyle(
      fontWeight: FontWeight.w400,
      fontSize: 14,
      color: isDark ? Colors.white70 : Colors.black54,
    );

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          width: 0.5,
          color: isDark ? Colors.grey.shade700 : Colors.grey.shade300,
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF000000).withValues(alpha: 0.04),
            offset: const Offset(0, 4),
            blurRadius: 20,
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Operation: ${operation.name}',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: AppStyle.primaryColor,
                    fontSize: 16,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Work Center: '
                  '${operation.workcenterName.isEmpty ? '-' : operation.workcenterName}',
                  style: muted,
                ),
                const SizedBox(height: 4),
                Text(
                  'Expected Duration: ${formatClock(operation.durationMinutes)}',
                  style: muted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Problem extends StatelessWidget {
  final String text;

  const _Problem(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Text(
        text,
        style: const TextStyle(color: Colors.red, fontSize: 12, height: 1.3),
      ),
    );
  }
}
