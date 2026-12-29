part of 'mo_form_view_page.dart';

/// Dates, related records, and the quantity, unbuild and cancel dialogs of the
/// MO page.
extension _MoFormActions on _MOFormViewPageState {
  /// Formats date string from Odoo format to user-friendly local format
  /// The scheduled date as the screen holds it: the day just picked, or the
  /// one Odoo sent (UTC, shown in local time like [_formatDate] does).
  DateTime? _scheduledDay() =>
      updatedScheduleDate ?? _localDate(moItem[0]['date_start']);

  /// The end date, likewise.
  DateTime? _endDay() =>
      updatedEndDate ?? _localDate(moItem[0]['date_finished']);

  DateTime? _localDate(dynamic raw) =>
      raw is String ? DateTime.tryParse('${raw}Z')?.toLocal() : null;

  String _formatDate(String? dateString) {
    if (dateString == null) return '-';
    final rawDate = dateString;
    DateTime parsedDate = DateTime.parse("${rawDate}Z").toLocal();
    String formattedDate = DateFormat('MM/dd/yyyy HH:mm:ss').format(parsedDate);

    return formattedDate;
  }

  /// Color helper for component availability status
  /// Odoo's colour for a component status.
  Color _availabilityColor(MoAvailabilityTone tone) => switch (tone) {
    MoAvailabilityTone.success => StatusColors.green,
    MoAvailabilityTone.warning => StatusColors.orange,
    MoAvailabilityTone.danger => StatusColors.red,
  };

  // ────────────────────────────────────────────────────────────────
  // Priority, related records, Produce and Unbuild
  // ────────────────────────────────────────────────────────────────

  /// Odoo's priority star: gold when the order is starred.
  Widget _buildPriorityStar(MoFormState state, bool isDark) {
    final order = state.moItem.first;
    final starred = order is Map && order['priority'] == '1';
    return IconButton(
      tooltip: starred ? 'Starred' : 'Star',
      visualDensity: VisualDensity.compact,
      onPressed: state.isLoading
          ? null
          : () => _bloc.add(ToggleMoPriority(_moId)),
      icon: Icon(
        starred ? Icons.star_rounded : Icons.star_outline_rounded,
        size: 24,
        color: starred
            ? StatusColors.star
            : (isDark ? Colors.white54 : Colors.black38),
      ),
    );
  }

