import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../WorkOrders/model/work_order.dart';
import '../../../../core/company/session/company_session_manager.dart';
import '../../../../globals.dart';
import 'package:hive_ce/hive.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:intl/intl.dart';
import '../../../widgets/shimmer_form_loading.dart';
import '../../MoForm/widgets/mo_form/dialogs/edit_product_line_dialog.dart';
import '../../MoForm/widgets/mo_form/pill_tab_bar.dart';
import '../../../../shared/widgets/duration_picker_sheet.dart';
import '../../../../shared/widgets/edit_dropdown_field.dart';
import '../../../../shared/widgets/field_label.dart';
import '../../../../shared/widgets/mobo/mobo_theme.dart';
import '../../../../shared/widgets/skeleton.dart';
import '../../../../shared/widgets/snackbar.dart';
import '../../MoForm/models/bom.dart';
import '../../MoForm/models/product.dart';
import '../../MoForm/models/stock_move.dart';
import '../../MoForm/models/user_model.dart';
import '../../MoForm/models/work_center.dart';
import '../../MoForm/service/mo_form_service.dart';
import '../../MoForm/widgets/status_chip.dart';
import '../../../services/mo_dates.dart';
import '../../MoForm/widgets/mo_form/detail_row_widget.dart';
import '../../MoForm/widgets/mo_table_card.dart';
import '../bloc/create_mo_bloc.dart';
import '../bloc/create_mo_event.dart';
import '../bloc/create_mo_state.dart';
import '../model/bom_model.dart';
import '../service/hive/models.dart';
import '../service/mo_list_service.dart';
import '../../../../shared/widgets/section_list_state.dart';
import '../../../../shared/widgets/dialog_heading.dart';
import '../../../../shared/widgets/mobo/mobo_loader.dart';

/// One row of the Components tab, with where its line is kept so that tapping
/// it can edit or delete the right one.
class _ComponentRow {
  const _ComponentRow({
    required this.line,
    required this.fromBom,
    required this.index,
  });

  /// The line as shown — a BOM line already scaled to the MO quantity.
  final BomLineModel line;

  /// Whether it came from the selected BOM rather than being added by hand.
  final bool fromBom;

  /// Position in `bomComponents` (when [fromBom]) or `manualComponents`.
  final int index;
}

/// A screen for creating a new Manufacturing Order (MO) in a Flutter application.
/// Allows selection of product, BOM, quantity, dates, responsible person,
/// manual addition of components and work orders, and final submission to Odoo.
class CreateMOViewPage extends StatefulWidget {
  const CreateMOViewPage({super.key});

  @override
  State<CreateMOViewPage> createState() => _CreateMOViewPageState();
}

/// State management for [CreateMOViewPage].
/// Handles form state, local caching with Hive, Odoo data fetching,
/// BOM auto-selection, component/work order management, and MO creation.
class _CreateMOViewPageState extends State<CreateMOViewPage> {
  // Odoo opens a new MO with a quantity of 1.
  final TextEditingController _productQtyController = TextEditingController(
    text: '1',
  );
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  int? selectedProduct;
  int? selectedComponents;
  int? selectedWorkCenter;
  int? selectedBom;
  int? selectedUser;
  DateTime? scheduledDate;
  DateTime? endDate;
  String? errorMessage;
  String errorPopupMessage = '';
  String? selectedComponentName;
  bool isFormValid = false;
  String operation = '';
  String expectedDuration = '';
  String workCenter = '';

  List<Product> products = [];
  List<Bom> billOfMaterial = [];

  /// The BoMs of the chosen product, as Odoo's BoM field offers them.
  List<Bom> _productBoms = [];
  List<UserModel> users = [];
  List<StockMove> moveProducts = [];
  List<WorkCenter> workCenters = [];

  /// Rows that came from the selected BOM. They go away with the BOM (cleared
  /// or swapped), unlike the manual rows below, which the user added by hand
  /// and which stay put — the same split Odoo makes between BOM-generated and
  /// manually added lines.
  List<WorkOrder> bomWorkOrders = [];
  List<WorkOrder> manualWorkOrders = [];
  List<BomLineModel> bomComponents = [];
  List<BomLineModel> manualComponents = [];

  /// Quantity the selected BOM yields; its component quantities are per this
  /// amount, so they scale by (MO quantity / [bomQty]).
  double bomQty = 1.0;

  /// Hand edits to BOM lines, by position in [bomComponents]. An edited line
  /// holds the quantity that was typed, so it no longer follows the MO
  /// quantity.
  final Map<int, BomLineModel> _bomLineEdits = {};

  /// Positions in [bomComponents] the user deleted.
  final Set<int> _removedBomLines = {};

  List<WorkOrder> get workOrders => [...bomWorkOrders, ...manualWorkOrders];

  double get _moQty => double.tryParse(_productQtyController.text.trim()) ?? 0;

  /// Replaces the BOM's lines. The edits and deletions made to the previous
  /// lines belonged to them, so they go too.
  void _setBomComponents(List<BomLineModel> lines) {
    bomComponents = lines;
    _bomLineEdits.clear();
    _removedBomLines.clear();
  }

  /// Every component line to show and send, BOM lines first.
  ///
  /// BOM lines are scaled to the MO quantity, as Odoo does — doubling the
  /// quantity doubles what each component consumes — unless the user edited
  /// them; deleted ones are left out.
  List<_ComponentRow> get _componentRows {
    final scale = _moQty / bomQty;
    return [
      for (var i = 0; i < bomComponents.length; i++)
        if (!_removedBomLines.contains(i))
          _ComponentRow(
            line:
                _bomLineEdits[i] ??
                BomLineModel(
                  productId: bomComponents[i].productId,
                  productName: bomComponents[i].productName,
                  // Rounded so 0.1 x 3 reads 0.3, not 0.30000000000000004.
                  toConsume:
                      (bomComponents[i].toConsume * scale * 1e6).round() / 1e6,
                ),
            fromBom: true,
            index: i,
          ),
      for (var i = 0; i < manualComponents.length; i++)
        _ComponentRow(line: manualComponents[i], fromBom: false, index: i),
    ];
  }

  List<BomLineModel> get _allComponents => [
    for (final row in _componentRows) row.line,
  ];

  late TextEditingController _toConsumeController;
  late TextEditingController _operationController;
  late TextEditingController _expectedDurationController;
  String toConsume = "";
  bool _isLoading = true;

  // Controllers, form keys, selection variables, lists...

