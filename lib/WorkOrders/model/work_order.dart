/// Domain model representing a single Work Order (mrp.workorder in Odoo).
///
/// This class is used to:
/// - Parse JSON responses from Odoo RPC calls
/// - Display work orders in lists, cards, or grouped views
/// - Show real-time timers, status, and duration formatting
/// - Pass data to detail screens or action handlers
class WorkOrder {
  final int id;
  final String operation;
  final String? mo;
  final String workCenter;
  final int workCenterId;
  final String product;
  final double quantity;
  final double expectedDuration;
  final double realDuration;
  final String status;

  /// `mrp.workorder.working_state` — related straight from `workcenter_id`,
  /// unchanged across all four versions: 'normal' / 'done' / 'blocked'. This
  /// is what Odoo's own Block/Unblock feature (a workcenter productivity
  /// stop, not this work order's own `status`) toggles, so it's the only
  /// reliable "is this blocked?" signal on 17/18, where `status` itself never
  /// takes the value 'blocked' (see [isBlocked]).
  final String? workingState;

  /// `mrp.workorder.is_user_working` — the signed-in user has a running time
  /// line on this work order (an open `mrp.workcenter.productivity` with no
  /// end). It is what Odoo's own Start/Pause buttons key off, and it is true no
  /// matter *where* the work order was started — the backend, the shop floor
  /// tablet or this app — which a timer held in memory cannot know. Present and
  /// computed identically on 17/18/19/20.
  final bool isUserWorking;

  /// When the user's running time line began (UTC), so a timer can be resumed
  /// from the true elapsed time. Null when not running, or when the line could
  /// not be read — the timer then resumes from [realDuration] alone.
  final DateTime? workingSince;

  /// `mrp.workorder.production_state` — the state of the manufacturing order
  /// this work order belongs to. A work order of a *draft* MO is listed, but
  /// work cannot start on it until the MO is confirmed (Odoo hides its timer
  /// buttons), see [isOfDraftOrder].
  final String? productionState;

  WorkOrder({
    required this.id,
    required this.operation,
    this.mo,
    required this.workCenter,
    required this.workCenterId,
    required this.product,
    required this.quantity,
    required this.expectedDuration,
    required this.realDuration,
    required this.status,
    this.workingState,
    this.isUserWorking = false,
    this.workingSince,
    this.productionState,
  });

  /// Factory constructor to safely parse Odoo JSON response into a WorkOrder.
  ///
  /// Handles:
  /// - Nested many2one fields (production_id, workcenter_id, product_id)
  /// - Safe fallback values (0, '', null) when fields are missing/null
  /// - Duration fields kept as double (hours)
  factory WorkOrder.fromJson(Map<String, dynamic> json) {
    return WorkOrder(
      id: json['id'] ?? 0,
      operation: json['name'] ?? '',
      mo: json['production_id'][1] ?? '',
      workCenter: json['workcenter_id'][1] ?? '',
      workCenterId: json['workcenter_id'][0] ?? 0,
      product: json['product_id'][1] ?? '',
      // `mrp.workorder` has no `quantity` field on any version; the list asks
      // for `qty_remaining` ("Quantity To Be Produced"), which was never read.
      quantity: _number(json['quantity'] ?? json['qty_remaining']),
      expectedDuration: json['duration_expected'] ?? '',
      realDuration: json['duration'] ?? '',
      status: json['state'] ?? '',
      workingState: json['working_state']?.toString(),
      isUserWorking: json['is_user_working'] == true,
      productionState: json['production_state']?.toString(),
    );
  }

  /// Odoo sends datetimes as `YYYY-MM-DD HH:MM:SS` in UTC, without a zone.
  /// Returns null for anything that is not one (including `false`, which is
  /// how Odoo spells an empty value).
  static DateTime? parseOdooDateTime(dynamic value) {
    if (value is! String || value.isEmpty) return null;
    return DateTime.tryParse('${value.replaceFirst(' ', 'T')}Z');
  }

  /// This work order with [since] as the start of the user's running line.
  WorkOrder withWorkingSince(DateTime? since) => WorkOrder(
    id: id,
    operation: operation,
    mo: mo,
    workCenter: workCenter,
    workCenterId: workCenterId,
    product: product,
    quantity: quantity,
    expectedDuration: expectedDuration,
    realDuration: realDuration,
    status: status,
    workingState: workingState,
    isUserWorking: isUserWorking,
    workingSince: since,
    productionState: productionState,
  );

  /// How long this work order has been worked on, as the server counts it at
  /// [now]: the time already booked (`duration`, in minutes — Odoo books it
  /// when a line is closed) plus what the running line has accumulated since.
  ///
  /// This is what Odoo's own timer widget shows, and what a timer resumed
  /// after the work order was started elsewhere has to begin from. A start
  /// time in the future (the device clock behind the server's) counts as zero.
  Duration elapsedAt(DateTime now) {
    final booked = Duration(microseconds: (realDuration * 60000000).round());
    final since = workingSince;
    if (!isUserWorking || since == null) return booked;
    final running = now.toUtc().difference(since);
    return running.isNegative ? booked : booked + running;
  }

  static double _number(dynamic value) => value is num ? value.toDouble() : 0.0;

  /// The work center backing this operation is currently blocked (Odoo's
  /// own "Block"/"Unblock" feature — a productivity stop with a reason,
  /// e.g. machine breakdown or missing material). True on every version:
  /// on 19/20 this usually also shows up as `status == 'blocked'`, but on
  /// 17/18 `working_state` is the only place it appears.
  bool get isBlocked => workingState == 'blocked';

  /// This work order has run its course (done or cancelled).
  bool get isFinished => status == 'done' || status == 'cancel';

  /// Its manufacturing order is still a draft, so no work can be started yet.
  bool get isOfDraftOrder => productionState == 'draft';

  /// Whether the status badge should read "Blocked".
  ///
  /// [isBlocked] describes the *work center*, not this operation: a work order
  /// that already finished keeps showing Done in Odoo even if its work center
  /// was blocked afterwards. Use [isBlocked] for the Block/Unblock action —
  /// that one really is about the work center — and this for the badge.
  bool get showsBlockedStatus => isBlocked && !isFinished;

  /// Returns formatted duration string in HH:mm format.
  ///
  /// Converts realDuration (hours) to total minutes, then to hours:minutes.
  /// Returns '00:00' if duration is null or zero.
  String get formattedDuration {
    if (realDuration == 0.0) return '00:00';
    final totalMinutes = (realDuration * 60).round();
    final hours = totalMinutes ~/ 60;
    final minutes = totalMinutes % 60;
    return '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}';
  }

  /// Returns formatted expected duration string in HH:mm format.
  ///
  /// Similar to `formattedDuration`, but uses expectedDuration.
  String get formattedExpectedDuration {
    if (expectedDuration == 0.0) return '00:00';
    final totalMinutes = (expectedDuration * 60).round();
    final hours = totalMinutes ~/ 60;
    final minutes = totalMinutes % 60;
    return '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}';
  }
}
