import 'package:flutter/material.dart';
import '../../../../../../shared/widgets/mobo/mobo_toggle.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../../../../globals.dart';
import '../../../../widgets/mo_page_error.dart';
import '../../bloc/mo_form/mo_form_bloc.dart';
import '../../bloc/mo_form/mo_form_event.dart';
import '../../bloc/mo_form/mo_form_state.dart';
import '../../models/product.dart';
import '../../models/stock_move.dart';
import '../mo_table_card.dart';
import 'dialogs/add_product_line_dialog.dart';
import 'dialogs/component_lots_dialog.dart';
import 'dialogs/edit_product_line_dialog.dart';

/// Tab content widget displaying the list of components (stock moves / raw
/// materials) required for the Manufacturing Order.
///
/// Renders through [buildCleanDataTable] so Components reads as part of the
/// same design language as the Overview / Product Move / Traceability /
/// Unbuild tables, rather than the hand-rolled `Row` + `Expanded` grid it
/// used before. The surrounding card chrome comes from the parent tab
/// container, so no [MoTableCard] wrapper here — that would double-card it.
///
/// Features:
/// • Columns: Product, To Consume, (non-draft) Quantity/Consumed + toggle, Lot/Serial
/// • Tap a row to edit the line (opens EditProductLineDialog)
/// • A **Lot/Serial** column (when the order has tracked components) is the last
///   column and shows how many lots/serials each tracked component has
///   selected; tapping it opens their lot/serial numbers (Odoo's *Details* popup)
/// • "+ Add a line" button to create new component lines
/// • Empty state when the MO has no components yet
/// • The reason and a Retry button when they could not be loaded
/// • Conditional visibility based on MO state (draft, done, cancelled)
///
/// Odoo 19 removed the boolean "Consumed" checkbox from the MO Components list
/// (`mrp_production_views.xml` renders `picked` with `column_invisible="True"`)
/// and instead labels the numeric `quantity` column "Consumed". This widget
/// mirrors that: on 19+ the toggle column is dropped and the quantity column is
/// titled "Consumed"; on older servers the previous two-column layout stays.
class ProductTableWidget extends StatelessWidget {
  final List<StockMove> moveProducts;
  final bool isDraft;
  final bool isDone;
  final bool isCancel;
  final List<Product> products;

  /// Major version of the connected Odoo server (e.g. 17, 18, 19).
  /// `0` when unknown — treated as pre-19 so the toggle keeps showing.
  final int serverMajorVersion;

  /// Callback when user taps a product row to edit it
  final Function(StockMove, int) onProductTapped;

  /// Callback to trigger showing the add line dialog
  final Function() onAddProductLine;

  /// Callback when user toggles the "Consumed" switch.
  /// Unused on Odoo 19+, where the toggle column is not rendered.
  final Function(int, bool) onConsumeUpdated;

  /// Why the components could not be loaded, or null when they were. Shown
  /// instead of the empty state: the order may well have components.
  final String? loadError;

  /// Loads the order again, from the Retry button under [loadError].
  final VoidCallback? onRetry;

  const ProductTableWidget({
    super.key,
    required this.moveProducts,
    required this.isDraft,
    required this.isDone,
    required this.isCancel,
    required this.products,
    required this.onProductTapped,
    required this.onAddProductLine,
    required this.onConsumeUpdated,
    this.serverMajorVersion = 0,
    this.loadError,
    this.onRetry,
  });

  /// Odoo 19 dropped the boolean Consumed column from MO components.
  bool get _showPickedToggle => serverMajorVersion < 19;

  /// The Lot/Serial column appears once there is something to pick: at least
  /// one tracked component, and an order that is past draft (nothing is
  /// reserved before it is confirmed) and not cancelled.
  bool get _showLotColumn =>
      !isDraft && !isCancel && moveProducts.any((move) => move.isTracked);

  /// On 19+ the quantity column carries the "Consumed" label itself.
  String get _quantityColumnLabel =>
      _showPickedToggle ? "Quantity" : "Consumed";

