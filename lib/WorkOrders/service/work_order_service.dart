import 'package:odoo_rpc/odoo_rpc.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../MO/pages/MoForm/models/work_center.dart';
import '../../core/company/session/company_session_manager.dart';
import '../model/lost_wo_reason.dart';
import '../model/work_order.dart';
import 'running_since.dart';
import 'work_order_state_labels.dart';
import '../../shared/utils/odoo_error.dart';

/// Service layer for all Odoo RPC operations related to Work Orders (mrp.workorder).
///
/// Responsibilities:
/// - Fetching work orders (full list or paginated with search/filter support)
/// - Loading reference data (work centers, lost time reasons)
/// - Controlling work order lifecycle: start, pause, finish
/// - Extracting user-friendly error messages from Odoo exceptions
class WorkOrderService {
  int? userId;
  int? companyId;
  String url = '';

  /// Sends one `call_kw` payload to Odoo. Injectable so the RPC layer can be
  /// faked in unit tests; defaults to the signed-in company session.
  final Future<dynamic> Function(Map<String, dynamic> payload) _call;

  WorkOrderService({
    Future<dynamic> Function(Map<String, dynamic> payload)? call,
  }) : _call =
           call ??
           ((payload) => CompanySessionManager.callKwWithCompany(payload));

  /// Selection keys of `mrp.workorder.state` on the connected server, and the
  /// [CompanySessionManager.identityGeneration] they were read for (the next
  /// account may be on another Odoo version).
  Set<String>? _stateKeys;
  int _stateKeysGeneration = -1;

  /// Whether the server uses the Odoo 19+ work order states.
  ///
  /// 17/18: `pending`, `waiting`, `ready`, `progress`, `done`, `cancel`.
  /// 19/20: `blocked`, `ready`, `progress`, `done`, `cancel` — "Waiting for
  /// another WO" and "Waiting for components" were merged into `blocked`
  /// (`mrp_workorder.py`, `state = fields.Selection`). A domain on the removed
  /// values is not an error, it just never matches, so the status filters have
  /// to be chosen from what the server actually offers.
  ///
  /// Throws when the selection cannot be read, so the caller can retry later
  /// instead of caching a guess.
  Future<bool> usesBlockedState() async {
    final generation = CompanySessionManager.identityGeneration;
    if (_stateKeys == null || _stateKeysGeneration != generation) {
      final response = await _call({
        'model': 'mrp.workorder',
        'method': 'fields_get',
        'args': [
          ['state'],
          ['selection'],
        ],
        'kwargs': {},
      });
      final selection = response is Map ? response['state'] : null;
      final options = selection is Map ? selection['selection'] : null;
      if (options is! List || options.isEmpty) {
        throw Exception('mrp.workorder.state selection unavailable');
      }
      _stateKeys = {
        for (final option in options)
          if (option is List && option.isNotEmpty) option.first.toString(),
      };
      _stateKeysGeneration = generation;
      WorkOrderStateLabels.updateFromSelection(options);
    }
    return _stateKeys!.contains('blocked');
  }

  String? _searchArch;
  int _searchArchGeneration = -1;

  /// The arch of the server's own work order search view: what its filters
  /// are called and what they select.
  ///
  /// Throws when it cannot be read, so the caller can keep its default and
  /// retry later instead of caching a guess.
  Future<String> _workOrderSearchArch() async {
    final generation = CompanySessionManager.identityGeneration;
    if (_searchArch == null || _searchArchGeneration != generation) {
      final response = await _call({
        'model': 'mrp.workorder',
        'method': 'get_views',
        'args': [
          [
            [false, 'search'],
          ],
        ],
        'kwargs': {},
      });
      final views = response is Map ? response['views'] : null;
      final search = views is Map ? views['search'] : null;
      final arch = search is Map ? search['arch'] : null;
      if (arch is! String) {
        throw Exception('mrp.workorder search view unavailable');
      }
      _searchArch = arch;
      _searchArchGeneration = generation;
    }
    return _searchArch!;
  }

  /// The tag of the filter called [name] in the work order search view.
  Future<String?> _searchFilter(String name) async {
    final arch = await _workOrderSearchArch();
    return RegExp(
      '<filter\\b[^>]*\\bname=["\']$name["\'][^>]*>',
    ).firstMatch(arch)?.group(0);
  }

