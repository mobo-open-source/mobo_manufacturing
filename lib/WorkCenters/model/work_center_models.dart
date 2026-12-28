import 'package:equatable/equatable.dart';

import '../../BoM/model/bom_models.dart';
import '../../DashboardHome/model/dashboard_models.dart' show WorkCenterState;
import '../../shared/utils/odoo_html.dart';

export '../../DashboardHome/model/dashboard_models.dart' show WorkCenterState;
export '../../shared/utils/odoo_html.dart'
    show htmlToPlainText, plainTextToHtml;

/// A tag of a work center (`mrp.workcenter.tag`).
class WorkCenterTag extends Equatable {
  final int id;
  final String name;

  /// Odoo's colour index (0-11); 0 is "no colour".
  final int color;

  const WorkCenterTag(this.id, this.name, {this.color = 0});

  @override
  List<Object?> get props => [id, name, color];
}

/// One row of the work center list.
class WorkCenterItem extends Equatable {
  final int id;
  final String name;
  final String code;
  final bool active;
  final WorkCenterState state;
  final String companyName;

  /// Tag ids as read; [tags] holds them once their names are known.
  final List<int> tagIds;
  final List<WorkCenterTag> tags;

  /// Work orders still to do, to launch, in progress and late — Odoo's own
  /// numbers, as on its overview.
  final int total;
  final int ready;
  final int inProgress;
  final int late;

  final double oee;
  final double oeeTarget;

  const WorkCenterItem({
    required this.id,
    required this.name,
    this.code = '',
    this.active = true,
    this.state = WorkCenterState.idle,
    this.companyName = '',
    this.tagIds = const [],
    this.tags = const [],
    this.total = 0,
    this.ready = 0,
    this.inProgress = 0,
    this.late = 0,
    this.oee = 0,
    this.oeeTarget = 0,
  });

  /// A row as `search_read` returns it, or null when it has no id.
  static WorkCenterItem? fromJson(Map<String, dynamic> json) {
    final id = odooId(json['id']);
    if (id == null) return null;
    final name = odooText(json['name']);
    final tagIds = json['tag_ids'];
    return WorkCenterItem(
      id: id,
      name: name.isEmpty ? 'Work center $id' : name,
      code: odooText(json['code']),
      // A reply without the field is an active record: archived ones say so.
      active: json['active'] != false,
      state: WorkCenterState.fromOdoo(json['working_state']),
      companyName: many2oneName(json['company_id']),
      tagIds: [
        if (tagIds is List)
          for (final tag in tagIds)
            if (tag is int) tag,
      ],
      total: odooInt(json['workorder_count']),
      ready: odooInt(json['workorder_ready_count']),
      inProgress: odooInt(json['workorder_progress_count']),
      late: odooInt(json['workorder_late_count']),
      oee: odooNumber(json['oee']),
      oeeTarget: odooNumber(json['oee_target']),
    );
  }

  WorkCenterItem withTags(Map<int, WorkCenterTag> known) => WorkCenterItem(
    id: id,
    name: name,
    code: code,
    active: active,
    state: state,
    companyName: companyName,
    tagIds: tagIds,
    tags: [
      for (final id in tagIds)
        if (known[id] case final tag?) tag,
    ],
    total: total,
    ready: ready,
    inProgress: inProgress,
    late: late,
    oee: oee,
    oeeTarget: oeeTarget,
  );

  /// Odoo shows the OEE in red when it falls short of its target.
  bool get belowTarget => oeeTarget > 0 && oee < oeeTarget;

  @override
  List<Object?> get props => [
    id,
    name,
    code,
    active,
    state,
    companyName,
    tagIds,
    tags,
    total,
    ready,
    inProgress,
    late,
    oee,
    oeeTarget,
  ];
}

/// One page of the list with the total behind the filters.
class WorkCenterPage extends Equatable {
  final List<WorkCenterItem> items;
  final int total;

  const WorkCenterPage(this.items, this.total);

  @override
  List<Object?> get props => [items, total];
}

/// What a work center can produce of one product (or of any product, from Odoo
/// 19): how many at once, and the setup and cleanup it needs.
class WorkCenterCapacity extends Equatable {
  /// Null for a row that has not been saved yet.
  final int? id;

  /// Null means "all products" (Odoo 19 and later).
  final int? productId;
  final String productName;

  /// The unit, which Odoo derives from the product; shown, never sent.
  final String uomName;
  final double capacity;

  /// Minutes.
  final double timeStart;
  final double timeStop;

  const WorkCenterCapacity({
    this.id,
    this.productId,
    this.productName = '',
    this.uomName = '',
    this.capacity = 1,
    this.timeStart = 0,
    this.timeStop = 0,
  });

  static WorkCenterCapacity? fromJson(Map<String, dynamic> json) {
    final id = odooId(json['id']);
    if (id == null) return null;
    // The unit field is `product_uom_id` up to Odoo 19 and `uom_id` on 20.
    final uom = json['uom_id'] ?? json['product_uom_id'];
    return WorkCenterCapacity(
      id: id,
      productId: many2oneId(json['product_id']),
      productName: many2oneName(json['product_id']),
      uomName: many2oneName(uom),
      capacity: odooNumber(json['capacity']),
      timeStart: odooNumber(json['time_start']),
      timeStop: odooNumber(json['time_stop']),
    );
  }

