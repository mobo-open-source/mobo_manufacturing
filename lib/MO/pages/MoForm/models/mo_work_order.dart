/// Model representing a single Work Order (operation) in a Manufacturing Order (MO).
///
/// In Odoo MRP, work orders are the individual operations/steps needed to produce
/// the finished product. Each work order is tied to a work center and has:
/// - planned/expected duration
/// - actual duration (tracked over time)
/// - cost per hour
/// - current state (pending/waiting up to Odoo 18, blocked from 19, then ready,
///   in progress, done, cancelled)
class MoWorkOrder {
  final int id;
  final String? operation;
  final List<dynamic>? workCenterId;
  final double? duration;
  final double? durationExpected;
  final double? costsHour;
  final String? state;

  /// `mrp.workorder.working_state` — related straight from `workcenter_id`,
  /// unchanged across all four versions: 'normal' / 'done' / 'blocked'. This
  /// is the field the real Block/Unblock feature (a workcenter productivity
  /// stop, not the work order's own `state`) toggles, so it's the only
  /// reliable "is this blocked?" signal on 17/18, where `state` itself never
  /// takes the value 'blocked' (see [isBlocked]).
  final String? workingState;

  /// `mrp.workorder.is_user_working` — the signed-in user has a running time
  /// line on this work order, wherever it was started (Odoo's backend, a
  /// tablet, this app). Same on 17/18/19/20.
  final bool isUserWorking;

  /// When the user's running time line began (UTC); null when not running or
  /// when it could not be read.
  final DateTime? workingSince;

  /// When the request that produced this row was sent. A timer pressed on this
  /// device after that moment is newer than what the row says, so reconciling
  /// timers with the row must leave it alone (see `BackgroundTimerService`).
  final DateTime? requestedAt;

  /// The server's work order `state` can itself be 'blocked' (Odoo 19+), so it
  /// is what the badge shows; the work center's `working_state` then only
  /// drives Block/Unblock. Before 19 `state` never says blocked, and
  /// `working_state` is the only place a block appears (see [showsBlockedStatus]).
  final bool stateHasBlocked;

  /// How many quality checks Odoo has on this work order (`check_ids`, with
  /// the Enterprise Quality apps); 0 without them.
  final int qualityCheckCount;

  MoWorkOrder({
    required this.id,
    this.operation,
    this.workCenterId,
    this.duration,
    this.durationExpected,
    this.costsHour,
    this.state,
    this.workingState,
    this.isUserWorking = false,
    this.workingSince,
    this.requestedAt,
    this.stateHasBlocked = false,
    this.qualityCheckCount = 0,
  });

  /// Creates a `MoWorkOrder` from an Odoo JSON response.
  factory MoWorkOrder.fromJson(Map<String, dynamic> json) {
    return MoWorkOrder(
      id: json['id'] is int ? json['id'] : 0,
      operation: json['name']?.toString(),
      workCenterId: json['workcenter_id'] as List<dynamic>?,
      duration: (json['duration'] ?? 0).toDouble(),
      durationExpected: (json['duration_expected'] ?? 0).toDouble(),
      costsHour: (json['costs_hour'] ?? 0).toDouble(),
      state: json['state']?.toString(),
      workingState: json['working_state']?.toString(),
      isUserWorking: json['is_user_working'] == true,
      qualityCheckCount: json['check_ids'] is List
          ? (json['check_ids'] as List).length
          : 0,
    );
  }

  /// This work order with what the server said about the user's running line
  /// ([workingSince]) and when it was asked ([requestedAt]).
  MoWorkOrder withServerState({
    DateTime? workingSince,
    required DateTime requestedAt,
    bool stateHasBlocked = false,
  }) => MoWorkOrder(
    id: id,
    operation: operation,
    workCenterId: workCenterId,
    duration: duration,
    durationExpected: durationExpected,
    costsHour: costsHour,
    state: state,
    workingState: workingState,
    isUserWorking: isUserWorking,
    workingSince: workingSince,
    requestedAt: requestedAt,
    stateHasBlocked: stateHasBlocked,
    qualityCheckCount: qualityCheckCount,
  );

  /// Whether a timer should be running for this work order: the user is
  /// working on it on the server and it has not been finished.
  bool get shouldRunTimer => isUserWorking && !isFinished;

  /// How long this work order has been worked on, as the server counts it at
  /// [now]: the booked `duration` (minutes) plus what the running line has
  /// accumulated since. A start in the future (device clock behind the
  /// server's) counts as zero.
  Duration elapsedAt(DateTime now) {
    final booked = Duration(microseconds: ((duration ?? 0) * 60000000).round());
    final since = workingSince;
    if (!isUserWorking || since == null) return booked;
    final running = now.toUtc().difference(since);
    return running.isNegative ? booked : booked + running;
  }

  /// Converts this instance to a simple map (useful for serialization or events).
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'operation': operation,
      'workcenter_id': workCenterId,
      'duration': duration,
      'duration_expected': durationExpected,
      'costs_hour': costsHour,
      'state': state,
      'working_state': workingState,
    };
  }

  /// The work center backing this operation is currently blocked (Odoo's
  /// own "Block"/"Unblock" feature — a productivity stop with a reason,
  /// e.g. machine breakdown or missing material). True on every version:
  /// on 19/20 this usually also shows up as `state == 'blocked'`, but on
  /// 17/18 `working_state` is the only place it appears.
  bool get isBlocked => workingState == 'blocked';

  /// This work order has run its course (done or cancelled).
  bool get isFinished => state == 'done' || state == 'cancel';

  /// Whether the status badge should read "Blocked".
  ///
  /// [isBlocked] describes the *work center*, not this operation: a work order
  /// that already finished keeps showing Done in Odoo even if its work center
  /// was blocked afterwards. Use [isBlocked] for the Block/Unblock action —
  /// that one really is about the work center — and this for the badge.
  bool get showsBlockedStatus => isBlocked && !isFinished;

  /// The work center's id, as `workcenter_id` is the Odoo `[id, name]` pair.
  int? get workCenterIdValue =>
      (workCenterId != null && workCenterId!.isNotEmpty)
      ? workCenterId![0] as int?
      : null;

  // ────────────────────────────────────────────────
  // Convenience getters
  // ────────────────────────────────────────────────

  /// Display name of the assigned work center (or '-' if missing)
  String get workCenterName {
    if (workCenterId != null && workCenterId!.length > 1) {
      return workCenterId![1].toString();
    }
    return '-';
  }

  /// Formats actual duration as HH:mm (e.g. "02:45")
  String get formattedDuration {
    if (duration == null || duration == 0.0) return '00:00';
    final totalMinutes = (duration! * 60).round();
    final hours = totalMinutes ~/ 60;
    final minutes = totalMinutes % 60;
    return '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}';
  }

  /// Formats expected duration as HH:mm
  String get formattedExpectedDuration {
    if (durationExpected == null || durationExpected == 0.0) return '00:00';
    final totalMinutes = (durationExpected! * 60).round();
    final hours = totalMinutes ~/ 60;
    final minutes = totalMinutes % 60;
    return '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}';
  }
}
