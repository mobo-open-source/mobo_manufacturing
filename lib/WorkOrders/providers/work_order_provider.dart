import 'package:flutter/material.dart';
import '../../core/company/session/company_session_manager.dart';
import '../../MO/pages/MoForm/models/work_center.dart';
import '../../shared/utils/stable_order.dart';
import '../data/work_order_timer_manager.dart';
import '../model/work_order.dart';
import '../model/lost_wo_reason.dart';
import '../service/work_order_filters.dart';
import '../service/work_order_service.dart';
import '../../shared/utils/odoo_error.dart';

/// Paginated result wrapper for work orders
class PaginatedWorkOrders {
  final List<WorkOrder> items;
  final int totalCount;
  final int page;
  final int itemsPerPage;

  PaginatedWorkOrders({
    required this.items,
    required this.totalCount,
    required this.page,
    required this.itemsPerPage,
  });

  /// Human-readable current page range (e.g. "1-40")
  String get pageRange {
    final start = page * itemsPerPage + 1;
    final end = (start + items.length - 1).clamp(0, totalCount);
    return '$start-$end';
  }

  /// Whether there is a next page available
  bool get hasNext => (page + 1) * itemsPerPage < totalCount;

  /// Whether there is a previous page
  bool get hasPrev => page > 0;
}

/// Provider (ChangeNotifier) that manages the state and business logic for the Work Order list screen.
///
/// Responsibilities:
/// - Fetching and paginating work orders from the service
/// - Managing search text, status filters, work center filter, and grouping
/// - Controlling real-time timers for running work orders
/// - Handling start/pause/finish actions with loading states
/// - Notifying UI of loading, error, and data changes
class WorkOrderProvider extends ChangeNotifier {
  final WorkOrderTimerManager _timerManager = WorkOrderTimerManager();
  final WorkOrderService _service;

  WorkOrderProvider(this._service);

  bool _isInitialized = false;

  /// Whether the server uses the Odoo 19+ work order states (`blocked` in place
  /// of `waiting`/`pending`). Read from the server by [_resolveStateModel];
  /// until then the 17/18 states are assumed, which is what every earlier
  /// version of the app did.
  bool _usesBlockedState = false;
  bool _stateModelKnown = false;

  /// Whether the server's "To Do" leaves out work orders of draft MOs (see
  /// [WorkOrderService.readyExcludesDraftOrders]). Until it has been read, the
  /// Odoo 20 behaviour the app always had is kept.
  bool _readyExcludesDraft = true;
  bool _readyExcludesDraftKnown = false;

  /// Whether the server's work order search view has a "Draft" filter, which
  /// the filter sheet then offers (Odoo 20 has one, Odoo 19 does not). Odoo 17
  /// and 18 always offered it.
  bool _offersDraft = true;
  bool _offersDraftKnown = false;
  bool get offersDraftFilter => !_usesBlockedState || _offersDraft;

  /// See [_usesBlockedState]. The filter sheet offers different statuses
  /// depending on it.
  bool get usesBlockedState => _usesBlockedState;

  /// Whether [initialize] has completed for the current account.
  ///
  /// Screens use this to load on first display instead of assuming the provider
  /// was preloaded, which stops being true once [reset] runs.
  bool get isInitialized => _isInitialized;

  // Core data
  List<WorkOrder> _workOrders = [];

  List<WorkOrder> get workOrders => _workOrders;

  List<LostWoReason> _lostReasons = [];

  List<LostWoReason> get lostReasons => _lostReasons;

  List<WorkCenter> _workCenters = [];

  List<WorkCenter> get workCenters => _workCenters;

  // Loading & error states
  bool _isLoading = true;

  bool get isLoading => _isLoading;

  bool _isPaginationLoading = false;

  bool get isPaginationLoading => _isPaginationLoading;

  String? _errorMessage;
  String? _alertMessage;

  String? get errorMessage => _errorMessage;

