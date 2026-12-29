part of 'mo_form_view_page.dart';

/// The work order table of the MO page: its rows, dialogs and timer actions.
extension _MoFormWorkOrders on _MOFormViewPageState {
  /// Shows dialog to create a new work order
  void _showAddWorkOrderDialog(BuildContext parentContext) {
    TextEditingController expectedDurationController = TextEditingController(
      text: "00:00",
    );
    TextEditingController realDurationController = TextEditingController(
      text: "00:00",
    );
    String operation = '';
    int? selectedWorkCenter;
    String expectedDuration = "00:00";
    String realDuration = "00:00";
    final formKey = GlobalKey<FormState>();

    showDialog(
      context: parentContext,
      builder: (context) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final canAddWorkOrder =
                operation.trim().isNotEmpty && selectedWorkCenter != null;

            return AlertDialog(
              backgroundColor: MoboTheme.surface(isDark),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
              // AlertDialog's default `insetPadding` (40px each side) was
              // capping this dialog's width well below the `maxWidth: *0.95`
              // the content below asks for.
              insetPadding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 24,
              ),
              titlePadding: EdgeInsets.zero,
              contentPadding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
              // The actions Row below already carries its own padding, so the
              // dialog's default actionsPadding would only double it up.
              actionsPadding: EdgeInsets.zero,
              title: DialogHeading(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Add Work Order',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 20,
                          color: isDark ? Colors.white : Colors.black,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 28,
                      height: 28,
                      child: Theme(
                        data: Theme.of(context).copyWith(
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: IconButton(
                          onPressed: isWorkOrder
                              ? null
                              : () => Navigator.pop(context),
                          padding: EdgeInsets.zero,
                          icon: Icon(
                            Icons.close,
                            size: 20,
                            color: isDark ? Colors.white54 : Colors.black45,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              content: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(context).size.height * 0.7,
                  // Fixed, not just capped: a `maxWidth`-only constraint
                  // raises the ceiling but doesn't make left-aligned Column
                  // children actually reach it (see the matching comment on
                  // the Create screen's copy of this dialog).
                  minWidth: MediaQuery.of(context).size.width * 0.95,
                  maxWidth: MediaQuery.of(context).size.width * 0.95,
                ),
                // Fields stay put while the work order is being saved.
                child: IgnorePointer(
                  ignoring: isWorkOrder,
                  child: Stack(
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 4,
                        ),
                        child: SingleChildScrollView(
                          child: Form(
                            key: formKey,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (errorMessage != '') ...[
                                  Text(
                                    errorMessage,
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: Colors.red,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                ],
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    FieldLabel(
                                      text: "Operation",
                                      isRequired: true,
                                      style: MoboTheme.fieldLabelStyle(isDark),
                                    ),
                                    const SizedBox(height: 6),
                                    _buildMoboTextField(
                                      icon: HugeIcons.strokeRoundedWork,
                                      isDark: isDark,
                                      hintText: "Operation",
                                      validator: (value) =>
                                          value == null || value.trim().isEmpty
                                          ? 'Operation is required'
                                          : null,
                                      onChanged: (value) {
                                        operation = value;
                                        setDialogState(() {});
                                      },
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    FieldLabel(
                                      text: "Work Center",
                                      isRequired: true,
                                      style: MoboTheme.fieldLabelStyle(isDark),
                                    ),
                                    const SizedBox(height: 6),
                                    EditDropdownField(
                                      fieldName: 'Work Center',
                                      idNotNameShow: true,
                                      isFieldEdit: true,
                                      icon:
                                          HugeIcons.strokeRoundedShippingCenter,
                                      items: workCenters
                                          .map((p) => p.toJson())
                                          .toList(),
                                      onChanged: (value) {
                                        selectedWorkCenter = value?['id'];
                                        setDialogState(() {});
                                      },
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 14),

                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            "Expected Duration",
                                            style: MoboTheme.fieldLabelStyle(
                                              isDark,
                                            ),
                                          ),
                                          const SizedBox(height: 6),
                                          _buildMoboTextField(
                                            icon:
                                                HugeIcons.strokeRoundedTimer02,
                                            isDark: isDark,
                                            controller:
                                                expectedDurationController,
                                            keyboardType:
                                                TextInputType.datetime,
                                            readOnly: true,
                                            onTap: () async {
                                              final result =
                                                  await showDurationPickerSheet(
                                                    context,
                                                    initial:
                                                        expectedDurationController
                                                            .text,
                                                  );
                                              if (result != null) {
                                                expectedDurationController
                                                        .text =
                                                    result;
                                                expectedDuration = result;
                                                setDialogState(() {});
                                              }
                                            },
                                            onChanged: (value) =>
                                                expectedDuration = value,
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            "Real Duration",
                                            style: MoboTheme.fieldLabelStyle(
                                              isDark,
                                            ),
                                          ),
                                          const SizedBox(height: 6),
                                          _buildMoboTextField(
                                            icon:
                                                HugeIcons.strokeRoundedTimer02,
                                            isDark: isDark,
                                            controller: realDurationController,
                                            keyboardType:
                                                TextInputType.datetime,
                                            readOnly: true,
                                            onTap: () async {
                                              final result =
                                                  await showDurationPickerSheet(
                                                    context,
                                                    initial:
                                                        realDurationController
                                                            .text,
                                                  );
                                              if (result != null) {
                                                realDurationController.text =
                                                    result;
                                                realDuration = result;
                                                setDialogState(() {});
                                              }
                                            },
                                            onChanged: (value) =>
                                                realDuration = value,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () {
                            Navigator.pop(context);
                          },
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppStyle.primaryColor,
                            backgroundColor: Colors.transparent,
                            // Material's default button padding (~24px each
                            // side) is what forced "Cancel" onto two lines in
                            // this narrow, evenly-split Row — the label ran
                            // out of room before the button did.
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            side: BorderSide(color: AppStyle.primaryColor),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10.0),
                            ),
                          ),
                          child: Text(
                            "Cancel",
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: AppStyle.primaryColor,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ElevatedButton(
                          // While saving, the wave plays in the button itself
                          // (still Mobo-coloured) instead of over the form.
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppStyle.primaryColor,
                            foregroundColor: Colors.white,
                            disabledBackgroundColor: disabledButtonColors(
                              isDark,
                              busy: isWorkOrder,
                            ).background,
                            disabledForegroundColor:
                                MoboTheme.disabledButtonText,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          onPressed: !canAddWorkOrder || isWorkOrder
                              ? null
                              : () async {
                                  setDialogState(() {
                                    isWorkOrder = true;
                                    errorMessage = '';
                                  });
                                  if (formKey.currentState?.validate() ??
                                      false) {
                                    final expectedDurationHours =
                                        parseDurationToHours(expectedDuration);
                                    final realDurationHours =
                                        parseDurationToHours(realDuration);

                                    final updatedDetails = {
                                      'name': operation,
                                      'workcenter_id': selectedWorkCenter,
                                      'duration_expected':
                                          expectedDurationHours,
                                      'duration': realDurationHours,
                                      'production_id': widget.moItem['id'],
                                      // Required on 17/18, a related field on
                                      // 19; 20 renamed it `uom_id` (still
                                      // related, so there is nothing to send).
                                      if (moItem[0]['product_uom_id'] is List)
                                        'product_uom_id':
                                            moItem[0]['product_uom_id'][0],
                                    };

                                    final moFormService = _bloc.moFormService;
                                    try {
                                      await moFormService.initializeClient();
                                      await moFormService
                                          .updateWorkOrderDetails(
                                            updatedDetails,
                                          );
                                    } catch (e) {
                                      // The dialog stays open with what was
                                      // entered, and says why; the page does
                                      // when it was cancelled meanwhile.
                                      isWorkOrder = false;
                                      errorMessage = odooErrorMessage(
                                        e,
                                        fallback:
                                            'Could not add the work order. '
                                            'Please try again.',
                                      );
                                      if (context.mounted) {
                                        setDialogState(() {});
                                      } else if (mounted) {
                                        CustomSnackbar.showError(
                                          this.context,
                                          errorMessage,
                                        );
                                      }
                                      return;
                                    }
                                    // The new work order, and whatever
                                    // it changed on the order.
                                    await _pullToRefresh();
                                    isWorkOrder = false;
                                    if (!context.mounted) return;
                                    Navigator.of(context).pop();
                                  } else {
                                    setDialogState(() {
                                      isWorkOrder = false;
                                    });
                                  }
                                },
                          // While saving, the wave plays in the button itself
                          // (still Mobo-coloured) instead of over the form.
                          child: isWorkOrder
                              ? const ButtonLoading(
                                  label: 'Adding...',
                                  fontSize: 14,
                                  loaderSize: 22,
                                )
                              : const Text(
                                  'Add',
                                  maxLines: 1,
                                  softWrap: false,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: Colors.white,
                                  ),
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  /// Parses duration string (HH:MM or MM:SS) to hours (decimal)
  double parseDurationToHours(String durationString) {
    try {
      final parts = durationString.split(':');
      final hours = int.parse(parts[0]);
      final minutes = int.parse(parts[1]);
      return hours + (minutes / 60);
    } catch (e) {
      return 0.0;
    }
  }

  /// Formats Duration object to human-readable string (HH:MM:SS or MM:SS)
  String _formatDuration(Duration duration) {
    final hours = duration.inHours;
    final minutes = duration.inMinutes % 60;
    final seconds = duration.inSeconds % 60;

    if (hours > 0) {
      return '${hours.toString().padLeft(2, '0')}:'
          '${minutes.toString().padLeft(2, '0')}:'
          '${seconds.toString().padLeft(2, '0')}';
    } else if (minutes > 0) {
      return '${minutes.toString().padLeft(2, '0')}:'
          '${seconds.toString().padLeft(2, '0')}';
    } else {
      return '00:${seconds.toString().padLeft(2, '0')}';
    }
  }

  /// Builds the work order list with start/pause/done controls
  Widget _workOrderTable(MoFormBloc bloc, isDraft, isCancelled, isDone) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final canAddWorkOrder =
        moItem.isNotEmpty &&
        moItem[0]['state'] != 'done' &&
        moItem[0]['state'] != 'cancel';

    void openAddWorkOrderDialog() {
      _update(() {
        errorMessage = '';
      });
      _showAddWorkOrderDialog(context);
    }

    // Heading stays outside the Expanded below, so it stays pinned at the
    // top of this tab's content area while only the list/empty-state
    // beneath it scrolls — mirrors the Components tab. The "Add" action
    // only shows here once there is data; an empty list gets its own
    // call-to-action instead, so there is always exactly one add affordance
    // on screen.
    return Column(
      children: [
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Text(
                'Work Orders',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : Colors.black87,
                ),
              ),
              const Spacer(),
              if (canAddWorkOrder && workOrders.isNotEmpty)
                OutlinedButton.icon(
                  onPressed: openAddWorkOrderDialog,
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
          child: workOrders.isEmpty && _workOrdersError != null
              ? MoSectionError(
                  title: MoFormSection.workOrders.loadFailedTitle,
                  message: _workOrdersError!,
                  onRetry: _retryLoad,
                )
              : workOrders.isEmpty
              ? Container(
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
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: Colors.grey.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Icon(
                          Icons.engineering_outlined,
                          size: 36,
                          color: Colors.grey[400],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'No Work Orders added yet',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.grey[600]!,
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Add work orders to define the manufacturing process',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.grey[500]!,
                          fontSize: 14,
                        ),
                      ),
                      if (canAddWorkOrder) ...[
                        const SizedBox(height: 12),
                        ElevatedButton.icon(
                          onPressed: openAddWorkOrderDialog,
                          icon: Icon(
                            HugeIcons.strokeRoundedPackageAdd,
                            size: 18,
                            color: isDark ? Colors.white : Colors.black87,
                          ),
                          label: Text(
                            'Add Work Order',
                            style: TextStyle(
                              fontWeight: FontWeight.w600,
                              color: isDark ? Colors.white : Colors.black87,
                            ),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: isDark
                                ? Colors.grey[700]
                                : Colors.grey[200],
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
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(8.0),
                  itemCount: workOrders.length,
                  itemBuilder: (context, index) {
                    final workOrder = workOrders[index];
                    final operationName = workOrder.operation.toString();
                    final workCenter = workOrder.workCenterId?[1] ?? '-';
                    final expectedDuration = workOrder.formattedExpectedDuration
                        .toString();
                    final isRunning = _timerService.isWorkOrderRunning(
                      workOrder.id,
                    );
                    String realDuration;

                    if (isRunning) {
                      final totalDuration = _timerService
                          .getDurationForWorkOrder(workOrder.id);
                      realDuration = _formatDuration(totalDuration);
                    } else {
                      realDuration = workOrder.formattedDuration;
                    }
                    final status = workOrder.state ?? '-';

                    // The work center's own Block/Unblock (`working_state`)
                    // wins over `state` for an operation still in play — on
                    // 17/18 `state` never becomes 'blocked' at all, so without
                    // this override the card would show "Ready"/"In Progress"
                    // while the work center was actually stopped. A finished
                    // or cancelled operation keeps its own Done/Cancelled.
                    final statusStyle = workOrderStateStyle(
                      workOrder.showsBlockedStatus ? 'blocked' : status,
                    );
                    final statusText = statusStyle.text;
                    final statusColor = statusStyle.color;

                    return Container(
                      margin: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF1E1E1E) : Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          width: 0.5,
                          color: isDark
                              ? Colors.grey.shade700
                              : Colors.grey.shade300,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: const Color(
                              0xFF000000,
                            ).withValues(alpha: 0.04),
                            offset: const Offset(0, 4),
                            blurRadius: 20,
                          ),
                        ],
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(12.0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    "Operation: $operationName",
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: AppStyle.primaryColor,
                                      fontSize: 16,
                                    ),
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: statusColor.withValues(alpha: 0.1),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    statusText,
                                    style: TextStyle(
                                      color: statusColor,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                                // Odoo gates Block/Unblock only on the MO's
                                // own state (draft/done/cancel), the same as
                                // the Start/Pause/Done row below — never on
                                // this one work order's own state.
                                if (!isDraft && !isCancelled && !isDone)
                                  PopupMenuButton<String>(
                                    icon: Icon(
                                      Icons.more_vert,
                                      size: 20,
                                      color: isDark
                                          ? Colors.grey[400]
                                          : Colors.black54,
                                    ),
                                    position: PopupMenuPosition.under,
                                    color: isDark
                                        ? Colors.grey[900]
                                        : Colors.white,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(16),
                                    ),
                                    itemBuilder: (context) => [
                                      if (workOrder.qualityCheckCount > 0)
                                        PopupMenuItem(
                                          value: 'quality',
                                          child: Row(
                                            children: [
                                              Icon(
                                                Icons.fact_check_outlined,
                                                size: 20,
                                                color: isDark
                                                    ? Colors.white
                                                    : Colors.black54,
                                              ),
                                              const SizedBox(width: 12),
                                              Text(
                                                'Quality Checks '
                                                '(${workOrder.qualityCheckCount})',
                                                style: TextStyle(
                                                  fontWeight: FontWeight.w500,
                                                  color: isDark
                                                      ? Colors.white
                                                      : Colors.black,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      // A work order queued behind another
                                      // (state 'blocked', Odoo 19+) also reads
                                      // Blocked, so it gets Unblock too.
                                      if (workOrder.isBlocked ||
                                          (workOrder.stateHasBlocked &&
                                              workOrder.state == 'blocked'))
                                        PopupMenuItem(
                                          value: 'unblock',
                                          child: Row(
                                            children: [
                                              Icon(
                                                Icons.lock_open_rounded,
                                                size: 20,
                                                color: isDark
                                                    ? Colors.white
                                                    : Colors.black54,
                                              ),
                                              const SizedBox(width: 12),
                                              Text(
                                                'Unblock',
                                                style: TextStyle(
                                                  fontWeight: FontWeight.w500,
                                                  color: isDark
                                                      ? Colors.white
                                                      : Colors.black,
                                                ),
                                              ),
                                            ],
                                          ),
                                        )
                                      else
                                        PopupMenuItem(
                                          value: 'block',
                                          child: Row(
                                            children: [
                                              const Icon(
                                                Icons.block_rounded,
                                                size: 20,
                                                color: Colors.red,
                                              ),
                                              const SizedBox(width: 12),
                                              Text(
                                                'Block',
                                                style: TextStyle(
                                                  fontWeight: FontWeight.w500,
                                                  color: isDark
                                                      ? Colors.white
                                                      : Colors.black,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                    ],
                                    onSelected: (value) {
                                      if (value == 'quality') {
                                        _openQualityChecks(workOrder);
                                      } else if (value == 'block') {
                                        _handleBlockWorkOrder(bloc, workOrder);
                                      } else {
                                        _handleUnblockWorkOrder(
                                          bloc,
                                          workOrder,
                                        );
                                      }
                                    },
                                  ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(
                              "Work Center: $workCenter",
                              style: TextStyle(
                                fontWeight: FontWeight.w400,
                                fontSize: 14,
                                color: isDark ? Colors.white70 : Colors.black54,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              "Expected Duration: $expectedDuration",
                              style: TextStyle(
                                fontWeight: FontWeight.w400,
                                fontSize: 14,
                                color: isDark ? Colors.white70 : Colors.black54,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    "Real Duration:",
                                    style: TextStyle(
                                      fontWeight: FontWeight.w500,
                                      fontSize: 14,
                                      color: isDark
                                          ? Colors.white70
                                          : Colors.black87,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.grey.withValues(alpha: 0.1),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: isRealUpdate[index]
                                      ? SizedBox(
                                          width: 18,
                                          height: 18,
                                          child: MoboLoader(
                                            color: AppStyle.primaryColor,
                                          ),
                                        )
                                      : Text(
                                          realDuration,
                                          style: TextStyle(
                                            fontWeight: FontWeight.w500,
                                            fontSize: 14,
                                            color: isDark
                                                ? Colors.white70
                                                : Colors.black87,
                                          ),
                                        ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                if (!isDraft && !isCancelled && !isDone) ...[
                                  if (status.toLowerCase() != 'done') ...[
                                    if (!isRunning) ...[
                                      _workOrderActionButton(
                                        label: 'Start',
                                        filled: true,
                                        loading: isStartLoading[index],
                                        onPressed: () => _runWorkOrderAction(
                                          index,
                                          () => isStartLoading,
                                          () => _handleStartWorkOrder(
                                            bloc,
                                            workOrder,
                                          ),
                                        ),
                                      ),
                                    ] else ...[
                                      _workOrderActionButton(
                                        label: 'Pause',
                                        filled: false,
                                        loading: isPauseLoading[index],
                                        onPressed: () => _runWorkOrderAction(
                                          index,
                                          () => isPauseLoading,
                                          () => _handlePauseWorkOrder(
                                            bloc,
                                            workOrder,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      _workOrderActionButton(
                                        label: 'Done',
                                        filled: true,
                                        loading: isDoneLoading[index],
                                        onPressed: () => _runWorkOrderAction(
                                          index,
                                          () => isDoneLoading,
                                          () => _handleStopWorkOrder(
                                            bloc,
                                            workOrder,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  /// Start / Pause / Done on a work-order card. While its request runs the
  /// wave plays over the label, which stays laid out (invisibly), so the
  /// button keeps its size and colour instead of shrinking to the loader.
  Widget _workOrderActionButton({
    required String label,
    required bool filled,
    required bool loading,
    required VoidCallback onPressed,
  }) {
    final background = filled ? MoboTheme.primaryColor : Colors.transparent;
    final foreground = filled ? Colors.white : MoboTheme.primaryColor;
    return ElevatedButton(
      onPressed: loading ? null : onPressed,
      style: ElevatedButton.styleFrom(
        elevation: 0,
        shadowColor: Colors.transparent,
        backgroundColor: background,
        disabledBackgroundColor: background,
        side: filled
            ? null
            : BorderSide(color: MoboTheme.primaryColor, width: 2),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Visibility(
            visible: !loading,
            maintainSize: true,
            maintainAnimation: true,
            maintainState: true,
            child: Text(
              label,
              style: TextStyle(color: foreground, fontWeight: FontWeight.bold),
            ),
          ),
          if (loading) MoboLoader(color: foreground, size: 20),
        ],
      ),
    );
  }

  /// Parses formatted duration string back to Duration object
  Duration _parseDurationFromBackend(String formattedDuration) {
    try {
      if (formattedDuration.contains(':')) {
        final parts = formattedDuration.split(':');

        if (parts.length == 3) {
          final hours = int.parse(parts[0]);
          final minutes = int.parse(parts[1]);
          final seconds = int.parse(parts[2]);
          return Duration(hours: hours, minutes: minutes, seconds: seconds);
        } else if (parts.length == 2) {
          final minutes = int.parse(parts[0]);
          final seconds = int.parse(parts[1]);
          return Duration(minutes: minutes, seconds: seconds);
        }
      } else {
        final number = double.tryParse(formattedDuration);
        if (number != null) {
          return Duration(minutes: number.round());
        }
      }
      return Duration.zero;
    } catch (e) {
      return Duration.zero;
    }
  }

  /// Runs a work order button's [action] with its loader on.
  ///
  /// [flags] is asked again afterwards: a reload meanwhile replaces the list,
  /// and can make it shorter.
  Future<void> _runWorkOrderAction(
    int index,
    List<bool> Function() flags,
    Future<void> Function() action,
  ) async {
    _update(() {
      flags()[index] = true;
    });
    await action();
    if (!mounted) return;
    _update(() {
      final current = flags();
      if (index < current.length) current[index] = false;
    });
  }

  /// Shows why Odoo did not accept a work order button.
  void _showWorkOrderError(Object error, String fallback) {
    if (!mounted) return;
    CustomSnackbar.showError(
      context,
      odooErrorMessage(error, fallback: fallback),
    );
  }

  /// Re-reads the work orders after a button Odoo accepted, then the rest of
  /// the order, which it can change too: its state and dates, the components.
  Future<void> _refreshAfterWorkOrderAction(MoFormBloc bloc) async {
    if (!mounted) return;
    await _refreshWorkOrders();
    if (!bloc.isClosed) bloc.add(RefreshMoFormData(_moId));
  }

  /// Calls backend to mark work order as in progress, then starts its timer.
  /// When Odoo refuses, its reason is shown and the timer is left alone.
  Future<void> _handleStartWorkOrder(
    MoFormBloc bloc,
    MoWorkOrder workOrder,
  ) async {
    final odooMoService = bloc.moFormService;
    try {
      await odooMoService.initializeClient();
      await odooMoService.startWorkOrder(_moId, workOrder.id);
    } catch (e) {
      _showWorkOrderError(
        e,
        'Could not start the work order. Please try again.',
      );
      return;
    }

    await _timerService.startWorkOrder(
      workOrder.id,
      baseDuration: _parseDurationFromBackend(workOrder.formattedDuration),
    );
    await _refreshAfterWorkOrderAction(bloc);
  }

  /// Calls backend pause endpoint, then stops the timer. When Odoo refuses, its
  /// reason is shown and the timer keeps running.
  Future<void> _handlePauseWorkOrder(
    MoFormBloc bloc,
    MoWorkOrder workOrder,
  ) async {
    final odooMoService = bloc.moFormService;
    try {
      await odooMoService.initializeClient();
      // Awaited: refreshing before the server has applied the pause re-read
      // the work order as still running.
      await odooMoService.pauseWorkOrder(_moId, workOrder.id);
    } catch (e) {
      _showWorkOrderError(
        e,
        'Could not pause the work order. Please try again.',
      );
      return;
    }

    await _stopTimerOf(workOrder);
    await _refreshAfterWorkOrderAction(bloc);
  }

  /// Marks work order as done in backend, then stops its timer. When Odoo
  /// refuses, its reason is shown and the timer keeps running.
  Future<void> _handleStopWorkOrder(
    MoFormBloc bloc,
    MoWorkOrder workOrder,
  ) async {
    final odooMoService = bloc.moFormService;
    try {
      await odooMoService.initializeClient();

      // Quality checks Odoo still wants done are done first, here, instead of
      // Odoo refusing the finish ("…using the Shop Floor").
      if (workOrder.qualityCheckCount > 0) {
        if (!mounted) return;
        final goOn = await ensureQualityChecksDone(
          context,
          workOrderId: workOrder.id,
          workOrderName: workOrder.operation ?? '',
        );
        if (!goOn) {
          await _refreshWorkOrders();
          return;
        }
      }

      // Awaited: refreshing before the server has applied "Done" re-read the
      // work order as still open.
      await odooMoService.stopWorkOrder(_moId, workOrder.id);
    } catch (e) {
      _showWorkOrderError(
        e,
        'Could not finish the work order. Please try again.',
      );
      return;
    }

    await _stopTimerOf(workOrder);
    await _refreshAfterWorkOrderAction(bloc);
  }

  /// Stops the timer of [workOrder], whose real duration then shows a loader
  /// until Odoo's own has been read.
  Future<void> _stopTimerOf(MoWorkOrder workOrder) async {
    await _timerService.stopWorkOrder(workOrder.id);
    if (!mounted) return;
    _update(() {
      isRealUpdate = List.filled(workOrders.length, true);
    });
  }

  /// The work order's quality checks, to do them before finishing it (Odoo's
  /// Shop Floor steps). The work orders are read again afterwards: passing a
  /// check can start the work order.
  Future<void> _openQualityChecks(MoWorkOrder workOrder) async {
    await showQualityChecksSheet(
      context,
      workOrderId: workOrder.id,
      workOrderName: workOrder.operation ?? '',
    );
    if (!mounted) return;
    await _refreshWorkOrders();
  }

  /// Opens Odoo's own "Block Workcenter" wizard (a required reason + an
  /// optional description), then dispatches [BlockWorkOrder] — the same
  /// backend call Odoo's dialog makes (`mrp.workcenter.productivity.create`
  /// + `button_block`), identical on 17/18/19/20.
  Future<void> _handleBlockWorkOrder(
    MoFormBloc bloc,
    MoWorkOrder workOrder,
  ) async {
    final workCenterId = workOrder.workCenterIdValue;
    if (workCenterId == null) {
      CustomSnackbar.showError(
        context,
        'This work order has no work center to block.',
      );
      return;
    }
    final moId = int.parse(widget.moItem['id'].toString());

    await showDialog(
      context: context,
      builder: (_) => BlockWorkOrderDialog(
        reasons: bloc.state.lostReason,
        onBlock: (reasonId, description) async {
          bloc.add(
            BlockWorkOrder(
              moId: moId,
              workOrderId: workOrder.id,
              workCenterId: workCenterId,
              reasonId: reasonId,
              description: description,
            ),
          );
          // The dialog awaits this to know when to stop showing its own
          // "submitting" spinner — the bloc's `isLoading` flips back to
          // false once the block RPC (and the follow-up MO reload) settle.
          await bloc.stream.firstWhere((s) => !s.isLoading);
        },
      ),
    );
  }

  /// Unblocks immediately — Odoo's own Unblock has no wizard either: clicking
  /// the red status dot calls `button_unblock` right away.
  void _handleUnblockWorkOrder(MoFormBloc bloc, MoWorkOrder workOrder) {
    final moId = int.parse(widget.moItem['id'].toString());
    bloc.add(UnblockWorkOrder(moId, workOrder.id, workOrder.workCenterIdValue));
  }
}
