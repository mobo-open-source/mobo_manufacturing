import 'package:flutter/material.dart';
import '../../Rating/review_service.dart';
import '../../globals.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:intl/intl.dart';
import '../../MO/widgets/shimmer_form_loading.dart';
import '../../core/navigation/data_loss_warning_dialog.dart';
import '../../shared/models/scrap_result.dart';
import '../../shared/services/lot_service.dart';
import '../../shared/widgets/edit_dropdown_field.dart';
import '../../shared/widgets/field_label.dart';
import '../../shared/widgets/lot_selector_field.dart';
import '../../shared/widgets/snackbar.dart';
import '../model/scrap.dart';
import '../service/scrap_service.dart';
import '../../shared/widgets/safe_scaffold.dart';
import '../../shared/widgets/mobo/mobo_submit_button.dart';
import '../../shared/widgets/pinned_action_bar.dart';
import '../../shared/widgets/dialog_heading.dart';
import '../../shared/widgets/mobo/mobo_theme.dart';

/// Displays detailed information about a Scrap record.
///
/// Features:
/// • View scrap details (Product, Lot/Serial, MO, Source, Company, Date, Quantity)
/// • Edit scrap details (if state != done)
/// • Validate scrap
/// • Handle insufficient quantity confirmation
/// • Supports dark/light theme UI
///
/// Lot/Serial handling follows `stock.scrap` in Odoo: the field is shown only
/// when the product's `tracking` is 'lot' or 'serial', it is then required, and
/// the quantity is locked to 1 for serial tracking.
///
/// Parameters:
/// • [scrap] → Scrap item basic info passed from list
/// • [refreshScrap] → Callback to refresh parent scrap list
class ScrapDetailPage extends StatefulWidget {
  final ScrapItem scrap;

  /// Callback function to refresh scrap list after update/validation.
  final Future<void> Function() refreshScrap;

  const ScrapDetailPage({
    super.key,
    required this.scrap,
    required this.refreshScrap,
  });

  @override
  State<ScrapDetailPage> createState() => _ScrapDetailPageState();
}

class _ScrapDetailPageState extends State<ScrapDetailPage> {
  /// API response storage lists
  List<Map<String, dynamic>> scrapItem = [];
  List<Map<String, dynamic>> productItem = [];
  List<Map<String, dynamic>> moItem = [];
  List<Map<String, dynamic>> companyItem = [];

  /// Controllers for form fields
  TextEditingController productController = TextEditingController();
  TextEditingController moController = TextEditingController();
  TextEditingController sourceController = TextEditingController();
  TextEditingController dateController = TextEditingController();
  TextEditingController companyController = TextEditingController();
  TextEditingController quantityController = TextEditingController();

  /// UI state flags
  bool isEditing = false;
  bool isLoading = true;
  bool isSaving = false;

  /// Selected dropdown values
  Map<String, dynamic>? selectedProduct;

  Map<String, dynamic>? selectedMO;

  Map<String, dynamic>? selectedCompany;

  /// Lot/serial state — mirrors `tracking` + `lot_id` on `stock.scrap`.
  String tracking = 'none';
  List<LotOption> lots = [];
  LotOption? selectedLot;
  bool isLoadingLots = false;
  String? lotError;

  /// Whether the user may see lot/serial numbers (`stock.group_production_lot`).
  bool hasLotGroup = true;

  /// Selected date value
  DateTime? dateTime;

  /// Snapshot of the last-loaded record, taken by [_captureInitialState]
  /// whenever [_loadOnlineData] finishes. It serves two purposes: telling
  /// whether the user has actually changed anything ([_isDirty]) and rolling
  /// the form back when the edits are discarded ([_restoreInitialState]) —
  /// the rollback is therefore instant and works offline.
  Map<String, dynamic>? _initialProduct;
  Map<String, dynamic>? _initialMO;
  Map<String, dynamic>? _initialCompany;
  LotOption? _initialLot;
  List<LotOption> _initialLots = [];
  String _initialTracking = 'none';
  DateTime? _initialDateTime;
  String _initialProductText = '';
  String _initialMOText = '';
  String _initialCompanyText = '';
  String _initialQuantity = '';
  String _initialSource = '';
  String _initialDate = '';