  String? get alertMessage => _alertMessage;

  // Pagination
  int _currentPage = 0;

  int get currentPage => _currentPage;

  int _totalCount = 0;

  int get totalCount => _totalCount;

  String? _groupBy;

  String? get groupBy => _groupBy;

  // Group expand/collapse state
  Map<String, bool> groupExpanded = {};

  bool get hasError => _errorMessage != null && _errorMessage!.isNotEmpty;

  /// Toggles expand/collapse state of a group in grouped view
  void toggleGroup(String groupName) {
    groupExpanded[groupName] = !(groupExpanded[groupName] ?? true);
    notifyListeners();
  }

  /// Sets grouping criteria and resets pagination
  void setGroupBy(String? value) {
    _groupBy = value;
    _currentPage = 0;
    notifyListeners();
    loadWorkOrders(reset: true);
  }

  String get pageRange => PaginatedWorkOrders(
    items: _workOrders,
    totalCount: _totalCount,
    page: _currentPage,
    itemsPerPage: WorkOrderService.itemsPerPage,
  ).pageRange;

  String _searchText = '';

  String get searchText => _searchText;

  List<String> _selectedStatuses = [];

  List<String> get selectedStatuses => _selectedStatuses;

  List<int> _selectedWorkCenterIds = [];

  /// The work centers the list is narrowed to; empty means all of them.
  List<int> get selectedWorkCenterIds =>
      List<int>.unmodifiable(_selectedWorkCenterIds);

  bool get hasFiltersApplied =>
      _selectedStatuses.isNotEmpty || _selectedWorkCenterIds.isNotEmpty;

  bool _isSearching = false;

  /// Counts the loads; see [loadWorkOrders].
  int _loadRequest = 0;

  bool get isSearching => _isSearching;

  // Timer helpers
  bool isTimerRunning(int id) => _timerManager.isRunning(id);

  Duration getElapsedTime(int id) => _timerManager.getElapsed(id);

  WorkOrderTimerManager get timerManager => _timerManager;

  /// Bumped whenever a timer is started, paused or stopped from this device.
  ///
  /// A read of the server's state is a snapshot from before its reply arrives;
  /// if the user pressed Start or Pause in between, applying it would undo the
  /// press. [_syncTimers] is skipped for a reply whose request began under an
  /// older value — the next refresh settles it.
  int _timerEpoch = 0;

  /// Makes the local timers agree with what the server reports for [loaded].
  ///
  /// Whether a work order is running used to be known only to the timer in
  /// memory, set by the Start button in this app. A work order started
  /// anywhere else — Odoo's backend, the shop floor tablet — came back from the
  /// server as `progress` but with no timer, so the app offered Start again and
  /// showed a frozen duration; the same happened to every running work order
  /// whenever the app was restarted. The server's `is_user_working` is the
  /// truth, so:
  ///
  /// - running on the server, no timer here: start one from the true elapsed
  ///   time (see [WorkOrder.elapsedAt]);
  /// - not running on the server, timer here: it was paused or finished
  ///   elsewhere, so drop the timer;
  /// - running in both: leave the timer — it keeps counting from where it is.
  ///
  /// Only the work orders in [loaded] are considered; others are left alone.
  void _syncTimers(Iterable<WorkOrder> loaded) {
    final now = DateTime.now();
    for (final workOrder in loaded) {
      final shouldRun = workOrder.isUserWorking && !workOrder.isFinished;
      final isRunning = _timerManager.isRunning(workOrder.id);
      if (shouldRun && !isRunning) {
        _timerManager.start(workOrder.id, workOrder.elapsedAt(now));
      } else if (!shouldRun && isRunning) {
        _timerManager.stop(workOrder.id);
      }
    }
  }