  /// Quantities render to two decimals like every other MO table, so a row
  /// reads "10.00" rather than Dart's raw "10.0".
  String _qty(double? value) => (value ?? 0).toStringAsFixed(2);

  /// The app's brand switch, the same in both themes.
  Widget _buildModernSwitch(
    BuildContext context,
    bool value,
    Function(bool) onChanged,
    bool isDark,
  ) {
    return MoboToggle(value: value, onChanged: onChanged);
  }

  /// Opens the lot/serial numbers of a tracked component, then re-reads the
  /// order so the table shows the quantities the lots add up to.
  Future<void> _openLotsDialog(BuildContext context, StockMove move) async {
    final bloc = context.read<MoFormBloc>();
    if (bloc.state.moItem.isEmpty) return;
    final moId = int.parse(bloc.state.moItem[0]['id'].toString());

    await showComponentLotsDialog(
      context,
      move: move,
      moId: moId,
      readOnly: isDone || isCancel,
    );
    if (!bloc.isClosed) bloc.add(RefreshMoFormData(moId));
  }

  /// Opens the edit dialog for one component line. Locked once the MO is done.
  void _openEditDialog(BuildContext context, StockMove product, int index) {
    if (isDone) return;

    onProductTapped(product, index);
    final moFormBloc = context.read<MoFormBloc>();
    showDialog(
      context: context,
      builder: (context) => EditProductLineDialog(
        product: product,
        index: index,
        products: products,
        isDraft: isDraft,
        onSave: (productId, productName, quantity, toConsume) =>
            moFormBloc.addAndWaitForError(
              UpdateProductMove(
                productMoveId: product.id,
                productId: productId,
                productName: productName,
                quantity: quantity,
                toConsume: toConsume,
              ),
            ),
        onDelete: () =>
            moFormBloc.addAndWaitForError(DeleteProductMove(product.id)),
        onManageLots: product.isTracked
            ? () => _openLotsDialog(context, product)
            : null,
      ),
    );
  }

