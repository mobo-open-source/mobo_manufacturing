import '../../BoM/model/bom_models.dart';
import '../model/work_center_models.dart';
import 'work_center_schema.dart';

/// The fields of the form that can be wrong, for showing a message at the right
/// place.
enum WorkCenterFormField {
  name,
  calendar,
  timeEfficiency,
  oeeTarget,
  defaultCapacity,
  capacities,
}

/// A work center as the form edits it.
///
/// Mutable on purpose: the form changes it field by field, and [clone] /
/// [sameAs] tell whether anything changed since it was loaded.
class WorkCenterDraft {
  String name;
  String code;
  String barcode;

  int? companyId;
  String companyName;
  int? calendarId;
  String calendarName;

  List<WorkCenterTag> tags;
  List<BomChoice> alternatives;

  double timeEfficiency;
  double oeeTarget;
  double defaultCapacity;
  double timeStart;
  double timeStop;
  double costsHour;
  String note;

  List<WorkCenterCapacity> capacities;

  WorkCenterDraft({
    this.name = '',
    this.code = '',
    this.barcode = '',
    this.companyId,
    this.companyName = '',
    this.calendarId,
    this.calendarName = '',
    List<WorkCenterTag>? tags,
    List<BomChoice>? alternatives,
    this.timeEfficiency = 100,
    this.oeeTarget = 90,
    this.defaultCapacity = 1,
    this.timeStart = 0,
    this.timeStop = 0,
    this.costsHour = 0,
    this.note = '',
    List<WorkCenterCapacity>? capacities,
  }) : tags = tags ?? [],
       alternatives = alternatives ?? [],
       capacities = capacities ?? [];

  factory WorkCenterDraft.fromDetail(WorkCenterDetail detail) =>
      WorkCenterDraft(
        name: detail.name,
        code: detail.code,
        barcode: detail.barcode,
        companyId: detail.companyId,
        companyName: detail.companyName,
        calendarId: detail.calendarId,
        calendarName: detail.calendarName,
        tags: [...detail.tags],
        alternatives: [...detail.alternatives],
        timeEfficiency: detail.timeEfficiency,
        oeeTarget: detail.oeeTarget,
        defaultCapacity: detail.defaultCapacity ?? 1,
        timeStart: detail.timeStart,
        timeStop: detail.timeStop,
        costsHour: detail.costsHour,
        note: detail.note,
        capacities: [...detail.capacities],
      );

  WorkCenterDraft clone() => WorkCenterDraft(
    name: name,
    code: code,
    barcode: barcode,
    companyId: companyId,
    companyName: companyName,
    calendarId: calendarId,
    calendarName: calendarName,
    tags: [...tags],
    alternatives: [...alternatives],
    timeEfficiency: timeEfficiency,
    oeeTarget: oeeTarget,
    defaultCapacity: defaultCapacity,
    timeStart: timeStart,
    timeStop: timeStop,
    costsHour: costsHour,
    note: note,
    capacities: [...capacities],
  );

  bool sameAs(WorkCenterDraft other) =>
      name.trim() == other.name.trim() &&
      code.trim() == other.code.trim() &&
      barcode.trim() == other.barcode.trim() &&
      companyId == other.companyId &&
      calendarId == other.calendarId &&
      _sameIds(tags.map((t) => t.id), other.tags.map((t) => t.id)) &&
      _sameIds(
        alternatives.map((a) => a.id),
        other.alternatives.map((a) => a.id),
      ) &&
      timeEfficiency == other.timeEfficiency &&
      oeeTarget == other.oeeTarget &&
      defaultCapacity == other.defaultCapacity &&
      timeStart == other.timeStart &&
      timeStop == other.timeStop &&
      costsHour == other.costsHour &&
      note.trim() == other.note.trim() &&
      _sameList(capacities, other.capacities);

  static bool _sameIds(Iterable<int> a, Iterable<int> b) {
    final left = a.toList()..sort();
    final right = b.toList()..sort();
    return _sameList(left, right);
  }