  /// Clears all active filters and resets pagination.
  ///
  /// The rows held were fetched under those filters, so with any applied they
  /// are dropped and the whole list is fetched anew. Without that, a screen
  /// that shows this list afterwards (the Work Orders tab, once a dashboard
  /// card's filtered list has been closed) would first paint the filtered rows
  /// with no filter on, and then swap them for the full list.
  void clearFilters() {
    final hadFilters = hasFiltersApplied;
    _selectedStatuses = [];
    _selectedWorkCenterIds = [];
    _currentPage = 0;
    if (hadFilters && _isInitialized) {
      loadWorkOrders(reset: true);
    } else {
      notifyListeners();
    }
  }

  /// Parses a formatted duration string (HH:mm:ss or mm:ss) into Duration
  Duration parseFormattedDuration(String? formatted) {
    if (formatted == null || formatted.isEmpty) return Duration.zero;

    final parts = formatted.trim().split(':').map(int.tryParse).toList();

    if (parts.any((e) => e == null)) return Duration.zero;

    switch (parts.length) {
      case 3:
        return Duration(
          hours: parts[0]!,
          minutes: parts[1]!,
          seconds: parts[2]!,
        );
      case 2:
        return Duration(minutes: parts[0]!, seconds: parts[1]!);
      case 1:
        return Duration(seconds: parts[0]!);
      default:
        return Duration.zero;
    }
  }

  /// Starts a work order and begins tracking elapsed time
  Future<bool> startWorkOrder(int id, String? formattedDuration) async {
    try {
      final result = await _service.startWorkOrder(id);
      if (result["success"] == true) {
        final alreadyElapsed = parseFormattedDuration(formattedDuration);
        _timerEpoch++;
        _timerManager.start(id, alreadyElapsed);
        await refreshInPlace();
        return true;
      } else {
        _alertMessage = result["error"];
        notifyListeners();
        return false;
      }
    } catch (e) {
      return false;
    }
  }

  /// Re-reads the work orders now on screen and updates them where they stand.
  ///
  /// This replaces the full list reload that Start / Pause / Finish used to
  /// trigger. Re-running the query applied the server's ordering (`sequence,
  /// leave_id, date_start, id`) again, and those actions change `leave_id` and
  /// `date_start`, so the work order just acted on jumped to another place
  /// while the scroll position stayed — it left the screen, and the rows
  /// shifted under the user's finger. Odoo's own list re-reads the row in
  /// place; so does this. It also picks up work orders the action unblocked
  /// (finishing one makes the next *Ready*).
  ///
  /// Membership and order are left alone until the next real reload (pull to
  /// refresh, page change, filter), which is the right moment to re-sort. A
  /// failed read keeps what is on screen.
  Future<void> refreshInPlace() async {
    if (_workOrders.isEmpty) return;

    /// Captured before the await: results for a previous account are dropped.
    final generation = CompanySessionManager.identityGeneration;
    final epoch = _timerEpoch;
    try {
      final fresh = await _service.fetchWorkOrdersByIds([
        for (final workOrder in _workOrders) workOrder.id,
      ]);
      if (generation != CompanySessionManager.identityGeneration) return;
      if (epoch == _timerEpoch) _syncTimers(fresh);
      _workOrders = replaceInPlace(
        _workOrders,
        fresh,
        (workOrder) => workOrder.id,
      );
      notifyListeners();
    } catch (_) {
      // The action itself succeeded; the list simply stays as it is.
    }
  }

  /// Pauses a running work order and stops timer tracking
  Future<bool> pauseWorkOrder(int id) async {
    try {
      final result = await _service.pauseWorkOrder(id);
      if (result["success"] == true) {
        _timerEpoch++;
        _timerManager.pause(id);
        await refreshInPlace();
        return true;
      } else {
        _alertMessage = result["error"];
        return false;
      }
    } catch (e) {
      return false;
    }
  }