  /// Opens the dialog that appends a new component line to the MO.
  void _openAddDialog(BuildContext context) {
    onAddProductLine();

    final moFormBloc = context.read<MoFormBloc>();
    showDialog(
      context: context,
      builder: (context) => AddProductLineDialog(
        products: products,
        isDraft: isDraft,
        onAdd: (productId, productName, toConsume, quantity) {
          final moId = int.parse(moFormBloc.state.moItem[0]['id'].toString());
          return moFormBloc.addAndWaitForError(
            AddProductToLine(
              moId: moId,
              productId: productId,
              productName: productName,
              toConsume: toConsume,
              quantity: quantity,
              moProductId: moFormBloc.state.moItem[0]['product_id'][0],
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final canAddLine = !isDone && !isCancel;

    // Heading stays outside the Expanded below, so it stays pinned at the
    // top of this tab's content area while only the table/empty-state
    // beneath it scrolls. The "Add" action only shows here once there is
    // data to add to — an empty list gets its own call-to-action inside
    // _buildEmptyState instead, so there is always exactly one way to add
    // a component on screen, never zero or two.
    return Column(
      children: [
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Text(
                'Components',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : Colors.black87,
                ),
              ),
              const Spacer(),
              if (canAddLine && moveProducts.isNotEmpty)
                OutlinedButton.icon(
                  onPressed: () => _openAddDialog(context),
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
        ),
        const SizedBox(height: 12),
        Expanded(
          child: moveProducts.isEmpty
              ? (loadError == null
                    ? _buildEmptyState(context, isDark, canAddLine)
                    : MoSectionError(
                        title: MoFormSection.components.loadFailedTitle,
                        message: loadError!,
                        onRetry: onRetry,
                      ))
              : Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: SingleChildScrollView(
                    child: buildCleanDataTable(
                      isDark: isDark,
                      columns: [
                        const DataColumn(label: Text('Product')),
                        const DataColumn(
                          label: Text('To Consume'),
                          numeric: true,
                        ),
                        if (!isDraft) ...[
                          DataColumn(
                            label: Text(_quantityColumnLabel),
                            numeric: true,
                          ),
                          if (_showPickedToggle)
                            const DataColumn(label: Text('Consumed')),
                        ],
                        // Last column: a tracked component's lots/serials are
                        // a secondary, drill-in detail, not the thing the
                        // table is primarily read for.
                        if (_showLotColumn)
                          const DataColumn(label: Text('Lot/Serial')),
                      ],
                      rows: moveProducts.asMap().entries.map((entry) {
                        final index = entry.key;
                        final product = entry.value;

                        // Only the text cells open the editor — leaving the
                        // toggle cell tap-free so flipping the switch can't
                        // also fire the edit dialog underneath it.
                        void openEditor() =>
                            _openEditDialog(context, product, index);

                        return DataRow(
                          cells: [
                            DataCell(
                              Text(
                                product.productId?[1]?.toString() ?? '-',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              onTap: isDone ? null : openEditor,
                            ),
                            DataCell(
                              Text(_qty(product.toConsume)),
                              onTap: isDone ? null : openEditor,
                            ),
                            if (!isDraft) ...[
                              DataCell(
                                Text(_qty(product.quantity)),
                                onTap: isDone ? null : openEditor,
                              ),
                              if (_showPickedToggle)
                                DataCell(
                                  _buildModernSwitch(
                                    context,
                                    product.picked == true,
                                    (bool value) {
                                      if (!isDone) {
                                        onConsumeUpdated(product.id, value);
                                      }
                                    },
                                    isDark,
                                  ),
                                ),
                            ],
                            if (_showLotColumn)
                              DataCell(
                                product.isTracked
                                    ? _LotChip(move: product, isDark: isDark)
                                    : Text(
                                        '-',
                                        style: TextStyle(
                                          color: isDark
                                              ? Colors.white38
                                              : Colors.black38,
                                        ),
                                      ),
                                // The tag opens the lot/serial numbers; an
                                // untracked row has none, so it edits as usual.
                                onTap: product.isTracked
                                    ? () => _openLotsDialog(context, product)
                                    : (isDone ? null : openEditor),
                              ),
                          ],
                        );
                      }).toList(),
                    ),
                  ),
                ),
        ),
      ],
    );
  }

  /// Shown instead of an empty table shell when the MO has no components.
  /// The heading's "Add" button only appears once there is data, so this is
  /// where the sole add-a-component action lives while the list is empty.
  Widget _buildEmptyState(BuildContext context, bool isDark, bool canAddLine) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      width: double.infinity,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.05)
            : Colors.grey.shade100,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? Colors.white12 : Colors.grey.shade300,
        ),
      ),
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
              Icons.inventory_2_outlined,
              size: 32,
              color: isDark ? Colors.white38 : Colors.grey.shade400,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            'No components yet',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: isDark ? Colors.white70 : Colors.grey.shade700,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Add the products this order consumes',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              color: isDark ? Colors.white38 : Colors.grey.shade500,
            ),
          ),
          if (canAddLine) ...[
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: () => _openAddDialog(context),
              icon: Icon(
                HugeIcons.strokeRoundedPackageAdd,
                size: 18,
                color: isDark ? Colors.white : Colors.black87,
              ),
              label: Text(
                'Add Component',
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
    );
  }
}

/// The tag in the Lot/Serial column: "2 selected", or "Select" while nothing is
/// chosen. Amber until the lots chosen add up to the quantity to consume, green
/// once they do. Tapping is handled by the cell around it.
class _LotChip extends StatelessWidget {
  final StockMove move;
  final bool isDark;

  const _LotChip({required this.move, required this.isDark});

  @override
  Widget build(BuildContext context) {
    final selected = move.lotIds.length;
    final complete =
        selected > 0 &&
        ((move.quantity ?? 0) - (move.toConsume ?? 0)).abs() < 1e-9;
    final color = complete ? Colors.green : Colors.orange;
    final textColor = isDark ? color.shade300 : color.shade800;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.18 : 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.qr_code_2_rounded, size: 14, color: textColor),
          const SizedBox(width: 5),
          Text(
            selected == 0 ? 'Select' : '$selected selected',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: textColor,
            ),
          ),
        ],
      ),
    );
  }
}