  WorkCenterCapacity copyWith({
    int? productId,
    String? productName,
    bool clearProduct = false,
    String? uomName,
    double? capacity,
    double? timeStart,
    double? timeStop,
  }) => WorkCenterCapacity(
    id: id,
    productId: clearProduct ? null : (productId ?? this.productId),
    productName: clearProduct ? '' : (productName ?? this.productName),
    uomName: uomName ?? this.uomName,
    capacity: capacity ?? this.capacity,
    timeStart: timeStart ?? this.timeStart,
    timeStop: timeStop ?? this.timeStop,
  );

  @override
  List<Object?> get props => [
    id,
    productId,
    productName,
    uomName,
    capacity,
    timeStart,
    timeStop,
  ];
}

/// One whole work center, as its form shows it.
class WorkCenterDetail extends Equatable {
  final int id;
  final String name;
  final String code;
  final String barcode;
  final bool active;
  final WorkCenterState state;

  final int? companyId;
  final String companyName;
  final int? calendarId;
  final String calendarName;

  final List<WorkCenterTag> tags;
  final List<BomChoice> alternatives;

  /// Percent.
  final double timeEfficiency;
  final double oeeTarget;

  /// Pieces at once; only on Odoo 17 and 18, null elsewhere.
  final double? defaultCapacity;

  /// Minutes.
  final double timeStart;
  final double timeStop;
  final double costsHour;
  final String note;

  /// What the last month says: OEE (%), blocked hours, the load in minutes and
  /// the performance (%).
  final double oee;
  final double blockedTime;
  final double load;
  final double performance;

  final int total;
  final int ready;
  final int inProgress;
  final int late;

  final List<WorkCenterCapacity> capacities;

  const WorkCenterDetail({
    required this.id,
    required this.name,
    this.code = '',
    this.barcode = '',
    this.active = true,
    this.state = WorkCenterState.idle,
    this.companyId,
    this.companyName = '',
    this.calendarId,
    this.calendarName = '',
    this.tags = const [],
    this.alternatives = const [],
    this.timeEfficiency = 100,
    this.oeeTarget = 90,
    this.defaultCapacity,
    this.timeStart = 0,
    this.timeStop = 0,
    this.costsHour = 0,
    this.note = '',
    this.oee = 0,
    this.blockedTime = 0,
    this.load = 0,
    this.performance = 0,
    this.total = 0,
    this.ready = 0,
    this.inProgress = 0,
    this.late = 0,
    this.capacities = const [],
  });

  /// The header row of `search_read`, with the records its many2many fields
  /// point at already resolved by the caller.
  factory WorkCenterDetail.fromJson(
    Map<String, dynamic> json, {
    List<WorkCenterTag> tags = const [],
    List<BomChoice> alternatives = const [],
    List<WorkCenterCapacity> capacities = const [],
  }) {
    final capacity = json['default_capacity'];
    return WorkCenterDetail(
      id: odooInt(json['id']),
      name: odooText(json['name']),
      code: odooText(json['code']),
      barcode: odooText(json['barcode']),
      active: json['active'] != false,
      state: WorkCenterState.fromOdoo(json['working_state']),
      companyId: many2oneId(json['company_id']),
      companyName: many2oneName(json['company_id']),
      calendarId: many2oneId(json['resource_calendar_id']),
      calendarName: many2oneName(json['resource_calendar_id']),
      tags: tags,
      alternatives: alternatives,
      timeEfficiency: json.containsKey('time_efficiency')
          ? odooNumber(json['time_efficiency'])
          : 100,
      oeeTarget: odooNumber(json['oee_target']),
      defaultCapacity: capacity is num ? capacity.toDouble() : null,
      timeStart: odooNumber(json['time_start']),
      timeStop: odooNumber(json['time_stop']),
      costsHour: odooNumber(json['costs_hour']),
      note: htmlToPlainText(json['note']),
      oee: odooNumber(json['oee']),
      blockedTime: odooNumber(json['blocked_time']),
      load: odooNumber(json['workcenter_load']),
      performance: odooNumber(json['performance']),
      total: odooInt(json['workorder_count']),
      ready: odooInt(json['workorder_ready_count']),
      inProgress: odooInt(json['workorder_progress_count']),
      late: odooInt(json['workorder_late_count']),
      capacities: capacities,
    );
  }

  @override
  List<Object?> get props => [
    id,
    name,
    code,
    barcode,
    active,
    state,
    companyId,
    companyName,
    calendarId,
    calendarName,
    tags,
    alternatives,
    timeEfficiency,
    oeeTarget,
    defaultCapacity,
    timeStart,
    timeStop,
    costsHour,
    note,
    oee,
    blockedTime,
    load,
    performance,
    total,
    ready,
    inProgress,
    late,
    capacities,
  ];
}

/// A failure whose message is already fit for the screen.
class WorkCenterException implements Exception {
  final String message;

  const WorkCenterException(this.message);

  /// Just the message, so `odooErrorMessage` shows it as written.
  @override
  String toString() => message;
}

/// "2 h 30 min" for [minutes], as the form's setup and cleanup times read.
String formatWorkMinutes(double minutes) {
  final total = minutes.round();
  if (total <= 0) return '0 min';
  final hours = total ~/ 60;
  final rest = total % 60;
  if (hours == 0) return '$rest min';
  if (rest == 0) return '$hours h';
  return '$hours h $rest min';
}

/// The hours of a time log as Odoo's stat button shows them (`12.5`).
String formatWorkHours(double hours) {
  if (hours == hours.roundToDouble()) return hours.round().toString();
  return hours.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '');
}