  /// Finishes/completes a work order and stops timer
  Future<bool> finishWorkOrder(int id) async {
    try {
      final result = await _service.stopWorkOrder(id);
      if (result["success"] == true) {
        _timerEpoch++;
        _timerManager.stop(id);
        await refreshInPlace();
        return true;
      } else {
        _alertMessage = result["error"];
        return false;
      }
    } catch (e) {
      return false;
    }
  }

  /// Blocks the work center behind a work order (a reason + optional
  /// description, exactly like Odoo's own "Block Workcenter" wizard).
  Future<bool> blockWorkOrder({
    required int workCenterId,
    required int reasonId,
    required String description,
  }) async {
    try {
      final result = await _service.blockWorkOrder(
        workCenterId: workCenterId,
        reasonId: reasonId,
        description: description,
      );
      if (result["success"] == true) {
        await refreshInPlace();
        return true;
      } else {
        _alertMessage = result["error"];
        notifyListeners();
        return false;
      }
    } catch (e) {
      // Without this, an exception (as opposed to a clean `{"success":
      // false}` result) left `_alertMessage` at whatever it was before —
      // often null — so the caller's `alertMessage != null` guard silently
      // skipped showing any error at all.
      _alertMessage = odooErrorMessage(
        e,
        fallback: 'Something went wrong. Please try again.',
      );
      notifyListeners();
      return false;
    }
  }

  /// Unblocks a work order's work center immediately — Odoo's own Unblock
  /// has no wizard either.
  Future<bool> unblockWorkOrder(int id) async {
    try {
      final result = await _service.unblockWorkOrder(id);
      if (result["success"] == true) {
        await refreshInPlace();
        return true;
      } else {
        _alertMessage = result["error"];
        notifyListeners();
        return false;
      }
    } catch (e) {
      _alertMessage = odooErrorMessage(
        e,
        fallback: 'Something went wrong. Please try again.',
      );
      notifyListeners();
      return false;
    }
  }