  /// Whether the record was written on the server (saved or validated) since
  /// the page opened — the list behind is only worth refreshing then.
  bool _hasServerChanges = false;

  bool get _isTracked => hasLotGroup && LotService.isTracked(tracking);

  bool get _isSerial => _isTracked && tracking == 'serial';

  bool get _isDone => scrapItem.isNotEmpty && scrapItem[0]['state'] == 'done';

  /// Whether every required field (Product, Quantity, Lot/Serial when
  /// tracked) is filled in.
  bool get _isFormValid =>
      selectedProduct != null &&
      (double.tryParse(quantityController.text) ?? 0) > 0 &&
      (!_isTracked || selectedLot != null);

  /// Whether any field actually differs from the last-loaded record.
  bool get _isDirty =>
      selectedProduct?['id'] != _initialProduct?['id'] ||
      selectedMO?['id'] != _initialMO?['id'] ||
      selectedCompany?['id'] != _initialCompany?['id'] ||
      selectedLot?.id != _initialLot?.id ||
      quantityController.text.trim() != _initialQuantity.trim() ||
      sourceController.text.trim() != _initialSource.trim() ||
      dateController.text.trim() != _initialDate.trim();

  /// Whether the Save button should be enabled: valid AND changed.
  bool get _canSave => _isFormValid && _isDirty;

  /// Initializes page data on widget load.
  ///
  /// Calls [_loadOnlineData] to fetch scrap details and dropdown lists.
  @override
  void initState() {
    super.initState();
    _loadOnlineData();
  }

  @override
  void dispose() {
    productController.dispose();
    moController.dispose();
    sourceController.dispose();
    dateController.dispose();
    companyController.dispose();
    quantityController.dispose();
    super.dispose();
  }

  /// Loads scrap details and dropdown data from server.
  ///
  /// Fetches:
  /// • Scrap detail data (including `tracking` and `lot_id`)
  /// • Product list
  /// • Manufacturing Order list
  /// • Company list
  /// • Lot/serial numbers of the scrapped product, when it is tracked
  ///
  /// Also:
  /// • Parses date from server
  /// • Initializes text controllers
  /// • Sets selected dropdown values
  /// • Handles null or missing values safely
  Future<void> _loadOnlineData() async {
    final odooScrapService = ScrapService();
    await odooScrapService.initializeClient();
    final scrapId = int.parse(widget.scrap.id.toString());
    final response = await odooScrapService.loadScrapForm(scrapId);
    final productResponse = await odooScrapService.loadProduct();
    final moResponse = await odooScrapService.loadMo();
    final companyResponse = await odooScrapService.loadCompany();
    final lotGroup = await LotService.hasLotGroup();

    if (!mounted) return;

    String formattedDate = '';
    DateTime? parsedDateDone;
    if (response != null && response.isNotEmpty) {
      final dateDone = response[0]['date_done'];
      if (dateDone != null && dateDone is String && dateDone.isNotEmpty) {
        parsedDateDone = DateTime.parse("${dateDone}Z").toLocal();
        formattedDate = DateFormat(
          'MM/dd/yyyy HH:mm:ss',
        ).format(parsedDateDone);
      }
    }

    setState(() {
      scrapItem = response ?? [];
      productItem = productResponse ?? [];
      moItem = moResponse ?? [];
      companyItem = companyResponse ?? [];
      hasLotGroup = lotGroup;
      dateTime = parsedDateDone;

      /// Initialize controllers and selected dropdown values
      if (scrapItem.isNotEmpty) {
        final record = scrapItem[0];

        // Reuse the controllers — recreating them on every reload leaks them.
        productController.text = _many2oneLabel(record['product_id']);
        selectedProduct = _many2oneAsItem(record['product_id']);

        moController.text = _many2oneLabel(record['production_id']);
        selectedMO = _many2oneAsItem(record['production_id']);

        final origin = record['origin'];
        sourceController.text = (origin == null || origin == false)
            ? ''
            : origin.toString();

        dateController.text = formattedDate;

        companyController.text = _many2oneLabel(record['company_id']);
        selectedCompany = _many2oneAsItem(record['company_id']);

        quantityController.text = record['scrap_qty'].toString();

        // Lot/serial state straight from the record.
        final recordTracking = record['tracking'];
        tracking = recordTracking is String && recordTracking.isNotEmpty
            ? recordTracking
            : 'none';
        final lotId = ScrapItem.many2oneId(record['lot_id']);
        selectedLot = lotId == null
            ? null
            : LotOption(
                id: lotId,
                name: ScrapItem.many2oneName(record['lot_id']),
              );

        // Snapshot the freshly-loaded values so `_isDirty` has a baseline and
        // a discard has something to roll back to.
        _captureInitialState();
      }
      isLoading = false;
    });

    // Candidate lots are only needed while editing a tracked product.
    final productId = ScrapItem.many2oneId(
      scrapItem.isEmpty ? null : scrapItem[0]['product_id'],
    );
    if (_isTracked && productId != null) {
      await _loadLotsFor(productId);
      if (!mounted) return;
      // `_loadLotsFor` swaps in the richer lot record, so re-take the
      // baseline — otherwise the rollback would restore the sparse one.
      _captureInitialState();
    }
  }