  static bool _sameList<T>(List<T> a, List<T> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// What the form sends to Odoo, and what it checks first.
abstract final class WorkCenterPayload {
  /// What is wrong with [draft], by field — empty when it can be saved. The
  /// rules are Odoo's: a name and a working calendar are required, the time
  /// efficiency must be above zero (`CHECK(time_efficiency>0)`), the capacity
  /// of Odoo 17 and 18 strictly positive, and a work center cannot be an
  /// alternative of itself.
  static Map<WorkCenterFormField, String> validate(
    WorkCenterDraft draft,
    WorkCenterSchema schema, {
    int? selfId,
  }) {
    final problems = <WorkCenterFormField, String>{};

    if (draft.name.trim().isEmpty) {
      problems[WorkCenterFormField.name] = 'Enter a name for the work center.';
    }
    if (draft.calendarId == null) {
      problems[WorkCenterFormField.calendar] = 'Choose its working hours.';
    }
    if (!(draft.timeEfficiency > 0)) {
      problems[WorkCenterFormField.timeEfficiency] =
          'The time efficiency must be above 0%.';
    }
    if (draft.oeeTarget < 0 || draft.oeeTarget > 100) {
      problems[WorkCenterFormField.oeeTarget] =
          'The OEE target is a percentage from 0 to 100.';
    }
    if (schema.hasDefaultCapacity && !(draft.defaultCapacity > 0)) {
      problems[WorkCenterFormField.defaultCapacity] =
          'The capacity must be strictly positive.';
    }
    if (selfId != null && draft.alternatives.any((a) => a.id == selfId)) {
      problems[WorkCenterFormField.name] =
          'A work center cannot be an alternative of itself.';
    }

    for (final row in draft.capacities) {
      if (schema.capacityProductRequired && row.productId == null) {
        problems[WorkCenterFormField.capacities] =
            'Every capacity needs a product.';
        break;
      }
      if (row.capacity < 0) {
        problems[WorkCenterFormField.capacities] =
            'A capacity cannot be negative.';
        break;
      }
    }
    return problems;
  }

  /// The `create` values of [draft].
  static Map<String, dynamic> create(
    WorkCenterDraft draft,
    WorkCenterSchema schema,
  ) {
    final values = <String, dynamic>{
      'name': draft.name.trim(),
      if (draft.code.trim().isNotEmpty) 'code': draft.code.trim(),
      'resource_calendar_id': draft.calendarId,
      'company_id': ?draft.companyId,
      'tag_ids': [
        [
          6,
          0,
          [for (final tag in draft.tags) tag.id],
        ],
      ],
      'alternative_workcenter_ids': [
        [
          6,
          0,
          [for (final other in draft.alternatives) other.id],
        ],
      ],
      'time_efficiency': draft.timeEfficiency,
      'oee_target': draft.oeeTarget,
      if (schema.hasDefaultCapacity) 'default_capacity': draft.defaultCapacity,
      'time_start': draft.timeStart,
      'time_stop': draft.timeStop,
      'costs_hour': draft.costsHour,
      if (draft.note.trim().isNotEmpty) 'note': plainTextToHtml(draft.note),
      if (schema.hasBarcode && draft.barcode.trim().isNotEmpty)
        'barcode': draft.barcode.trim(),
    };
    if (schema.hasCapacities && draft.capacities.isNotEmpty) {
      values['capacity_ids'] = [
        for (final row in draft.capacities) [0, 0, _capacityValues(row)],
      ];
    }
    return values;
  }

  /// Only what changed between [original] and [edited]; empty when nothing did.
  static Map<String, dynamic> update(
    WorkCenterDetail original,
    WorkCenterDraft edited,
    WorkCenterSchema schema,
  ) {
    final before = WorkCenterDraft.fromDetail(original);
    final values = <String, dynamic>{};

    if (edited.name.trim() != before.name.trim()) {
      values['name'] = edited.name.trim();
    }
    if (edited.code.trim() != before.code.trim()) {
      // Odoo's way of saying "no code".
      values['code'] = edited.code.trim().isEmpty ? false : edited.code.trim();
    }
    if (schema.hasBarcode && edited.barcode.trim() != before.barcode.trim()) {
      values['barcode'] = edited.barcode.trim().isEmpty
          ? false
          : edited.barcode.trim();
    }
    if (edited.calendarId != before.calendarId) {
      values['resource_calendar_id'] = edited.calendarId;
    }
    if (edited.companyId != before.companyId) {
      values['company_id'] = edited.companyId ?? false;
    }
    if (!WorkCenterDraft._sameIds(
      edited.tags.map((t) => t.id),
      before.tags.map((t) => t.id),
    )) {
      values['tag_ids'] = [
        [
          6,
          0,
          [for (final tag in edited.tags) tag.id],
        ],
      ];
    }
    if (!WorkCenterDraft._sameIds(
      edited.alternatives.map((a) => a.id),
      before.alternatives.map((a) => a.id),
    )) {
      values['alternative_workcenter_ids'] = [
        [
          6,
          0,
          [for (final other in edited.alternatives) other.id],
        ],
      ];
    }
    if (edited.timeEfficiency != before.timeEfficiency) {
      values['time_efficiency'] = edited.timeEfficiency;
    }
    if (edited.oeeTarget != before.oeeTarget) {
      values['oee_target'] = edited.oeeTarget;
    }
    if (schema.hasDefaultCapacity &&
        edited.defaultCapacity != before.defaultCapacity) {
      values['default_capacity'] = edited.defaultCapacity;
    }
    if (edited.timeStart != before.timeStart) {
      values['time_start'] = edited.timeStart;
    }
    if (edited.timeStop != before.timeStop) {
      values['time_stop'] = edited.timeStop;
    }
    if (edited.costsHour != before.costsHour) {
      values['costs_hour'] = edited.costsHour;
    }
    // The text is what is compared: a description with markup the form cannot
    // show is left as it is until its text is changed.
    if (edited.note.trim() != before.note.trim()) {
      values['note'] = plainTextToHtml(edited.note);
    }

    if (schema.hasCapacities) {
      final commands = _capacityCommands(before.capacities, edited.capacities);
      if (commands.isNotEmpty) values['capacity_ids'] = commands;
    }
    return values;
  }

  /// One2many commands: delete what is gone, update what changed, add what is
  /// new.
  static List<List<dynamic>> _capacityCommands(
    List<WorkCenterCapacity> before,
    List<WorkCenterCapacity> after,
  ) {
    final commands = <List<dynamic>>[];
    final kept = <int>{
      for (final row in after)
        if (row.id case final id?) id,
    };
    for (final row in before) {
      final id = row.id;
      if (id != null && !kept.contains(id)) commands.add([2, id, 0]);
    }
    final known = {
      for (final row in before)
        if (row.id case final id?) id: row,
    };
    for (final row in after) {
      final id = row.id;
      if (id == null) {
        commands.add([0, 0, _capacityValues(row)]);
      } else if (known[id] != row) {
        commands.add([1, id, _capacityValues(row)]);
      }
    }
    return commands;
  }

  /// A capacity row's values. The unit is left out: Odoo computes it from the
  /// product, and its field is not the same on every version.
  static Map<String, dynamic> _capacityValues(WorkCenterCapacity row) => {
    'product_id': row.productId ?? false,
    'capacity': row.capacity,
    'time_start': row.timeStart,
    'time_stop': row.timeStop,
  };
}