  /// The links Odoo shows at the top of the order (its stat buttons), as a
  /// row of pills under the details: each with how many records it opens.
  Widget _buildRelatedLinks(
    BuildContext context,
    MoFormState state,
    Map<dynamic, dynamic> order,
    bool isDark,
  ) {
    final links = moRelatedLinks(order);
    if (links.isEmpty) return const SizedBox.shrink();

    IconData iconOf(MoRelatedLink link) => switch (link.key) {
      'unbuilds' => HugeIcons.strokeRoundedUndo,
      'scraps' => HugeIcons.strokeRoundedDelete02,
      _ => HugeIcons.strokeRoundedSettings02,
    };

    // Same 16px inset and 10px corners as the Components / Work Orders pills
    // below, so the two rows read as one column with the cards; 6 + the tab
    // row's 8 leaves 14px between them.
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final link in links)
            Material(
              color: isDark ? Colors.grey[850] : Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(
                  color: isDark ? Colors.grey[700]! : Colors.grey[300]!,
                ),
              ),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => _openRelatedLink(context, link),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(iconOf(link), size: 16, color: AppColors.primary),
                      const SizedBox(width: 6),
                      Text(
                        '${link.count}',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: AppColors.primary,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        link.label,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: isDark ? Colors.white : Colors.black87,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Why the first of [sections] that has nothing to show could not be loaded,
  /// or null when they all can be used. What is built from them (Overview, the
  /// Scrap dialog, …) would otherwise read as an order that has none.
  String? _missingSection(MoFormState state, List<MoFormSection> sections) {
    for (final section in sections) {
      final reason = state.loadErrors[section];
      if (reason == null) continue;
      final isEmpty = switch (section) {
        MoFormSection.order => state.moItem.isEmpty,
        MoFormSection.components => state.moveProducts.isEmpty,
        MoFormSection.workOrders => state.workOrders.isEmpty,
        MoFormSection.scraps => state.scrapProduct.isEmpty,
        MoFormSection.unbuilds => state.unbuildOrders.isEmpty,
        MoFormSection.scrapProducts => state.productScrap.isEmpty,
      };
      if (isEmpty) return '${section.loadFailedTitle}. $reason';
    }
    return null;
  }

  /// Opens what [link] points at; the order is re-read on the way back, since
  /// what was opened (a child order, a backorder) may have changed it.
  Future<void> _openRelatedLink(
    BuildContext context,
    MoRelatedLink link,
  ) async {
    final method = link.method;
    final Widget page;
    if (method != null) {
      page = RelatedMoPage(
        title: link.key == 'backorders'
            ? "Backorder MO's"
            : link.key == 'sources'
            ? 'Source MO'
            : 'Child MO',
        moId: _moId,
        method: method,
      );
    } else {
      // Follows the bloc, so Retry on the page shows what it loaded.
      page = BlocBuilder<MoFormBloc, MoFormState>(
        bloc: _bloc,
        builder: (_, state) => link.key == 'unbuilds'
            ? UnbuildPage(
                unbuildOrders: state.unbuildOrders,
                loadError: state.loadErrors[MoFormSection.unbuilds],
                isLoading: state.isLoading,
                onRetry: _retryLoad,
              )
            : ScrapPage(
                scrapProduct: state.scrapProduct,
                loadError: state.loadErrors[MoFormSection.scraps],
                isLoading: state.isLoading,
                onRetry: _retryLoad,
              ),
      );
    }
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    if (mounted && !_bloc.isClosed) _bloc.add(RefreshMoFormData(_moId));
  }

  /// The form's *Quantity*: how much of the order is being produced now.
  /// Less than the whole order, and *Produce* then asks whether to create a
  /// backorder for the rest — as typing it in Odoo's form does.
  Future<void> _showQuantityProducingDialog(
    BuildContext context,
    MoFormState state,
  ) async {
    if (state.moItem.isEmpty || state.moItem.first is! Map) return;
    final order = state.moItem.first as Map;
    final producing = order['qty_producing'];
    final planned = order['product_qty'];
    final quantity = await showMoQuantityDialog(
      context,
      title: 'Quantity',
      message:
          'How much is produced now, out of '
          '${moQuantityText(planned, order)}. Produce less and Odoo offers '
          'to create a backorder for the rest.',
      confirmLabel: 'SET',
      initial: producing is num && producing > 0
          ? producing.toDouble()
          : (planned is num ? planned.toDouble() : 1),
      unit: moUnitName(order),
    );
    if (quantity == null || !mounted || _bloc.isClosed) return;
    _bloc.add(SetQtyProducingMo(_moId, quantity));
  }

  /// Opens what Odoo opened after the last step: the backorder *Create
  /// backorder* made (its form), or the list of them when there are several.
  /// This order stays underneath, so back returns to it.
  void _openOrders(BuildContext context, List<int> ids) {
    Navigator.of(context).push(
      AppPageRoute<void>.of(
        context,
        RelatedMoPage(
          title: ids.length == 1 ? 'Backorder MO' : "Backorder MO's",
          moId: _moId,
          method: 'backorders',
          loader: (_, _) async {
            final service = MoFormService();
            await service.initializeClient();
            return service.loadOrders([
              ['id', 'in', ids],
            ]);
          },
        ),
      ),
    );
  }

  /// *Unbuild*, with Odoo's form for it: how much to take apart (what the
  /// order produced by default; one for a serial number).
  Future<void> _showUnbuildDialog(
    BuildContext context,
    MoFormState state,
  ) async {
    if (state.moItem.isEmpty || state.moItem.first is! Map) return;
    final order = state.moItem.first as Map;
    final product = order['product_id'];
    final productName = product is List && product.length > 1
        ? product[1].toString()
        : 'the product';
    final quantity = await showMoQuantityDialog(
      context,
      title: 'Unbuild',
      message: 'Take $productName apart and put its components back in stock.',
      confirmLabel: 'Unbuild',
      initial: MoFormService.defaultUnbuildQuantity(order),
      unit: moUnitName(order),
      readOnly: order['product_tracking'] == 'serial',
    );
    if (quantity == null || !mounted || _bloc.isClosed) return;
    _bloc.add(UnbuildMo(state.moItem, quantity: quantity));
    ReviewService().trackSignificantEvent();
  }

  /// Asks before cancelling the order: Odoo cancels its work orders and
  /// component moves with it.
  Future<void> _confirmCancel(List moItem) async {
    final name = moItem.isNotEmpty ? moItem[0]['name'] : null;
    final confirmed = await ConfirmationDialogWidget.show(
      context: context,
      title: 'Cancel Manufacturing Order?',
      subTitle:
          '${name is String ? name : 'This order'} will be cancelled, '
          'along with its work orders and component moves.',
      negativeButtonText: 'Go Back',
      positiveButtonText: 'Cancel Order',
    );
    if (confirmed != true || !mounted || _bloc.isClosed) return;

    _bloc.add(CancelMo(moItem));
    ReviewService().trackSignificantEvent();
    Future.delayed(const Duration(seconds: 3), () {
      if (mounted) ReviewService().checkAndShowRating(context);
    });
  }

  /// Odoo's *Insufficient Quantity To Unbuild* question: the product is not
  /// in stock in that quantity (always so for a product not tracked in
  /// inventory). Confirm unbuilds anyway; Discard drops the draft unbuild.
  Future<void> _showInsufficientUnbuildDialog(
    BuildContext context,
    UnbuildNeedsConfirmation warning,
  ) async {
    if (_isUnbuildWarningVisible) return;
    _isUnbuildWarningVisible = true;

    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => MoAlertDialog(
        title: warning.title,
        content: Text(warning.message),
        actions: MoDialogActions(
          cancelLabel: 'Discard',
          onCancel: () => Navigator.of(dialogContext).pop(false),
          actions: [
            MoDialogAction(
              'Confirm',
              () => Navigator.of(dialogContext).pop(true),
            ),
          ],
        ),
      ),
    );

    _isUnbuildWarningVisible = false;
    if (_bloc.isClosed) return;
    if (confirmed == true) {
      _bloc.add(ConfirmInsufficientUnbuild(warning, _moId));
    } else {
      _bloc.add(DismissInsufficientUnbuild(warning));
    }
  }
}