  /// Whether the server's own "To Do" filter on work orders leaves out those of
  /// draft MOs. Read from the server's search view rather than guessed from the
  /// version: Odoo 20 defines it as `production_state != 'draft'` and
  /// `state = 'ready'`, Odoo 19 as just `state = 'ready'`.
  ///
  /// Throws when the view or the filter cannot be read.
  Future<bool> readyExcludesDraftOrders() async {
    final filter = await _searchFilter('ready');
    if (filter == null) {
      throw Exception('mrp.workorder "ready" filter not found');
    }
    return filter.contains('production_state');
  }

  /// Whether the server's work order search view has a "Draft" filter (Odoo 20
  /// has; Odoo 19 does not), so the filter sheet offers only what the backend
  /// does.
  Future<bool> offersDraftFilter() async =>
      await _searchFilter('draft') != null;

  /// Fixed page size used for pagination across the app
  static const int itemsPerPage = 40;

  /// Initializes the Odoo client/session using current company context.
  /// Throws exception if no active session exists.
  Future<void> initializeClient() async {
    final session = await CompanySessionManager.getCurrentSession();
    if (session == null) throw Exception("No active session");
  }

  /// Fetches all work orders (unpaginated) — use with caution for large datasets.
  ///
  /// Returns list of WorkOrder objects or throws on error.
  Future<List<WorkOrder>> fetchWorkOrders() async {
    try {
      final response = await _call({
        'model': 'mrp.workorder',
        'method': 'search_read',
        'args': [],
        'kwargs': {
          'fields': [
            'id',
            'name',
            'state',
            'production_id',
            'workcenter_id',
            'product_id',
            'qty_remaining',
            'duration_expected',
            'duration',
            'working_state',
            'production_state',
          ],
        },
      });

      return (response ?? [])
          .map<WorkOrder>((json) => WorkOrder.fromJson(json))
          .toList();
    } catch (e) {
      throw Exception("Failed to fetch Manufacturing Orders: $e");
    }
  }

  /// Loads all available work centers (mrp.workcenter) for dropdowns/filters.
  ///
  /// Returns list of WorkCenter objects or throws on error.
  Future<List<WorkCenter>> fetchWorkCenter() async {
    try {
      final response = await _call({
        'model': 'mrp.workcenter',
        'method': 'search_read',
        'args': [],
        'kwargs': {
          'fields': ['id', 'name'],
        },
      });

      final List<WorkCenter> workCenters = response
          .cast<Map<String, dynamic>>()
          .map<WorkCenter>(WorkCenter.fromJson)
          .toList();

      return workCenters;
    } catch (e) {
      throw Exception("Failed to fetch Manufacturing Orders: $e");
    }
  }

  /// Fields the work order list shows, shared by the list query and the
  /// per-row refresh so both build identical rows.
  static const _listFields = [
    'id',
    'name',
    'state',
    'production_id',
    'workcenter_id',
    'product_id',
    'qty_remaining',
    'duration_expected',
    'duration',
    'working_state',
    'is_user_working',
    'production_state',
  ];

  /// Adds, to every work order in [items] the signed-in user is running, the
  /// moment its running time line began (see [fetchRunningSince]).
  ///
  /// Best effort: if the lines cannot be read the work orders come back as they
  /// were, running but without a start, rather than failing the whole list.
  Future<List<WorkOrder>> _withRunningSince(List<WorkOrder> items) async {
    final since = await fetchRunningSince(_call, [
      for (final workOrder in items)
        if (workOrder.isUserWorking) workOrder.id,
    ]);
    if (since.isEmpty) return items;
    return [
      for (final workOrder in items)
        since.containsKey(workOrder.id)
            ? workOrder.withWorkingSince(since[workOrder.id])
            : workOrder,
    ];
  }

  /// Loads paginated work orders with optional search and custom domain filters.
  ///
  /// Returns PaginatedWorkOrders object containing items and total count.
  /// Throws exception on failure.
  Future<PaginatedWorkOrders> fetchWorkOrdersPaginated({
    required int page,
    String search = '',
    List<dynamic> domain = const [],
  }) async {
    final int offset = page * itemsPerPage;
    List<dynamic> finalDomain = List.from(domain);

    // Add search to domain (OR with existing filters if any)
    if (search.isNotEmpty) {
      if (finalDomain.isEmpty) {
        finalDomain = [
          ['name', 'ilike', search],
        ];
      } else {
        finalDomain = [
          '|',
          ['name', 'ilike', search],
          ...finalDomain,
        ];
      }
    }
    try {
      final response = await _call({
        'model': 'mrp.workorder',
        'method': 'search_read',
        'args': [finalDomain],
        'kwargs': {
          'fields': _listFields,
          'limit': itemsPerPage,
          'offset': offset,
        },
      });

      final total =
          await _call({
                'model': 'mrp.workorder',
                'method': 'search_count',
                'args': [finalDomain],
                'kwargs': {},
              })
              as int? ??
          0;

      final List<WorkOrder> items = await _withRunningSince(
        (response ?? [])
            .map<WorkOrder>((json) => WorkOrder.fromJson(json))
            .toList(),
      );

      return PaginatedWorkOrders(
        items: items,
        totalCount: total,
        page: page,
        itemsPerPage: itemsPerPage,
      );
    } catch (e) {
      throw Exception("Failed to fetch Manufacturing Orders: $e");
    }
  }