  /// Records the current form values as the baseline of the loaded record.
  void _captureInitialState() {
    _initialProduct = selectedProduct;
    _initialMO = selectedMO;
    _initialCompany = selectedCompany;
    _initialLot = selectedLot;
    _initialLots = lots;
    _initialTracking = tracking;
    _initialDateTime = dateTime;
    _initialProductText = productController.text;
    _initialMOText = moController.text;
    _initialCompanyText = companyController.text;
    _initialQuantity = quantityController.text;
    _initialSource = sourceController.text;
    _initialDate = dateController.text;
  }

  /// Rolls every edited field back to the baseline taken by
  /// [_captureInitialState]. Purely local, so discarding never waits on — or
  /// depends on — the network.
  void _restoreInitialState() {
    selectedProduct = _initialProduct;
    selectedMO = _initialMO;
    selectedCompany = _initialCompany;
    selectedLot = _initialLot;
    lots = _initialLots;
    tracking = _initialTracking;
    dateTime = _initialDateTime;
    lotError = null;
    productController.text = _initialProductText;
    moController.text = _initialMOText;
    companyController.text = _initialCompanyText;
    quantityController.text = _initialQuantity;
    sourceController.text = _initialSource;
    dateController.text = _initialDate;
  }

  /// Loads the lots of [productId] and keeps any still-valid selection.
  Future<void> _loadLotsFor(int productId) async {
    setState(() => isLoadingLots = true);
    final loaded = await LotService.loadLots(productId);
    if (!mounted) return;
    setState(() {
      lots = loaded;
      isLoadingLots = false;
      // Reuse the loaded record so the dropdown shows the on-hand quantity.
      if (selectedLot != null) {
        selectedLot = loaded.firstWhere(
          (lot) => lot.id == selectedLot!.id,
          orElse: () => selectedLot!,
        );
      }
    });
  }

  /// Display text of an Odoo many2one, or empty when unset.
  String _many2oneLabel(dynamic value) {
    return ScrapItem.many2oneName(value);
  }

  /// Turns an Odoo many2one into the `{id, name}` shape used by the dropdowns.
  Map<String, dynamic>? _many2oneAsItem(dynamic value) {
    final id = ScrapItem.many2oneId(value);
    if (id == null) return null;
    return {'id': id, 'name': ScrapItem.many2oneName(value)};
  }

