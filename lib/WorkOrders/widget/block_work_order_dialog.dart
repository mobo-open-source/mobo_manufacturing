import 'package:flutter/material.dart';

import '../../MO/pages/MoForm/widgets/mo_form/dialogs/mo_dialog_kit.dart';
import '../../shared/widgets/edit_dropdown_field.dart';
import '../model/lost_wo_reason.dart';

/// Odoo's own "Block Workcenter" wizard, reproduced field-for-field
/// (`mrp.workcenter.productivity` form, `mrp_workcenter_block_view.xml` —
/// identical in 17/18/19/20): a required blocking *Reason* (`loss_id`,
/// restricted to `manual = True` entries — see [WorkOrderService.loadLostReason])
/// and an optional free-text *Description*. Confirming calls back with both;
/// the caller dispatches the actual block.
///
/// Unlike Block, Odoo's Unblock has no wizard at all — clicking the red
/// status dot calls `button_unblock` immediately — so there is no matching
/// "unblock dialog" here on purpose.
class BlockWorkOrderDialog extends StatefulWidget {
  final List<LostWoReason> reasons;

  /// Awaited before the dialog closes, so the caller's actual RPC finishes
  /// (and shows its own result) while the user can still see the "Block"
  /// button busy, instead of the dialog vanishing immediately and the work
  /// continuing invisibly behind it.
  final Future<void> Function(int reasonId, String description) onBlock;

  const BlockWorkOrderDialog({
    super.key,
    required this.reasons,
    required this.onBlock,
  });

  @override
  State<BlockWorkOrderDialog> createState() => _BlockWorkOrderDialogState();
}

class _BlockWorkOrderDialogState extends State<BlockWorkOrderDialog> {
  LostWoReason? _selectedReason;
  String? _reasonError;
  bool _submitting = false;
  final TextEditingController _descriptionController = TextEditingController();

  @override
  void dispose() {
    _descriptionController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_selectedReason == null) {
      setState(() => _reasonError = 'Please select a blocking reason.');
      return;
    }
    setState(() => _submitting = true);
    try {
      await widget.onBlock(
        _selectedReason!.id,
        _descriptionController.text.trim(),
      );
    } finally {
      if (mounted) Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_submitting,
      child: MoAlertDialog(
        title: 'Block Work Center',
        subtitle:
            'This stops the work center until it is unblocked, same as Odoo.',
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            EditDropdownField(
              fieldName: 'Reason',
              isFieldEdit: !_submitting,
              isRequired: true,
              items: widget.reasons.map((r) => r.toJson()).toList(),
              value: _selectedReason?.toJson(),
              errorText: _reasonError,
              onChanged: (item) => setState(() {
                _selectedReason = item == null
                    ? null
                    : LostWoReason.fromJson(item);
                _reasonError = null;
              }),
            ),
            const SizedBox(height: 16),
            const MoFieldLabel('Description'),
            TextField(
              controller: _descriptionController,
              maxLines: 3,
              enabled: !_submitting,
              style: moFieldTextStyle(context),
              decoration: moFieldDecoration(
                context,
                hint: 'Add a description...',
              ),
            ),
          ],
        ),
        actions: MoDialogActions(
          busy: _submitting,
          onCancel: () => Navigator.of(context).pop(),
          // Disabled (not just validated on tap) until a reason is picked —
          // it was rendering filled/enabled regardless of whether the
          // required field had anything in it.
          actions: [
            MoDialogAction('Block', _selectedReason == null ? null : _submit),
          ],
        ),
      ),
    );
  }
}