  /// Initializes controllers and triggers initial data loading after first frame.
  @override
  void initState() {
    super.initState();
    _toConsumeController = TextEditingController(text: '1.0');
    _operationController = TextEditingController();
    _expectedDurationController = TextEditingController(text: '00:00');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadInitialData();
    });
  }

  /// Cleans up text controllers when the widget is removed from the tree.
  @override
  void dispose() {
    _toConsumeController.dispose();
    _operationController.dispose();
    _expectedDurationController.dispose();
    _productQtyController.dispose();
    super.dispose();
  }

  /// Loads products, BOMs, users, and work centers either from Hive cache
  /// or from Odoo server (and then caches them).
  ///
  /// Updates UI loading state and populates corresponding lists.
  Future<void> _loadInitialData() async {
    setState(() => _isLoading = true);

    var fromCache = false;
    try {
      final productBox = await Hive.openBox<HiveProduct>('products');
      final bomBox = await Hive.openBox<HiveBom>('bom');
      final userBox = await Hive.openBox<HiveUserModel>('users');
      final workCenterBox = await Hive.openBox<HiveWorkCenter>('workCenters');

      if (productBox.isNotEmpty &&
          bomBox.isNotEmpty &&
          userBox.isNotEmpty &&
          workCenterBox.isNotEmpty) {
        products = productBox.values
            .map((hiveP) => Product(id: hiveP.id, name: hiveP.name))
            .toList();

        billOfMaterial = bomBox.values
            .map((hiveB) => Bom(id: hiveB.id, name: hiveB.name))
            .toList();

        users = userBox.values
            .map((hiveU) => UserModel(id: hiveU.id, name: hiveU.name))
            .toList();

        workCenters = workCenterBox.values
            .map((hiveW) => WorkCenter(id: hiveW.id, name: hiveW.name))
            .toList();
        fromCache = true;
      }
      await _applyDefaultResponsible();
    } catch (e) {
      // An unreadable cache is only a slower start: the server is asked below.
    }

    // The cached lists open the form at once, but they are only what was there
    // when they were last filled — a variant or a BoM created since is missing,
    // which left a new variant without its BoM. So they are always refreshed.
    if (fromCache && mounted) setState(() => _isLoading = false);
    try {
      await _refreshFromServer();
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  /// Reads the products, BoMs, users and work centers from Odoo, shows them and
  /// keeps them as the cache for next time. A list that comes back empty (the
  /// request failed) leaves what is on screen as it was.
  Future<void> _refreshFromServer() async {
    try {
      final odooService = MoFormService();
      await odooService.initializeClient();

      final fetchedProducts = await odooService.loadProducts();
      final fetchedBoms = await odooService.loadBom();
      final fetchedUsers = await odooService.loadUsers();
      final fetchedWorkCenters = await odooService.loadWorkCenters();
      if (!mounted) return;

      setState(() {
        if (fetchedProducts.isNotEmpty) products = fetchedProducts;
        if (fetchedBoms.isNotEmpty) billOfMaterial = fetchedBoms;
        if (fetchedUsers.isNotEmpty) users = fetchedUsers;
        if (fetchedWorkCenters.isNotEmpty) workCenters = fetchedWorkCenters;
      });
      await _applyDefaultResponsible();
      if (mounted) setState(() {});

      // Each cache is rewritten only when the server's list differs from it,
      // so opening the form does not rewrite four boxes every time.
      final productBox = await Hive.openBox<HiveProduct>('products');
      if (_differs(productBox.values.map((p) => (p.id, p.name)), [
        for (final p in fetchedProducts) (p.id, p.name),
      ])) {
        await productBox.clear();
        await productBox.addAll(
          fetchedProducts.map((p) => HiveProduct(id: p.id, name: p.name)),
        );
      }
      final bomBox = await Hive.openBox<HiveBom>('bom');
      if (_differs(bomBox.values.map((b) => (b.id, b.name)), [
        for (final b in fetchedBoms) (b.id, b.name),
      ])) {
        await bomBox.clear();
        await bomBox.addAll(
          fetchedBoms.map((b) => HiveBom(id: b.id, name: b.name)),
        );
      }
      final userBox = await Hive.openBox<HiveUserModel>('users');
      if (_differs(userBox.values.map((u) => (u.id, u.name)), [
        for (final u in fetchedUsers) (u.id, u.name),
      ])) {
        await userBox.clear();
        await userBox.addAll(
          fetchedUsers.map((u) => HiveUserModel(id: u.id, name: u.name)),
        );
      }
      final workCenterBox = await Hive.openBox<HiveWorkCenter>('workCenters');
      if (_differs(workCenterBox.values.map((w) => (w.id, w.name)), [
        for (final w in fetchedWorkCenters) (w.id, w.name),
      ])) {
        await workCenterBox.clear();
        await workCenterBox.addAll(
          fetchedWorkCenters.map((w) => HiveWorkCenter(id: w.id, name: w.name)),
        );
      }
    } catch (e) {
      // Offline or refused: the cached lists, if any, stay in use.
    }
  }

  /// Whether [fetched] — a non-empty answer from the server — differs from
  /// what [cached] holds. An empty answer never replaces the cache.
  static bool _differs(
    Iterable<(int, String)> cached,
    List<(int, String)> fetched,
  ) {
    if (fetched.isEmpty) return false;
    final old = cached.toList();
    if (old.length != fetched.length) return true;
    for (var i = 0; i < old.length; i++) {
      if (old[i] != fetched[i]) return true;
    }
    return false;
  }

  /// Pre-fills Responsible with the signed-in user, as Odoo does for a new MO.
  /// The user can still change or clear it afterwards.
  Future<void> _applyDefaultResponsible() async {
    if (selectedUser != null) return;

    final session = await CompanySessionManager.getCurrentSession();
    final uid = session?.userId;
    if (uid == null || uid <= 0) return;

    // The dropdown labels its pick from `users`; if the signed-in user isn't
    // in that list (e.g. an older cache), add them from the session instead of
    // showing a blank/unknown responsible.
    if (!users.any((u) => u.id == uid)) {
      final name = session?.userName;
      if (name == null || name.isEmpty) return;
      users = [...users, UserModel(id: uid, name: name)];
    }
    selectedUser = uid;
  }

  /// The user with [id] from [users], or null when it isn't listed.
  UserModel? _userById(int? id) {
    if (id == null) return null;
    for (final u in users) {
      if (u.id == id) return u;
    }
    return null;
  }

  /// Validates the main form and updates [isFormValid] flag.
  void _validateForm() {
    setState(() {
      isFormValid = _formKey.currentState?.validate() ?? false;
    });
  }

  /// Whether every required field (Product, Quantity) is filled in.
  /// Bill of Material is optional — a product without one just creates an
  /// MO with no components/work orders pre-filled.
  /// True while the BOM's components and work orders are being fetched, so the
  /// tabs show a placeholder and Create waits for the real rows.
  bool _isBomLoading = false;

  /// Identifies the latest BOM lookup; a lookup only clears [_isBomLoading]
  /// while it is still the latest one, so an outdated response can't hide the
  /// placeholder of a newer one.
  int _bomLoadSeq = 0;

  bool get _canCreateMo =>
      !_isBomLoading &&
      selectedProduct != null &&
      (double.tryParse(_productQtyController.text) ?? 0) > 0;

  /// Builds the product selection row with auto BOM loading logic.
  ///
  /// When a product is selected, attempts to load associated BOMs,
  /// auto-selects the first one, and populates components & work orders.
  Widget _buildProductSelection() {
    final selected = selectedProduct != null
        ? products.firstWhere(
            (p) => p.id == selectedProduct,
            orElse: () => Product(id: selectedProduct!, name: 'Unknown'),
          )
        : null;

    final moItemProduct = selected != null
        ? {
            'product_id': [selected.id, selected.name],
          }
        : {'product_id': null};
    return DetailRowWidget(
      label: 'Product',
      value: selected != null ? selected.name : 'Select a product',

      isEditable: true,
      isEditing: true,
      isRequired: true,
      moItem: moItemProduct,

      billOfMaterial: billOfMaterial,
      products: products,
      users: users,
      onEditTapped: () {},
      onProductChanged: (value) async {
        final productId = value?['id'] as int?;

        // A different (or cleared) product invalidates the BOM, and with it
        // everything that BOM generated — drop those right away rather than
        // after the lookups below, so stale rows never linger on screen.
        final seq = ++_bomLoadSeq;
        setState(() {
          selectedProduct = productId;
          _productBoms = [];
          selectedBom = null;
          _setBomComponents([]);
          bomWorkOrders = [];
          bomQty = 1.0;
          _isBomLoading = productId != null;
        });
        if (productId == null) {
          _validateForm();
          return;
        }

        try {
          final newBoms = await _bomsOf(productId);

          // The product or the BOM was changed or cleared again while this
          // was loading.
          if (!mounted || seq != _bomLoadSeq) return;

          setState(() => _productBoms = newBoms);
          final autoBom = _autoSelectBom(newBoms);
          if (autoBom != null) {
            setState(() => selectedBom = autoBom.id);
            // The user picked this exact product, so keep it rather than
            // snapping to the BOM template's default variant.
            await _loadBomDetails(autoBom.id, syncProduct: false);
          }
        } finally {
          if (mounted && seq == _bomLoadSeq) {
            setState(() => _isBomLoading = false);
          }
        }
        _validateForm();
      },
    );
  }

  /// Fills the components and work orders from [bomId]; with [syncProduct],
  /// also switches Product to the BOM's own product (Odoo does this when a BOM
  /// is picked).
  ///
  /// Drops the result if the BOM was cleared or swapped while the lookups were
  /// in flight, so a slow response can't bring back rows the user just removed.
  Future<void> _loadBomDetails(int bomId, {bool syncProduct = true}) async {
    final odooMoService = MoListService();
    await odooMoService.initializeClient();

    final bomHeader = await odooMoService.loadBomHeader(bomId);
    final components = await odooMoService.loadBomComponents(bomId);
    final workOrdersFromBom = await odooMoService.loadWorkOrdersByBom(bomId);

    if (!mounted || selectedBom != bomId) return;

    setState(() {
      _setBomComponents(components);
      bomWorkOrders = workOrdersFromBom;
      bomQty = (bomHeader?['bom_qty'] as num?)?.toDouble() ?? 1.0;
      final variantId = bomHeader?['variant_id'];
      if (syncProduct && variantId is int && variantId > 0) {
        selectedProduct = variantId;
      }
    });

    // The product may have just changed with the BoM: offer that product's
    // BoMs from now on, as Odoo's BoM field does.
    final productId = selectedProduct;
    if (syncProduct && productId != null) {
      final boms = await _bomsOf(productId);
      if (mounted && selectedProduct == productId) {
        setState(() => _productBoms = boms);
      }
    }
  }

  /// The BoMs a new MO of [productId] may use, the one Odoo fills in first;
  /// empty when they cannot be read.
  Future<List<Bom>> _bomsOf(int productId) async {
    try {
      final session = await CompanySessionManager.getCurrentSession();
      return await MoFormService().loadBomsForProduct(
        productId,
        companyId: session?.companyId,
      );
    } catch (_) {
      return [];
    }
  }

  /// What the BoM field offers: the chosen product's BoMs, or — before a
  /// product is chosen — every BoM, picking one then sets the product.
  List<Bom> get _bomChoices =>
      selectedProduct != null ? _productBoms : billOfMaterial;

  /// The BoM with [id], from the product's BoMs or the full list.
  Bom? _bomById(int id) {
    for (final bom in [..._productBoms, ...billOfMaterial]) {
      if (bom.id == id) return bom;
    }
    return null;
  }

  /// Selects the first available BOM from the list (simple auto-select strategy).
  ///
  /// Returns `null` if the list is empty.
  Bom? _autoSelectBom(List<Bom> boms) {
    if (boms.isEmpty) return null;
    return boms.first;
  }

  /// Builds the quantity input row for the manufactured product.
  Widget _buildQuantityField() {
    return DetailRowWidget(
      label: 'Quantity',
      value: _productQtyController.text.isEmpty
          ? '0'
          : _productQtyController.text,
      isEditable: true,
      isEditing: true,
      isRequired: true,
      // Seeds the field's initial text (it only reads this once).
      moItem: {'product_qty': _productQtyController.text, 'qty_produced': 0},
      billOfMaterial: billOfMaterial,
      products: products,
      users: users,
      onEditTapped: () {},
      onQtyChanged: (newValue) {
        setState(() {
          _productQtyController.text = newValue;
        });
        _validateForm();
      },
    );
  }

  /// Builds the Bill of Materials selection row.
  ///
  /// When BOM changes → reloads components and work orders.
  Widget _buildBOMSelection() {
    // Named from the BoMs read with the product, so a BoM the cached list
    // has never seen is no longer "Unknown" until the order is saved.
    final selectedB = selectedBom != null
        ? (_bomById(selectedBom!) ?? Bom(id: selectedBom!, name: 'Loading…'))
        : null;

    final moItemBom = selectedB != null
        ? {
            'bom_id': [selectedB.id, selectedB.name],
          }
        : {'bom_id': null};

    return DetailRowWidget(
      label: 'Bill of Material',
      value: selectedBom != null ? selectedB!.name : 'Select BOM',
      isEditable: true,
      isEditing: true,
      moItem: moItemBom,

      billOfMaterial: _bomChoices,
      products: products,
      users: users,
      onEditTapped: () {},
      onBomChanged: (value) async {
        final bomId = value?['id'] as int?;

        // Swapping or clearing the BOM drops what the old one generated; the
        // components and work orders added by hand are kept. The product stays
        // as it is, like in Odoo.
        final seq = ++_bomLoadSeq;
        setState(() {
          selectedBom = bomId;
          _setBomComponents([]);
          bomWorkOrders = [];
          bomQty = 1.0;
          _isBomLoading = bomId != null;
        });
        if (bomId != null) {
          try {
            await _loadBomDetails(bomId);
          } finally {
            if (mounted && seq == _bomLoadSeq) {
              setState(() => _isBomLoading = false);
            }
          }
        }
        _validateForm();
      },
    );
  }

  /// Builds the scheduled start date picker row.
  Widget _buildScheduledDate() {
    return DetailRowWidget(
      label: 'Scheduled Date',
      value: scheduledDate != null
          ? DateFormat('dd/MM/yyyy').format(scheduledDate!)
          : '',
      selectedDate: scheduledDate,
      lastDate: latestScheduledDate(endDate),
      isEditable: true,
      isEditing: true,
      moItem: {'date_start': null},
      billOfMaterial: billOfMaterial,
      products: products,
      users: users,
      onEditTapped: () {},
      onScheduleDateChanged: (pickedDate) {
        setState(() {
          scheduledDate = pickedDate;
        });
      },
      onScheduleDateCleared: () {
        setState(() {
          scheduledDate = null;
        });
      },
    );
  }

  /// Builds the expected end date picker row.
  Widget _buildEndDate() {
    return DetailRowWidget(
      label: 'End Date',
      value: endDate != null ? DateFormat('dd/MM/yyyy').format(endDate!) : '',
      selectedDate: endDate,
      firstDate: earliestEndDate(scheduledDate),
      isEditable: true,
      isEditing: true,
      moItem: {'date_finished': null},
      billOfMaterial: billOfMaterial,
      products: products,
      users: users,
      onEditTapped: () {},
      onEndDateChanged: (pickedDate) {
        setState(() {
          endDate = pickedDate;
        });
      },
      onEndDateCleared: () {
        setState(() {
          endDate = null;
        });
      },
    );
  }

  /// Builds the responsible user selection row.
  Widget _buildResponsibleSelection() {
    final selectedU = _userById(selectedUser);
    return DetailRowWidget(
      label: 'Responsible',
      value: selectedU?.name ?? 'Select responsible',
      isEditable: true,
      isEditing: true,
      moItem: {
        'user_id': selectedU != null ? [selectedU.id, selectedU.name] : null,
      },
      billOfMaterial: billOfMaterial,
      products: products,
      users: users,
      onEditTapped: () {},
      onUserChanged: (value) {
        setState(() {
          selectedUser = value?['id'];
        });
      },
    );
  }

  /// The "New MO" app bar, shared by the form and its loading placeholder so
  /// the header doesn't jump when the form appears.
  PreferredSizeWidget _buildAppBar(BuildContext context, bool isDark) {
    return AppBar(
      backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      leading: Container(
        margin: const EdgeInsets.all(8),
        child: IconButton(
          icon: Icon(
            HugeIcons.strokeRoundedArrowLeft01,
            color: isDark ? Colors.white : Colors.black,
            size: 24,
          ),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      title: Text(
        'New MO',
        style: TextStyle(
          color: isDark ? Colors.white : const Color(0xFF1A1A1A),
          fontWeight: FontWeight.w600,
          fontSize: 20,
        ),
      ),
      automaticallyImplyLeading: false,
    );
  }

  /// Shimmer placeholder shown while the products, BOMs, users and work
  /// centers load — the same one the MO detail screen uses, in place of a
  /// centred spinner.
  Widget _buildLoadingScaffold(BuildContext context, bool isDark) {
    return Scaffold(
      backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
      appBar: _buildAppBar(context, isDark),
      body: SafeArea(
        child: Container(
          width: double.infinity,
          color: isDark ? Colors.grey[900] : Colors.grey[50],
          child: const LoadingFormShimmer(itemCount: 6),
        ),
      ),
    );
  }

  /// Main build method — constructs the full screen with:
  ///   - AppBar
  ///   - Form validation
  ///   - Loading overlay
  ///   - Manufacturing details card
  ///   - Components / Work Orders tabs
  ///   - Create button with BLoC integration
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final isDark = theme.brightness == Brightness.dark;
    if (_isLoading) return _buildLoadingScaffold(context, isDark);
    return RepositoryProvider(
      create: (_) => MoListService()..initializeClient(),
      child: BlocProvider(
        create: (context) => CreateMOBloC(context.read<MoListService>()),
        child: BlocConsumer<CreateMOBloC, CreateMOState>(
          listener: (context, state) {
            if (state.errorMessage.isNotEmpty) {
              CustomSnackbar.showError(context, state.errorMessage);
            }

            if (state.isSuccess) {
              Navigator.of(context).pop(true);
            }
          },
          builder: (context, state) {
            if (state.isLoading && products.isEmpty) {
              return _buildLoadingScaffold(context, isDark);
            }

            return Form(
              key: _formKey,
              onChanged: _validateForm,
              child: Scaffold(
                backgroundColor: isDark ? Colors.grey[900] : Colors.grey[50],
                appBar: _buildAppBar(context, isDark),
                body: SafeArea(
                  child: Stack(
                    children: [
                      Container(
                        color: isDark ? Colors.grey[900] : Colors.grey[50],
                        child: DefaultTabController(
                          length: 2,
                          child: Column(
                            children: [
                              Expanded(
                                child: SingleChildScrollView(
                                  padding: const EdgeInsets.all(16),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      if (errorMessage != null)
                                        Container(
                                          margin: const EdgeInsets.only(
                                            bottom: 24,
                                          ),
                                          decoration: BoxDecoration(
                                            color: isDark
                                                ? Colors.grey[850]
                                                : Colors.white,
                                            borderRadius: BorderRadius.circular(
                                              16,
                                            ),
                                            boxShadow: [
                                              BoxShadow(
                                                color: isDark
                                                    ? Colors.black.withValues(
                                                        alpha: 0.18,
                                                      )
                                                    : Colors.black.withValues(
                                                        alpha: 0.06,
                                                      ),
                                                blurRadius: 12,
                                                offset: const Offset(0, 4),
                                              ),
                                            ],
                                          ),
                                          child: Padding(
                                            padding: const EdgeInsets.all(16.0),
                                            child: Row(
                                              children: [
                                                Icon(
                                                  Icons.error_outline,
                                                  color: Colors.red,
                                                  size: 20,
                                                ),
                                                const SizedBox(width: 12),
                                                Expanded(
                                                  child: Text(
                                                    errorMessage!,
                                                    style: TextStyle(
                                                      color: Colors.red,
                                                      fontWeight:
                                                          FontWeight.w500,
                                                      fontSize: 14,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),

                                      Container(
                                        margin: const EdgeInsets.only(
                                          bottom: 24,
                                        ),
                                        decoration: BoxDecoration(
                                          color: isDark
                                              ? Colors.grey[850]
                                              : Colors.white,
                                          borderRadius: BorderRadius.circular(
                                            16,
                                          ),
                                          boxShadow: [
                                            BoxShadow(
                                              color: isDark
                                                  ? Colors.black.withValues(
                                                      alpha: 0.18,
                                                    )
                                                  : Colors.black.withValues(
                                                      alpha: 0.06,
                                                    ),
                                              blurRadius: 12,
                                              offset: const Offset(0, 4),
                                            ),
                                          ],
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Padding(
                                              padding:
                                                  const EdgeInsets.fromLTRB(
                                                    16,
                                                    16,
                                                    16,
                                                    12,
                                                  ),
                                              child: Text(
                                                'Manufacturing Details',
                                                style: TextStyle(
                                                  fontSize: 18,
                                                  fontWeight: FontWeight.w600,
                                                  color: isDark
                                                      ? Colors.white
                                                      : Colors.grey[900],
                                                ),
                                              ),
                                            ),
                                            // Outside the content padding so
                                            // the rule runs edge to edge.
                                            Divider(
                                              height: 1,
                                              color: isDark
                                                  ? Colors.grey[700]
                                                  : Colors.grey[200],
                                            ),
                                            Padding(
                                              padding:
                                                  const EdgeInsets.fromLTRB(
                                                    16,
                                                    8,
                                                    16,
                                                    16,
                                                  ),
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  _buildProductSelection(),
                                                  _buildQuantityField(),
                                                  _buildBOMSelection(),
                                                  _buildScheduledDate(),
                                                  _buildEndDate(),
                                                  _buildResponsibleSelection(),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      // Same switcher as the MO detail form.
                                      // Only vertical padding here — the
                                      // outer scroll view's own 16px already
                                      // supplies the horizontal inset, so
                                      // adding it again here was pushing the
                                      // pills in further than the card above.
                                      const Padding(
                                        padding: EdgeInsets.symmetric(
                                          vertical: 16.0,
                                        ),
                                        child: PillTabBar(
                                          tabs: ['Components', 'Work Orders'],
                                        ),
                                      ),

                                      Container(
                                        margin: const EdgeInsets.only(
                                          bottom: 24,
                                        ),
                                        decoration: BoxDecoration(
                                          color: isDark
                                              ? Colors.grey[850]
                                              : Colors.white,
                                          borderRadius: BorderRadius.circular(
                                            16,
                                          ),
                                          boxShadow: [
                                            BoxShadow(
                                              color: isDark
                                                  ? Colors.black.withValues(
                                                      alpha: 0.18,
                                                    )
                                                  : Colors.black.withValues(
                                                      alpha: 0.06,
                                                    ),
                                              blurRadius: 12,
                                              offset: const Offset(0, 4),
                                            ),
                                          ],
                                        ),
                                        // Event's create-form section
                                        // panel: 20 inside, the heading
                                        // and the list or its empty state.
                                        child: Padding(
                                          padding: const EdgeInsets.all(20),
                                          child: Column(
                                            children: [
                                              SizedBox(
                                                height: 300,
                                                // One solid slab while the BOM's
                                                // components and work orders load.
                                                child: _isBomLoading
                                                    ? const SkeletonCard(
                                                        radius: 14,
                                                        height: 300,
                                                      )
                                                    : TabBarView(
                                                        // Tabs change only when
                                                        // tapped, never by
                                                        // swiping.
                                                        physics:
                                                            const NeverScrollableScrollPhysics(),
                                                        children: [
                                                          _productTable(),
                                                          _workOrderTable(),
                                                        ],
                                                      ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      // While the order is created the Create button shows
                      // its own "Saving…"; the form only stops taking input,
                      // with no second loader over it.
                      if (state.isLoading)
                        const Positioned.fill(
                          child: AbsorbPointer(child: SizedBox.expand()),
                        ),
                    ],
                  ),
                ),
                // Pinned to the bottom like the MO edit screen's Save button,
                // instead of scrolling away at the end of the form.
                bottomNavigationBar: Padding(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    8,
                    16,
                    MediaQuery.of(context).padding.bottom + 12,
                  ),
                  child: SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: !_canCreateMo
                          ? null
                          : () {
                              final allComponents = _allComponents;
                              final moData = {
                                'moCreate': {
                                  'product_id': selectedProduct,
                                  'product_qty': _moQty,
                                  'bom_id': selectedBom,
                                  'user_id': selectedUser,
                                  // A cleared date is left out so Odoo applies
                                  // its own: start defaults to now and the end
                                  // is computed from the start and operations.
                                  if (scheduledDate != null)
                                    'date_start': DateFormat(
                                      'yyyy-MM-dd',
                                    ).format(scheduledDate!),
                                  if (endDate != null)
                                    'date_finished': DateFormat(
                                      'yyyy-MM-dd',
                                    ).format(endDate!),
                                },
                                'productData': allComponents.map((comp) {
                                  return {
                                    'product_id': comp.productId,
                                    'product_uom_qty': comp.toConsume,
                                  };
                                }).toList(),
                                'workOrderData': [
                                  // BoM operations carry their operation id,
                                  // so Odoo links the work order to it and
                                  // works out the duration for the quantity.
                                  for (final wo in bomWorkOrders)
                                    {
                                      'name': wo.operation,
                                      'workcenter_id': wo.workCenterId,
                                      'operation_id': wo.id,
                                      'product_uom_id': 1,
                                    },
                                  for (final wo in manualWorkOrders)
                                    {
                                      'name': wo.operation,
                                      'workcenter_id': wo.workCenterId,
                                      'duration_expected': wo.expectedDuration,
                                      'product_uom_id': 1,
                                    },
                                ],
                                // Untouched BoM: Odoo builds the components,
                                // finished/by-product moves and work orders
                                // itself, exactly as its own form does.
                                'useBomDefaults':
                                    selectedBom != null &&
                                    _bomLineEdits.isEmpty &&
                                    _removedBomLines.isEmpty &&
                                    manualComponents.isEmpty &&
                                    manualWorkOrders.isEmpty,
                              };
                              context.read<CreateMOBloC>().add(
                                CreateManufacturingOrder(moData),
                              );
                            },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppStyle.primaryColor,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        // A fixed 48: the wave loader is taller than the label, and
                        // would otherwise make the button grow when saving starts.
                        fixedSize: const Size.fromHeight(48),
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        elevation: 0,
                        shadowColor: Colors.transparent,
                        // Grey only while the form is not complete; brand
                        // with "Saving…" while the order is created.
                        disabledBackgroundColor: disabledButtonColors(
                          isDark,
                          busy: state.isLoading,
                        ).background,
                        disabledForegroundColor: MoboTheme.disabledButtonText,
                      ),
                      icon: state.isLoading
                          ? const SizedBox.shrink()
                          : const Icon(
                              HugeIcons.strokeRoundedNoteAdd,
                              color: Colors.white,
                              size: 20,
                            ),
                      label: state.isLoading
                          ? const ButtonLoading(fontSize: 16, loaderSize: 24)
                          : Text(
                              "Create Manufacturing Order",
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                                fontSize: 16,
                              ),
                            ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  /// Opens a dialog to manually add a new work order (operation + work center + duration).
  /// A compact text field styled like the Profile screen's editable field:
  /// filled background, border only appears (in brand color) on focus.
  /// Matches `_buildMoboTextField` on the MO edit/detail screen so the
  /// Create and Edit dialogs read as the same design.
  Widget _buildMoboTextField({
    required bool isDark,
    TextEditingController? controller,
    String? hintText,
    TextInputType? keyboardType,
    ValueChanged<String>? onChanged,
    bool readOnly = false,
    VoidCallback? onTap,
  }) {
    return Focus(
      child: Builder(
        builder: (context) {
          final hasFocus = Focus.of(context).hasFocus;
          return Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              color: MoboTheme.inputFill(isDark),
              border: Border.all(
                color: hasFocus ? MoboTheme.primaryColor : Colors.transparent,
                width: hasFocus ? 2 : 1,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: controller,
                      keyboardType: keyboardType,
                      style: MoboTheme.fieldValueStyle(isDark),
                      readOnly: readOnly,
                      onTap: onTap,
                      decoration: InputDecoration(
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        isDense: true,
                        contentPadding: EdgeInsets.zero,
                        hintText: hintText,
                        hintStyle: MoboTheme.fieldHintStyle(isDark),
                      ),
                      cursorColor: MoboTheme.primaryColor,
                      onChanged: onChanged,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _showAddWorkOrderDialog() {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // These controllers/fields live on the State (so the work order form
    // dialog can read them from its actions), not freshly created per dialog
    // open — without this reset, reopening the dialog after adding (or
    // cancelling) a work order showed whatever was typed last time.
    _operationController.clear();
    _expectedDurationController.text = '00:00';
    operation = '';
    expectedDuration = '00:00';
    workCenter = '';
    selectedWorkCenter = null;
    errorPopupMessage = '';

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final canAddWorkOrder =
                _operationController.text.trim().isNotEmpty &&
                selectedWorkCenter != null;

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
              actionsPadding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
              title: DialogHeading(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        "Add Work Order",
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
                          onPressed: () => Navigator.pop(context),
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
                  // Fixed, not just capped: unlike the Detail screen's
                  // dialog (whose Expected/Real Duration fields sit side by
                  // side in a `Row` of `Expanded`s that forces the full
                  // width), nothing here asks to be this wide on its own —
                  // Operation/Work Center/Expected Duration are plain
                  // children of a left-aligned `Column`, which only ever
                  // sizes to its widest child. A `maxWidth`-only constraint
                  // just raises the ceiling; it doesn't make the content
                  // actually reach it.
                  minWidth: MediaQuery.of(context).size.width * 0.95,
                  maxWidth: MediaQuery.of(context).size.width * 0.95,
                ),
                child: Stack(
                  children: [
                    SingleChildScrollView(
                      child: Column(
                        children: [
                          if (errorPopupMessage != '')
                            Text(
                              errorPopupMessage,
                              style: TextStyle(
                                color: Colors.red,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          SizedBox(height: 10),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              FieldLabel(
                                text: "Operation",
                                isRequired: true,
                                style: MoboTheme.fieldLabelStyle(isDark),
                              ),
                              const SizedBox(height: 5),
                              _buildMoboTextField(
                                isDark: isDark,
                                controller: _operationController,
                                hintText: "Operation",
                                onChanged: (val) {
                                  operation = val;
                                  setDialogState(() {});
                                },
                              ),
                            ],
                          ),
                          SizedBox(height: 10),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              FieldLabel(
                                text: "Work Center",
                                isRequired: true,
                                style: MoboTheme.fieldLabelStyle(isDark),
                              ),
                              const SizedBox(height: 5),
                              EditDropdownField(
                                fieldName: 'Work Center',
                                idNotNameShow: true,
                                isFieldEdit: true,
                                items: workCenters
                                    .map((p) => p.toJson())
                                    .toList(),
                                onChanged: (value) {
                                  selectedWorkCenter = value?['id'];
                                  workCenter = value?['name'];
                                  setDialogState(() {});
                                },
                              ),
                            ],
                          ),
                          SizedBox(height: 10),

                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                "Expected Duration",
                                style: MoboTheme.fieldLabelStyle(isDark),
                              ),
                              const SizedBox(height: 5),
                              _buildMoboTextField(
                                isDark: isDark,
                                controller: _expectedDurationController,
                                keyboardType: TextInputType.datetime,
                                readOnly: true,
                                onTap: () async {
                                  final result = await showDurationPickerSheet(
                                    context,
                                    initial: _expectedDurationController.text,
                                  );
                                  if (result != null) {
                                    _expectedDurationController.text = result;
                                    expectedDuration = result;
                                    setDialogState(() {});
                                  }
                                },
                                onChanged: (val) {
                                  expectedDuration = val;
                                },
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton(
                        onPressed: () {
                          Navigator.pop(context);
                        },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppStyle.primaryColor,
                          backgroundColor: Colors.transparent,
                          // Material's default button padding (~24px each
                          // side) is what forced "Cancel" onto two lines in
                          // this narrow, evenly-split Row — the label ran out
                          // of room before the button did.
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          // This is really an ElevatedButton styled to look
                          // outlined, so its default elevated-button shadow
                          // has to be zeroed out explicitly.
                          elevation: 0,
                          side: BorderSide(color: AppStyle.primaryColor),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8.0),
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
                      child: ElevatedButton.icon(
                        label: Text(
                          'Add',
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppStyle.primaryColor,
                          foregroundColor: Colors.white,
                          disabledBackgroundColor:
                              MoboTheme.disabledButtonFillOn(isDark),
                          disabledForegroundColor: MoboTheme.disabledButtonText,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        onPressed: !canAddWorkOrder
                            ? null
                            : () {
                                // Re-checked here rather than trusting
                                // `canAddWorkOrder` from this closure's
                                // creation: a rapid clear-then-tap can null
                                // the selection between this button's last
                                // render and the tap actually landing, and a
                                // bare `!` on that crashed with "Null check
                                // operator used on a null value".
                                final workCenterId = selectedWorkCenter;
                                if (workCenterId == null) return;

                                final newOrder = WorkOrder(
                                  id: DateTime.now().millisecondsSinceEpoch,
                                  operation: operation,
                                  workCenter: workCenter,
                                  expectedDuration: _parseDurationToHours(
                                    expectedDuration,
                                  ),
                                  realDuration: 0.0,
                                  status: "ready",
                                  product: '',
                                  quantity: 0,
                                  workCenterId: workCenterId,
                                );
                                setState(() {
                                  manualWorkOrders.add(newOrder);
                                });
                                Navigator.pop(context);
                              },
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        );
      },
    );
  }

  /// Opens the same dialog the MO edit screen uses on a component line, to
  /// change its product or quantity or to delete it.
  ///
  /// A BOM line is edited or deleted in place and keeps its position; the
  /// edit lasts until the BOM (or the product) changes, which brings in a
  /// fresh set of lines.
  void _showEditComponentDialog(_ComponentRow row) {
    showDialog(
      context: context,
      builder: (_) => EditProductLineDialog(
        product: StockMove(
          id: row.index,
          productId: [row.line.productId, row.line.productName],
          toConsume: row.line.toConsume,
          quantity: 0,
          picked: false,
        ),
        index: row.index,
        products: products,
        // A new order is a draft: no consumed quantity to edit yet.
        isDraft: true,
        onSave: (productId, productName, quantity, toConsume) async {
          final edited = BomLineModel(
            productId: productId,
            productName: productName,
            toConsume: toConsume,
          );
          setState(() {
            if (row.fromBom) {
              _bomLineEdits[row.index] = edited;
            } else {
              manualComponents[row.index] = edited;
            }
          });
          return null;
        },
        onDelete: () async {
          setState(() {
            if (row.fromBom) {
              _removedBomLines.add(row.index);
            } else {
              manualComponents.removeAt(row.index);
            }
          });
          return null;
        },
      ),
    );
  }

  /// Opens a dialog to manually add an extra component (product + to-consume quantity).
  void _showAddProductDialog() {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // Same reset as the work order dialog: these are State fields, reused
    // across opens, so a previous pick/typed quantity would otherwise still
    // be sitting there the next time this dialog is shown.
    _toConsumeController.text = '1.0';
    selectedComponents = null;
    selectedComponentName = null;
    toConsume = '';
    errorPopupMessage = '';

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final canAddComponent =
                selectedComponents != null &&
                _toConsumeController.text.trim().isNotEmpty;

            return AlertDialog(
              backgroundColor: MoboTheme.surface(isDark),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
              titlePadding: EdgeInsets.zero,
              title: DialogHeading(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        "Add Components",
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                          color: isDark ? Colors.white : Colors.black,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              content: SizedBox(
                height: MediaQuery.of(context).size.height * 0.20,
                width: MediaQuery.of(context).size.width * 0.95,
                child: Stack(
                  children: [
                    SingleChildScrollView(
                      child: Column(
                        children: [
                          if (errorPopupMessage != '')
                            Text(
                              errorPopupMessage,
                              style: TextStyle(
                                color: Colors.red,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          SizedBox(height: 10),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              FieldLabel(
                                text: "Product",
                                isRequired: true,
                                style: TextStyle(
                                  fontWeight: FontWeight.w500,
                                  color: isDark
                                      ? Colors.white60
                                      : Colors.black87,
                                ),
                              ),
                              const SizedBox(height: 5),
                              EditDropdownField(
                                fieldName: 'Product',
                                idNotNameShow: true,
                                isFieldEdit: true,
                                items: products.map((p) => p.toJson()).toList(),
                                onChanged: (value) {
                                  selectedComponents = value?['id'];
                                  selectedComponentName = value?['name'] ?? '';
                                  setDialogState(() {});
                                },
                              ),
                            ],
                          ),
                          SizedBox(height: 10),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              FieldLabel(
                                text: "To Consume QTY",
                                isRequired: true,
                                style: TextStyle(
                                  fontWeight: FontWeight.w500,
                                  color: isDark
                                      ? Colors.white60
                                      : Colors.black87,
                                ),
                              ),
                              const SizedBox(height: 5),
                              _buildMoboTextField(
                                isDark: isDark,
                                controller: _toConsumeController,
                                hintText: 'Add Consume QTY',
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                onChanged: (val) {
                                  toConsume = val;
                                  setDialogState(() {});
                                },
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton(
                        onPressed: () {
                          Navigator.pop(context);
                        },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppStyle.primaryColor,
                          backgroundColor: Colors.transparent,
                          // Material's default button padding (~24px each
                          // side) is what forced "Cancel" onto two lines in
                          // this narrow, evenly-split Row — the label ran out
                          // of room before the button did.
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          // This is really an ElevatedButton styled to look
                          // outlined, so its default elevated-button shadow
                          // has to be zeroed out explicitly.
                          elevation: 0,
                          side: BorderSide(color: AppStyle.primaryColor),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8.0),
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
                      child: ElevatedButton.icon(
                        label: Text(
                          'Add',
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppStyle.primaryColor,
                          disabledBackgroundColor:
                              MoboTheme.disabledButtonFillOn(isDark),
                          disabledForegroundColor: MoboTheme.disabledButtonText,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8.0),
                          ),
                        ),
                        onPressed: !canAddComponent
                            ? null
                            : () {
                                // Re-checked here, not trusted from
                                // `canAddComponent` at closure-creation time —
                                // same rapid clear-then-tap race the Work
                                // Order dialog's Add button had, which
                                // crashed on a bare `!`.
                                final productId = selectedComponents;
                                final productName = selectedComponentName;
                                if (productId == null || productName == null) {
                                  return;
                                }
                                setState(() {
                                  manualComponents.add(
                                    BomLineModel(
                                      productId: productId,
                                      productName: productName,
                                      toConsume:
                                          double.tryParse(
                                            _toConsumeController.text,
                                          ) ??
                                          0.0,
                                    ),
                                  );
                                });
                                Navigator.pop(context);
                              },
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        );
      },
    );
  }

  /// Parses an "HH:MM" duration string (from the duration picker) to decimal
  /// hours, e.g. "01:30" -> 1.5. `double.tryParse` cannot read this format at
  /// all (the colon makes it an invalid double), which silently produced 0.0
  /// for every new work order's Expected Duration regardless of what was
  /// actually entered.
  double _parseDurationToHours(String durationString) {
    try {
      final parts = durationString.split(':');
      final hours = int.parse(parts[0]);
      final minutes = int.parse(parts[1]);
      return hours + (minutes / 60);
    } catch (e) {
      return 0.0;
    }
  }

  /// Renders the "Components" tab content:
  ///   - "Add Component" button
  ///   - List of BOM lines + manually added components (or empty state)
  ///
  /// Mirrors [_workOrderTable]'s layout exactly — same button treatment,
  /// same empty-state shape, same card list — so the two tabs of this screen
  /// read as one consistent design instead of the Components tab's previous
  /// bare column-header table.
  Widget _productTable() {
    final componentRows = _componentRows;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    void openAddComponentDialog() {
      setState(() {
        errorPopupMessage = "";
      });
      _showAddProductDialog();
    }

    // Heading stays outside the Expanded below, so it stays pinned at the
    // top of this tab's content area while only the table/empty-state
    // beneath it scrolls — matches the MO edit screen's Components tab. The
    // "Add" action only shows here once there is data; an empty list gets
    // its own call-to-action instead.
    return Column(
      children: [
        SectionHeader(
          title: 'Components',
          onAdd: componentRows.isNotEmpty ? openAddComponentDialog : null,
        ),
        const SizedBox(height: 16),
        Expanded(
          child: componentRows.isEmpty
              ? CenteredSectionBody(
                  child: EmptySectionState(
                    icon: HugeIcons.strokeRoundedPackage,
                    title: 'No components yet',
                    actionLabel: 'Add Component',
                    onAction: openAddComponentDialog,
                  ),
                )
              // Same table look as the MO edit screen's Components tab
              // (ProductTableWidget) — a proper Product / To Consume grid
              // rather than a compact card list, so the two screens read as
              // one consistent design, inset by the panel's own padding.
              : SingleChildScrollView(
                  child: buildCleanDataTable(
                    isDark: isDark,
                    columns: const [
                      DataColumn(label: Text('Product')),
                      DataColumn(label: Text('To Consume'), numeric: true),
                    ],
                    rows: componentRows.map((row) {
                      final comp = row.line;
                      final productName = products
                          .firstWhere(
                            (p) => p.id == comp.productId,
                            orElse: () =>
                                Product(id: comp.productId, name: "Unknown"),
                          )
                          .name;

                      // Tapping a row edits or deletes the line, as on the MO
                      // edit screen.
                      void openEditor() => _showEditComponentDialog(row);

                      return DataRow(
                        cells: [
                          DataCell(
                            Text(
                              productName,
                              style: const TextStyle(
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            onTap: openEditor,
                          ),
                          DataCell(
                            Text(comp.toConsume.toStringAsFixed(2)),
                            onTap: openEditor,
                          ),
                        ],
                      );
                    }).toList(),
                  ),
                ),
        ),
      ],
    );
  }

  /// Renders the "Work Orders" tab content:
  ///   - "Add Work Order" button
  ///   - List of work orders (or empty state)
  Widget _workOrderTable() {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    void openAddWorkOrderDialog() {
      setState(() {
        errorPopupMessage = "";
      });
      _showAddWorkOrderDialog();
    }

    // Heading stays outside the Expanded below, so it stays pinned at the
    // top of this tab's content area while only the list/empty-state
    // beneath it scrolls — matches the MO edit screen's Work Orders tab.
    // The "Add" action only shows here once there is data; an empty list
    // gets its own call-to-action instead.
    return Column(
      children: [
        SectionHeader(
          title: 'Work Orders',
          onAdd: workOrders.isNotEmpty ? openAddWorkOrderDialog : null,
        ),
        const SizedBox(height: 16),
        Expanded(
          child: workOrders.isEmpty
              ? CenteredSectionBody(
                  child: EmptySectionState(
                    icon: HugeIcons.strokeRoundedSettings02,
                    title: 'No work orders yet',
                    actionLabel: 'Add Work Order',
                    onAction: openAddWorkOrderDialog,
                  ),
                )
              : ListView.builder(
                  padding: EdgeInsets.zero,
                  itemCount: workOrders.length,
                  itemBuilder: (context, index) {
                    final order = workOrders[index];

                    // Same card as the MO edit screen's Work Orders tab —
                    // down to the status-label mapping, so a freshly-created
                    // "Ready" work order reads identically in both places.
                    final statusStyle = workOrderStateStyle(order.status);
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
                                    "Operation: ${order.operation}",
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
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(
                              "Work Center: ${order.workCenter}",
                              style: TextStyle(
                                fontWeight: FontWeight.w400,
                                fontSize: 14,
                                color: isDark ? Colors.white70 : Colors.black54,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              "Expected Duration: ${order.formattedExpectedDuration}",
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
                                  child: Text(
                                    order.formattedDuration,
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
}