  /// Builds Product row UI.
  ///
  /// Shows:
  /// • Dropdown when editing
  /// • Text view when read-only
  Widget _productRow(bool isDark) {
    return isEditing
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _fieldLabel('Product', isDark, isRequired: true),
              _productDropdown(),
              SizedBox(height: 12),
            ],
          )
        : _viewRow('Product', productController.text, isDark);
  }

  /// Builds the Lot/Serial row — only for tracked products, like Odoo's
  /// `invisible="not product_id or tracking == 'none'"`.
  Widget _lotRow(bool isDark) {
    if (!_isTracked) return const SizedBox.shrink();

    if (!isEditing) {
      return _viewRow(
        LotService.fieldLabel(tracking),
        selectedLot?.name ?? '',
        isDark,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LotSelectorField(
          tracking: tracking,
          lots: lots,
          selectedLot: selectedLot,
          isLoading: isLoadingLots,
          errorText: lotError,
          onChanged: (lot) {
            setState(() {
              selectedLot = lot;
              lotError = null;
            });
          },
        ),
        const SizedBox(height: 12),
      ],
    );
  }

  /// Builds Manufacturing Order row UI.
  Widget _moRow(bool isDark) {
    return isEditing
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _fieldLabel('Manufacturing Order', isDark),
              _moDropdown(moController),
              SizedBox(height: 12),
            ],
          )
        : _viewRow('Manufacturing Order', moController.text, isDark);
  }

  /// Builds Date row UI.
  Widget _dateRow(bool isDark) {
    return isEditing
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _fieldLabel('Date', isDark),
              _datePickerField(isDark, dateController),
              SizedBox(height: 12),
            ],
          )
        : _viewRow('Date', dateController.text, isDark);
  }

  /// Builds Quantity row UI.
  Widget _quantityRow(bool isDark) {
    return isEditing
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _fieldLabel('Quantity', isDark, isRequired: true),
              _quantityField(isDark, quantityController),
              SizedBox(height: 12),
            ],
          )
        : _viewRow('Quantity', quantityController.text, isDark);
  }

  Widget _viewRow(String label, String value, bool isDark) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              color: isDark ? Colors.grey[400] : Colors.grey[600],
              fontWeight: FontWeight.w500,
            ),
          ),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white70 : Colors.black,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Builds Company row UI.
  Widget _companyRow(bool isDark) {
    return isEditing
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _fieldLabel('Company', isDark),
              _companyDropdown(companyController),
              SizedBox(height: 12),
            ],
          )
        : _viewRow('Company', companyController.text, isDark);
  }

  /// Builds Source Document row UI.
  Widget _sourceRow(bool isDark) {
    return isEditing
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _fieldLabel('Source Document', isDark),
              TextFormField(
                controller: sourceController,
                decoration: _textFieldDecoration(
                  isDark,
                  'Enter Source Document',
                ),
              ),
              SizedBox(height: 12),
            ],
          )
        : _viewRow('Source Document', sourceController.text, isDark);
  }

  /// Builds label text for form fields.
  Widget _fieldLabel(String text, bool isDark, {bool isRequired = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: FieldLabel(
        text: text,
        isRequired: isRequired,
        style: TextStyle(
          color: isDark ? Colors.grey[400] : Colors.grey[600],
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }

  /// Product dropdown with search support.
  ///
  /// Updates:
  /// • Selected product ID
  /// • Selected product name
  /// • Controller text
  /// • Tracking mode + candidate lots (a new product invalidates the old lot)
  Widget _productDropdown() {
    return EditDropdownField(
      key: const ValueKey("productDropdown"),
      fieldName: 'Product',
      idNotNameShow: true,
      isFieldEdit: isEditing,
      items: productItem,
      value: selectedProduct,
      onChanged: _onProductChanged,
    );
  }

  /// Applies a product change: refreshes tracking, clears the stale lot and
  /// reloads the candidate lots of the new product.
  Future<void> _onProductChanged(Map<String, dynamic>? value) async {
    if (value == null) return;

    final newTracking = value['tracking'];
    setState(() {
      selectedProduct = value;
      productController.text = value['name'] ?? '';
      tracking = newTracking is String && newTracking.isNotEmpty
          ? newTracking
          : 'none';
      selectedLot = null;
      lots = [];
      lotError = null;
      if (_isSerial) {
        quantityController.text = '1';
      }
    });

    if (_isTracked && value['id'] is int) {
      await _loadLotsFor(value['id'] as int);
    }
  }

  /// Manufacturing Order dropdown with search.
  Widget _moDropdown(TextEditingController controller) {
    return EditDropdownField(
      key: const ValueKey("moDropdown"),
      fieldName: 'Manufacturing Order',
      idNotNameShow: true,
      isFieldEdit: isEditing,
      items: moItem,
      value: selectedMO,
      onChanged: (value) {
        setState(() {
          selectedMO = value;
          if (value != null) {
            controller.text = value['name'];
          }
        });
      },
    );
  }

  /// Company dropdown with search.
  Widget _companyDropdown(TextEditingController controller) {
    return EditDropdownField(
      key: const ValueKey("companyDropdown"),
      fieldName: 'Company',
      idNotNameShow: true,
      isFieldEdit: isEditing,
      items: companyItem,
      value: selectedCompany,
      onChanged: (value) {
        setState(() {
          selectedCompany = value;
          if (value != null) {
            controller.text = value['name'];
          }
        });
      },
    );
  }

  /// Date & Time picker field.
  ///
  /// Opens:
  /// • Date picker
  /// • Time picker
  ///
  /// Combines selected values into formatted string and keeps [dateTime] in
  /// sync so the picked moment is what actually gets saved.
  Widget _datePickerField(bool isDark, TextEditingController controller) {
    return TextFormField(
      controller: controller,
      readOnly: true,
      decoration: _textFieldDecoration(isDark, "Select Date & Time"),
      onTap: () async {
        final pickedDate = await showDatePicker(
          context: context,
          initialDate: dateTime ?? DateTime.now(),
          firstDate: DateTime(2000),
          lastDate: DateTime(2100),
        );

        if (pickedDate == null || !mounted) return;

        final pickedTime = await showTimePicker(
          context: context,
          initialTime: TimeOfDay.fromDateTime(dateTime ?? DateTime.now()),
        );

        if (pickedTime == null) return;

        final picked = DateTime(
          pickedDate.year,
          pickedDate.month,
          pickedDate.day,
          pickedTime.hour,
          pickedTime.minute,
        );

        setState(() {
          dateTime = picked;
          controller.text = DateFormat('MM/dd/yyyy HH:mm:ss').format(picked);
        });
      },
    );
  }

  /// Quantity input field.
  ///
  /// Read-only for serial-tracked products — Odoo makes `scrap_qty` read-only
  /// when `tracking == 'serial'` because a serial number is a single unit.
  Widget _quantityField(bool isDark, TextEditingController controller) {
    return TextFormField(
      controller: controller,
      keyboardType: TextInputType.number,
      readOnly: _isSerial,
      decoration: _textFieldDecoration(isDark, "Enter Quantity").copyWith(
        helperText: _isSerial
            ? 'Serial numbers are scrapped one unit at a time'
            : null,
        helperStyle: TextStyle(color: isDark ? Colors.white60 : Colors.black54),
      ),
      onChanged: (_) => setState(() {}),
    );
  }

  /// The form's text fields: mobo Event's field ([MoboTheme.fieldDecoration]),
  /// the same fill as the dropdowns beside them.
  InputDecoration _textFieldDecoration(bool isDark, String hint) =>
      MoboTheme.fieldDecoration(isDark, hintText: hint);

  /// Saves the edited scrap record.
  ///
  /// Validates the same rules the Odoo form enforces (positive quantity, a
  /// lot/serial for tracked products) before writing, and reports the server's
  /// own message when the write is rejected.
  Future<void> _saveScrap() async {
    final quantity = double.tryParse(quantityController.text.trim());
    if (quantity == null || quantity <= 0) {
      CustomSnackbar.showError(
        context,
        'You can only enter positive quantities.',
      );
      return;
    }
    if (_isTracked && selectedLot == null) {
      setState(() {
        lotError =
            'Please select a ${LotService.fieldLabel(tracking).toLowerCase()}.';
      });
      CustomSnackbar.showError(
        context,
        'A ${LotService.fieldLabel(tracking).toLowerCase()} is required for this product.',
      );
      return;
    }

    setState(() => isSaving = true);

    final scrapService = ScrapService();
    await scrapService.initializeClient();

    final utcDateTime = (dateTime ?? DateTime.now()).toUtc();
    final formattedDateTime = DateFormat(
      'yyyy-MM-dd HH:mm:ss',
    ).format(utcDateTime);

    final details = <String, dynamic>{
      'product_id': selectedProduct?['id'],
      'production_id': selectedMO?['id'],
      'origin': sourceController.text,
      'date_done': formattedDateTime,
      'company_id': selectedCompany?['id'],
      'scrap_qty': _isSerial ? 1.0 : quantity,
      // Only touch lot_id when the field was actually on screen; otherwise a
      // user without `stock.group_production_lot` would silently wipe the lot.
      if (hasLotGroup)
        // Clear a stale lot when the product is no longer tracked.
        'lot_id': LotService.isTracked(tracking) ? selectedLot?.id : false,
    };

    final result = await scrapService.updateScrap(scrapItem[0]['id'], details);

    if (!mounted) return;
    setState(() => isSaving = false);

    if (!result.success) {
      CustomSnackbar.showError(
        context,
        result.error ?? 'Failed to update scrap',
      );
      return;
    }

    _hasServerChanges = true;
    CustomSnackbar.showSuccess(context, 'Scrap updated successfully');
    await _loadOnlineData();
    if (!mounted) return;
    setState(() => isEditing = false);
    ReviewService().trackSignificantEvent();
    Future.delayed(const Duration(seconds: 3), () {
      if (!mounted) return;
      ReviewService().checkAndShowRating(context);
    });
  }

  /// Drops the unsaved edits and returns to the read-only view.
  void _cancelEdit() {
    setState(() {
      _restoreInitialState();
      isEditing = false;
    });
  }

  /// Handles every back request — the app-bar arrow, the Android back button
  /// and the iOS swipe-back gesture all funnel through here, so all three
  /// behave identically.
  ///
  /// Back is contextual:
  /// • While saving → ignored, so a write is never abandoned half way.
  /// • While editing → it leaves *edit mode*, not the page, asking first when
  ///   there are unsaved changes. A second back then leaves the page, which is
  ///   how the MO form behaves too.
  /// • Otherwise → the page pops, refreshing the list behind it only when the
  ///   record was actually written (saved or validated).
  ///
  /// This is the first case; the `PopScope` below lets the page pop in the
  /// second, so the swipe-back gesture works.
  Future<void> _handleBackRequest() async {
    if (isSaving || !isEditing) return;

    if (_isDirty) {
      final discard = await DataLossWarningDialog.show(
        context: context,
        title: 'Discard Changes?',
        message: 'You have unsaved changes. Do you want to discard them?',
        confirmText: 'Discard',
        cancelText: 'Keep Editing',
      );
      if (discard != true || !mounted) return;
    }
    _cancelEdit();
  }

  /// Validates the scrap, handling the insufficient-quantity confirmation.
  Future<void> _validateScrap() async {
    final scrapService = ScrapService();
    await scrapService.initializeClient();

    final result = await scrapService.validateScrap(
      scrapItem[0]['id'],
      productName: productController.text,
    );

    if (!mounted) return;

    if (result.success) {
      await _onScrapValidated();
      return;
    }

    final warning = result.warning;
    if (warning != null) {
      await _confirmInsufficientQty(scrapService, warning);
      return;
    }

    CustomSnackbar.showError(
      context,
      result.error ?? 'Failed to validate the scrap',
    );
  }

  /// Shows the `stock.warn.insufficient.qty.scrap` confirmation and, if the
  /// user accepts, pushes the scrap through anyway.
  Future<void> _confirmInsufficientQty(
    ScrapService scrapService,
    InsufficientScrapWarning warning,
  ) async {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: MoboTheme.surface(isDark),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        titlePadding: EdgeInsets.zero,
        title: DialogHeading(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
          child: Text(
            "Insufficient Quantity To Scrap",
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
              color: isDark ? Colors.white : Colors.black87,
            ),
          ),
        ),
        content: Text(
          warning.message,
          style: TextStyle(color: isDark ? Colors.white70 : Colors.black87),
        ),
        actions: [
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppStyle.primaryColor,
                    backgroundColor: Colors.transparent,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 12,
                    ),
                    side: BorderSide(color: AppStyle.primaryColor),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: Text(
                    "Discard",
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
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppStyle.primaryColor,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 12,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  child: const Text(
                    "Confirm",
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    final result = await scrapService.confirmScrap(warning);
    if (!mounted) return;

    if (result.success) {
      await _onScrapValidated();
      if (!mounted) return;
      CustomSnackbar.showWarning(
        context,
        'Scrap forced despite insufficient quantity',
      );
    } else {
      CustomSnackbar.showError(
        context,
        result.error ?? 'Something went wrong, Please try again later',
      );
    }
  }

  /// Shared post-validation refresh + review prompt.
  Future<void> _onScrapValidated() async {
    _hasServerChanges = true;
    await _loadOnlineData();
    if (!mounted) return;
    CustomSnackbar.showSuccess(context, 'Scrap validated successfully');
    ReviewService().trackSignificantEvent();
    Future.delayed(const Duration(seconds: 3), () {
      if (!mounted) return;
      ReviewService().checkAndShowRating(context);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final isDark = theme.brightness == Brightness.dark;

    if (scrapItem.isEmpty) {
      return SafeScaffold(
        backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
        appBar: AppBar(
          elevation: 0,
          backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
          title: Text(
            'Scrap Details',
            style: TextStyle(
              color: isDark ? Colors.white : const Color(0xFF1A1A1A),
              fontWeight: FontWeight.w600,
            ),
          ),
          leading: IconButton(
            icon: Icon(
              HugeIcons.strokeRoundedArrowLeft01,
              color: isDark ? Colors.white : Colors.black,
              size: 28,
            ),
            // Nothing can have been edited yet, so a plain pop is correct.
            onPressed: () => Navigator.of(context).maybePop(),
          ),
        ),
        body: Container(
          width: double.infinity,
          color: isDark ? const Color(0xFF121212) : const Color(0xFFF8FAFB),
          child: const LoadingFormShimmer(itemCount: 6),
        ),
      );
    }

    return PopScope(
      canPop: !isSaving && !isEditing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _handleBackRequest();
        } else if (_hasServerChanges) {
          widget.refreshScrap();
        }
      },
      child: SafeScaffold(
        backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
        appBar: AppBar(
          elevation: 0,
          backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
          title: Text(
            'Scrap Details',
            style: TextStyle(
              color: isDark ? Colors.white : const Color(0xFF1A1A1A),
              fontWeight: FontWeight.w600,
            ),
          ),
          leading: IconButton(
            icon: Icon(
              HugeIcons.strokeRoundedArrowLeft01,
              color: isDark ? Colors.white : Colors.black,
              size: 28,
            ),
            // Routed through `maybePop` so the arrow, the system back button
            // and the swipe gesture all run `_handleBackRequest` exactly once.
            onPressed: () => Navigator.of(context).maybePop(),
          ),
          actions: [
            if (isEditing)
              ...[]
            else ...[
              if (!_isDone) ...[
                IconButton(
                  onPressed: () async {
                    setState(() {
                      isEditing = true;
                    });
                  },
                  tooltip: 'Edit Scrap',
                  icon: Icon(
                    HugeIcons.strokeRoundedPencilEdit02,
                    color: isDark ? Colors.white70 : Colors.black54,
                  ),
                ),
                PopupMenuButton<String>(
                  icon: Icon(
                    Icons.more_vert,
                    color: isDark ? Colors.grey[400] : Colors.grey[600],
                    size: 20,
                  ),
                  position: PopupMenuPosition.under,
                  color: isDark ? Colors.grey[900] : Colors.white,
                  elevation: 8,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  itemBuilder: (context) => [
                    PopupMenuItem(
                      value: 'validate',
                      child: Row(
                        children: [
                          Icon(
                            HugeIcons.strokeRoundedCheckmarkCircle01,
                            color: isDark ? Colors.white : Colors.black54,
                            size: 20,
                          ),
                          const SizedBox(width: 12),
                          Text(
                            "Validate",
                            style: TextStyle(
                              fontWeight: FontWeight.w500,
                              color: isDark ? Colors.white : Colors.black54,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  onSelected: (value) async {
                    if (value == 'validate') {
                      await _validateScrap();
                    }
                  },
                ),
              ],
            ],
          ],
        ),
        body: isLoading
            ? Container(
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF2A2A2A) : Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: [
                    BoxShadow(
                      color: isDark
                          ? Colors.black26
                          : Colors.black.withValues(alpha: 0.08),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                width: double.infinity,
                color: isDark
                    ? const Color(0xFF121212)
                    : const Color(0xFFF8FAFB),
                child: const LoadingFormShimmer(itemCount: 6),
              )
            : SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Container(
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
                    padding: const EdgeInsets.all(16.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildHeader(
                          scrapItem[0]['name'],
                          _getStatus(scrapItem[0]['state'])['text']!,
                          _getStatus(scrapItem[0]['state'])['color']!,
                        ),
                        Divider(
                          height: 10,
                          color: isDark ? Colors.grey[700] : Colors.grey[200],
                        ),
                        _productRow(isDark),
                        _lotRow(isDark),
                        _moRow(isDark),
                        _sourceRow(isDark),
                        _companyRow(isDark),
                        _dateRow(isDark),
                        _quantityRow(isDark),
                      ],
                    ),
                  ),
                ),
              ),
        bottomNavigationBar: isEditing ? _buildSaveBar(isDark) : null,
      ),
    );
  }

  /// Returns display status text and color based on scrap state.
  ///
  /// Example:
  /// • draft → Blue
  /// • done → Green
  Map<String, dynamic> _getStatus(String status) {
    switch (status.toLowerCase()) {
      case 'draft':
        return {'text': 'Draft', 'color': Colors.blue};
      case 'done':
        return {'text': 'Done', 'color': Colors.green};
      default:
        return {'text': status.toUpperCase(), 'color': Colors.grey};
    }
  }

  /// Builds header section showing:
  /// • Scrap name
  /// • Status badge
  Widget _buildHeader(String name, String statusText, Color statusColor) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(16),
          topRight: Radius.circular(16),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              name,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white : Colors.grey[900],
                letterSpacing: -0.3,
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: statusColor.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              statusText,
              style: TextStyle(color: statusColor, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  /// Bottom-anchored Save bar shown while editing — enabled only once every
  /// required field is filled in AND something has actually changed. While
  /// saving it stays the brand colour with the wave and "Saving...".
  Widget _buildSaveBar(bool isDark) {
    return PinnedActionBar(
      child: MoboSubmitButton(
        label: 'Save Changes',
        loadingLabel: 'Saving...',
        icon: HugeIcons.strokeRoundedFloppyDisk,
        isLoading: isSaving,
        isReady: _canSave,
        onPressed: _canSave ? _saveScrap : null,
      ),
    );
  }
}