  /// Re-reads the work orders [ids] — the same fields as the list shows.
  ///
  /// Used to refresh the rows on screen after Start / Pause / Finish without
  /// re-running the list query: that would apply the server's ordering again,
  /// and an action changes the very fields the order depends on (`leave_id`,
  /// `date_start`), so the row would jump. The result is in no particular
  /// order; callers match by id.
  Future<List<WorkOrder>> fetchWorkOrdersByIds(List<int> ids) async {
    if (ids.isEmpty) return const [];
    final response = await _call({
      'model': 'mrp.workorder',
      'method': 'search_read',
      'args': [
        [
          ['id', 'in', ids],
        ],
      ],
      'kwargs': {'fields': _listFields},
    });
    return _withRunningSince(
      (response as List? ?? const [])
          .map<WorkOrder>((json) => WorkOrder.fromJson(json))
          .toList(),
    );
  }

  /// Loads all lost time/block reasons (mrp.workcenter.productivity.loss).
  ///
  /// Filtered to `manual = True`, exactly like Odoo's own "Block Workcenter"
  /// wizard (`loss_id` field domain in `mrp_workcenter_block_view.xml`) —
  /// reasons such as "Fully Productive Time" or "Reduced Speed" are recorded
  /// automatically and were never meant to be picked by hand.
  ///
  /// Returns list of LostWoReason objects or empty list on failure.
  Future<List<LostWoReason>> loadLostReason() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      userId = prefs.getInt('userId') ?? 0;
      final lostReasonItems =
          await _call({
                'model': 'mrp.workcenter.productivity.loss',
                'method': 'search_read',
                'args': [
                  [
                    ['manual', '=', true],
                  ],
                ],
                'kwargs': {},
              })
              as List<dynamic>?;