  /// Initializes the provider: loads session, reference data, and initial work orders
  Future<void> initialize() async {
    // Cleared first: *Retry* on the error screen must show the placeholder at
    // once, not keep showing the error until the first request has come back.
    _errorMessage = null;
    _alertMessage = null;
    _isLoading = true;
    notifyListeners();

    try {
      await _service.initializeClient();
      await _resolveStateModel();
      await loadWorkCenters();
      await loadLostReasons();
      await loadWorkOrders(reset: true);
      _isInitialized = true;
    } catch (e) {
      _errorMessage = odooErrorMessage(
        e,
        fallback: 'Could not load the work orders. Please try again.',
      );
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Discards every work order, reference list, filter and timer.
  ///
  /// This provider is registered above the navigator, so it survives an account
  /// switch or logout; without an explicit reset the incoming user briefly sees
  /// the outgoing user's work orders, and the shared timer manager would keep
  /// counting against work order ids that belong to a different database.
  void reset() {
    _loadRequest++;
    _isInitialized = false;
    _workOrders = [];
    _lostReasons = [];
    _workCenters = [];
    _totalCount = 0;
    _currentPage = 0;
    _searchText = '';
    _selectedStatuses = [];
    _selectedWorkCenterIds = [];
    _groupBy = null;
    groupExpanded = {};
    _errorMessage = null;
    _alertMessage = null;
    _isSearching = false;
    _isPaginationLoading = false;
    _isLoading = true;
    // The next account may be on a different Odoo version.
    _usesBlockedState = false;
    _stateModelKnown = false;
    _readyExcludesDraft = true;
    _readyExcludesDraftKnown = false;
    _offersDraft = true;
    _offersDraftKnown = false;
    _timerManager.clearAll();
    _timerEpoch++;
    notifyListeners();
  }

  /// Learns which work order states the server has (see [_usesBlockedState]).
  ///
  /// A failed probe keeps the 17/18 assumption and is retried on the next load,
  /// rather than blocking the list.
  Future<void> _resolveStateModel() async {
    if (!_stateModelKnown) {
      try {
        _usesBlockedState = await _service.usesBlockedState();
        _stateModelKnown = true;
      } catch (_) {
        // Unknown for now; asked again on the next load.
      }
    }
    if (_usesBlockedState && !_readyExcludesDraftKnown) {
      try {
        _readyExcludesDraft = await _service.readyExcludesDraftOrders();
        _readyExcludesDraftKnown = true;
      } catch (_) {
        // Unknown for now; asked again on the next load.
      }
    }
    if (_usesBlockedState && !_offersDraftKnown) {
      try {
        _offersDraft = await _service.offersDraftFilter();
        _offersDraftKnown = true;
      } catch (_) {
        // Unknown for now; asked again on the next load.
      }
    }
  }

  /// Loads all available work centers from service
  Future<void> loadWorkCenters() async {
    try {
      _workCenters = await _service.fetchWorkCenter();
    } catch (e) {
      _reportMissingList(e, 'Could not load the work centers.');
    }
  }

  /// Loads all lost time reasons from service
  Future<void> loadLostReasons() async {
    try {
      _lostReasons = await _service.loadLostReason();
    } catch (e) {
      _reportMissingList(e, 'Could not load the block reasons.');
    }
  }

  /// Tells the user that a list behind a picker is missing. The work orders
  /// themselves still load, so this is not the page's [errorMessage].
  void _reportMissingList(Object error, String fallback) {
    _alertMessage = odooErrorMessage(error, fallback: fallback);
    notifyListeners();
  }

  /// [statuses] as the connected server names them.
  ///
  /// A link into this list (the dashboard's) is written with the 17/18 states,
  /// where Odoo's default "to do" filter is Ready, In Progress, Pending and
  /// Waiting. From 19 on, Odoo's own default is Ready, In Progress and
  /// Blocked: `pending` and `waiting` no longer exist, so they become the one
  /// `blocked` chip, which is also the only one the filter sheet offers there.
  List<String> _statusesForServer(List<String> statuses) {
    if (!_usesBlockedState) return statuses;
    final mapped = <String>[];
    for (final status in statuses) {
      final name = status == 'pending' || status == 'waiting'
          ? 'blocked'
          : status;
      if (!mapped.contains(name)) mapped.add(name);
    }
    return mapped;
  }

  /// Builds domain filter for a single status value — see
  /// [workOrderStatusDomain] for how the statuses differ between versions.
  List<dynamic> buildStatusDomain(String status) => workOrderStatusDomain(
    status,
    usesBlockedState: _usesBlockedState,
    readyExcludesDraftOrders: _readyExcludesDraft,
  );

  /// Builds combined OR domain for multiple selected statuses
  List<dynamic> buildMultiStatusDomain(List<String> statuses) =>
      workOrderStatusesDomain(
        statuses,
        usesBlockedState: _usesBlockedState,
        readyExcludesDraftOrders: _readyExcludesDraft,
      );

  /// Loads work orders (paginated) with current filters/search/grouping
  ///
  /// [silent] skips the `isPaginationLoading` flag (and therefore the
  /// shimmer it drives in the UI) — used when this is a background refresh
  /// triggered by a start/pause/finish action, where the per-button loading
  /// indicator already gives the user feedback and swapping the whole list
  /// for shimmer would be jarring.
  Future<void> loadWorkOrders({bool reset = false, bool silent = false}) async {
    if (reset) {
      _currentPage = 0;
      _workOrders = [];
    }

    if (!silent) _isPaginationLoading = true;
    _errorMessage = null;
    notifyListeners();

    /// An answer is only used if it is for the latest request, so a slow
    /// answer for "ab" cannot replace the answer for "abc".
    final request = ++_loadRequest;

    /// Captured before the first await: if the active account changes while the
    /// request is in flight, its results belong to the previous user.
    final generation = CompanySessionManager.identityGeneration;
    final epoch = _timerEpoch;

    try {
      await _resolveStateModel();
      _selectedStatuses = _statusesForServer(_selectedStatuses);

      final domain = <dynamic>[];

      if (_selectedStatuses.isNotEmpty) {
        domain.addAll(buildMultiStatusDomain(_selectedStatuses));
      }

      if (_selectedWorkCenterIds.length == 1) {
        domain.add(['workcenter_id', '=', _selectedWorkCenterIds.first]);
      } else if (_selectedWorkCenterIds.isNotEmpty) {
        domain.add(['workcenter_id', 'in', _selectedWorkCenterIds]);
      }

      final paginated = await _service.fetchWorkOrdersPaginated(
        page: _currentPage,
        search: _searchText,
        domain: domain,
      );

      if (generation != CompanySessionManager.identityGeneration) return;
      if (request != _loadRequest) return;

      if (epoch == _timerEpoch) _syncTimers(paginated.items);
      _workOrders = paginated.items;
      _totalCount = paginated.totalCount;
    } catch (e) {
      if (generation != CompanySessionManager.identityGeneration) return;
      if (request != _loadRequest) return;
      _errorMessage = 'Failed to load work orders. Please try again.';
    } finally {
      // A superseded request leaves the flags to the one that replaced it.
      if (request == _loadRequest) {
        _isPaginationLoading = false;
        _isSearching = false;
        notifyListeners();
      }
    }
  }

  /// Updates search text, resets pagination, and triggers reload
  void setSearchText(String value) {
    if (_searchText == value) return;

    _searchText = value;
    _currentPage = 0;
    _isSearching = true;
    _workOrders = [];

    notifyListeners();

    loadWorkOrders(reset: true).then((_) {
      _isSearching = false;
      notifyListeners();
    });
  }

  /// Sets active status filters and reloads data
  void setStatusFilter(List<String> statuses) {
    _selectedStatuses = statuses;
    _currentPage = 0;
    notifyListeners();
    loadWorkOrders();
  }

  /// Sets work center filter and reloads data
  void setWorkCenterFilter(int? workCenterId) {
    _selectedWorkCenterIds = [?workCenterId];
    _currentPage = 0;
    notifyListeners();
  }

  /// Sets the status and work center filters together — what the filter sheet
  /// applies — and reloads once from the first page.
  void setFilters({
    required List<String> statuses,
    required List<int> workCenterIds,
  }) {
    _selectedStatuses = statuses;
    _selectedWorkCenterIds = List<int>.of(workCenterIds);
    _currentPage = 0;
    notifyListeners();
    loadWorkOrders();
  }

  /// Applies what the filter sheet holds — the statuses, the work centers and
  /// the grouping — and reloads once from the first page. The search stays.
  ///
  /// One call rather than [setFilters] then [setGroupBy], which would start two
  /// reloads of the same list.
  void applyFilters({
    required List<String> statuses,
    required List<int> workCenterIds,
    required String? groupBy,
  }) {
    _selectedStatuses = statuses;
    _selectedWorkCenterIds = List<int>.of(workCenterIds);
    _groupBy = groupBy;
    _currentPage = 0;
    notifyListeners();
    loadWorkOrders(reset: true);
  }

  /// Drops the search, every filter and the grouping, and reloads once from the
  /// first page.
  void clearAll() {
    _searchText = '';
    _selectedStatuses = [];
    _selectedWorkCenterIds = [];
    _groupBy = null;
    _currentPage = 0;
    notifyListeners();
    loadWorkOrders(reset: true);
  }

  /// Moves to the next page if available
  void nextPage() {
    if (!hasNextPage) return;
    _currentPage++;
    loadWorkOrders();
  }

  /// Moves to the previous page if available
  void previousPage() {
    if (_currentPage <= 0) return;
    _currentPage--;
    loadWorkOrders();
  }

  bool get hasNextPage =>
      (_currentPage + 1) * WorkOrderService.itemsPerPage < _totalCount;

  bool get hasPreviousPage => _currentPage > 0;
}