      if (lostReasonItems != null) {
        return lostReasonItems
            .map((item) => LostWoReason.fromJson(item))
            .toList();
      }
      return [];
    } catch (e) {
      throw Exception("Failed to fetch Manufacturing Orders: $e");
    }
  }

  /// The message Odoo would have shown for [e] — the text of its `UserError`,
  /// `ValidationError` or `AccessError` — or null when nothing readable can be
  /// got out of it, so the caller's own wording is used instead.
  ///
  /// This used to pick the last line of the exception's text when its own
  /// patterns missed, which for a JSON-RPC payload is a stray `}]`.
  String? extractOdooError(OdooException e) {
    final message = odooErrorMessage(e, fallback: '');
    return message.isEmpty ? null : message;
  }

  /// Starts a work order (sets state to 'progress').
  ///
  /// Returns map with 'success' flag and optional 'error' message.
  Future<Map<String, dynamic>> startWorkOrder(int workOrderId) async {
    try {
      await _call({
        'model': 'mrp.workorder',
        'method': 'button_start',
        'args': [
          [workOrderId],
        ],
        'kwargs': {},
      });
      return {"success": true};
    } on OdooException catch (e) {
      final errorMsg = extractOdooError(e);
      return {
        "success": false,
        "error":
            errorMsg ?? "Failed to start work order, Please try again later",
      };
    } catch (e) {
      return {
        "success": false,
        "error": odooErrorMessage(
          e,
          fallback: "Something went wrong. Please try again.",
        ),
      };
    }
  }

  /// Finishes/completes a work order (sets state to 'done').
  ///
  /// Returns map with 'success' flag and optional 'error' message.
  Future<Map<String, dynamic>> stopWorkOrder(int workOrderId) async {
    try {
      await _call({
        'model': 'mrp.workorder',
        'method': 'button_finish',
        'args': [
          [workOrderId],
        ],
        'kwargs': {},
      });
      return {"success": true};
    } on OdooException catch (e) {
      final errorMsg = extractOdooError(e);
      return {
        "success": false,
        "error":
            errorMsg ?? "Failed to stop work order, Please try again later",
      };
    } catch (e) {
      return {
        "success": false,
        "error": odooErrorMessage(
          e,
          fallback: "Something went wrong. Please try again.",
        ),
      };
    }
  }

  /// Pauses a work order (sets state to 'pending').
  ///
  /// Returns map with 'success' flag and optional 'error' message.
  Future<Map<String, dynamic>> pauseWorkOrder(int workOrderId) async {
    try {
      await _call({
        'model': 'mrp.workorder',
        'method': 'button_pending',
        'args': [
          [workOrderId],
        ],
        'kwargs': {},
      });
      return {"success": true};
    } on OdooException catch (e) {
      final errorMsg = extractOdooError(e);
      return {
        "success": false,
        "error":
            errorMsg ?? "Failed to pause work order, Please try again later",
      };
    } catch (e) {
      return {
        "success": false,
        "error": odooErrorMessage(
          e,
          fallback: "Something went wrong. Please try again.",
        ),
      };
    }
  }

  /// Blocks production at a work center (Odoo's own "Block Workcenter"
  /// wizard, `mrp_workcenter_block_view.xml`): creates an open
  /// `mrp.workcenter.productivity` record carrying the chosen reason, then
  /// `button_block` ends any running timer on that work center. Identical
  /// on 17/18/19/20.
  ///
  /// The loss line carries only the work center, as Odoo's own wizard
  /// creates it. With a `workorder_id` on it, `button_block` —
  /// `workcenter_id.order_ids.end_all()` — closes the very line just
  /// created, the work center never ends up blocked and the later
  /// `button_unblock` fails with *It has already been unblocked*.
  ///
  /// Returns map with 'success' flag and optional 'error' message.
  Future<Map<String, dynamic>> blockWorkOrder({
    required int workCenterId,
    required int reasonId,
    required String description,
  }) async {
    try {
      final productivityId = await _call({
        'model': 'mrp.workcenter.productivity',
        'method': 'create',
        'args': [
          {
            'loss_id': reasonId,
            'description': description,
            'workcenter_id': workCenterId,
          },
        ],
        'kwargs': {},
      });

      await _call({
        'model': 'mrp.workcenter.productivity',
        'method': 'button_block',
        'args': [
          [productivityId],
        ],
        'kwargs': {},
      });
      return {"success": true};
    } on OdooException catch (e) {
      final errorMsg = extractOdooError(e);
      return {
        "success": false,
        "error":
            errorMsg ?? "Failed to block work order, Please try again later",
      };
    } catch (e) {
      return {
        "success": false,
        "error": odooErrorMessage(
          e,
          fallback: "Something went wrong. Please try again.",
        ),
      };
    }
  }

  /// Frees [workOrderId] whichever way it is blocked: a stopped work center is
  /// unblocked (`button_unblock`); a work order that is only queued behind
  /// others (state 'blocked', Odoo 19+) has that queue cleared, after which
  /// Odoo recomputes it to Ready — what editing "Blocked By" does on its form.
  Future<void> _unblock(int workOrderId) async {
    final rows = await _call({
      'model': 'mrp.workorder',
      'method': 'read',
      'args': [
        [workOrderId],
      ],
      'kwargs': {
        'fields': ['state', 'working_state'],
      },
    });
    final row = rows is List && rows.isNotEmpty ? rows.first : null;
    final queued =
        row is Map &&
        row['working_state'] != 'blocked' &&
        row['state'] == 'blocked';
    await _call({
      'model': 'mrp.workorder',
      'method': queued ? 'write' : 'button_unblock',
      'args': queued
          ? [
              [workOrderId],
              {
                'blocked_by_workorder_ids': [
                  [5, 0, 0],
                ],
              },
            ]
          : [
              [workOrderId],
            ],
      'kwargs': {},
    });
  }

  /// Unblocks a work order's work center (`button_unblock` on
  /// `mrp.workorder`). Odoo's own Unblock has no wizard either — clicking
  /// the red status dot calls this straight away.
  ///
  /// Returns map with 'success' flag and optional 'error' message.
  Future<Map<String, dynamic>> unblockWorkOrder(int workOrderId) async {
    try {
      await _unblock(workOrderId);
      return {"success": true};
    } on OdooException catch (e) {
      final errorMsg = extractOdooError(e);
      return {
        "success": false,
        "error":
            errorMsg ?? "Failed to unblock work order, Please try again later",
      };
    } catch (e) {
      return {
        "success": false,
        "error": odooErrorMessage(
          e,
          fallback: "Something went wrong. Please try again.",
        ),
      };
    }
  }
}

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
