import '../../MO/pages/MoForm/models/work_center.dart';

/// The domain of the Work Orders list's status filters (`mrp.workorder`).
///
/// Odoo 19 replaced the `pending` and `waiting` work order states with a single
/// `blocked` one, so on 19 and 20 ([usesBlockedState]) those filters map onto
/// `blocked`, and "Draft" — which was a `pending` work order of a draft MO —
/// becomes any work order of a draft MO, as in Odoo 20's own search view.
///
/// One definition for everyone: the list fetches with it and the dashboard
/// counts with it, so a card's number is the number of rows its tap opens.
///
/// [now] is only for tests; `late` compares against today.
///
/// [readyExcludesDraftOrders] is whether the server's own "To Do" filter leaves
/// out the work orders of draft MOs (`production_state != 'draft'`). Odoo 20
/// does, Odoo 19 does not — its "To Do" is plain `state = ready`, so a work
/// order of a draft MO is listed there and must be here too. Null keeps the
/// 19/20 default of leaving them out.
List<dynamic> workOrderStatusDomain(
  String status, {
  required bool usesBlockedState,
  bool? readyExcludesDraftOrders,
  DateTime? now,
}) {
  final today = (now ?? DateTime.now()).toIso8601String().split('T').first;

  switch (status) {
    case 'progress':
      return [
        ['state', '=', 'progress'],
      ];

    case 'ready':
      if (usesBlockedState && readyExcludesDraftOrders == false) {
        return [
          ['state', '=', 'ready'],
        ];
      }
      if (usesBlockedState) {
        return [
          '&',
          ['state', '=', 'ready'],
          ['production_state', '!=', 'draft'],
        ];
      }
      return [
        ['state', '=', 'ready'],
      ];

    case 'blocked':
    case 'waiting':
    case 'pending':
      if (usesBlockedState) {
        return [
          ['state', '=', 'blocked'],
        ];
      }
      if (status == 'waiting') {
        return [
          ['state', '=', 'waiting'],
        ];
      }
      return [
        '&',
        ['state', '=', 'pending'],
        ['production_state', '!=', 'draft'],
      ];

    case 'draft':
      if (usesBlockedState) {
        return [
          ['production_state', '=', 'draft'],
        ];
      }
      return [
        '&',
        ['state', '=', 'pending'],
        ['production_state', '=', 'draft'],
      ];

    case 'finished':
      return [
        ['state', '=', 'done'],
      ];

    case lateStatus:
      return [
        '&',
        ['date_start', '<', today],
        ['state', '=', 'ready'],
      ];

    default:
      return [];
  }
}

/// The status key of the filter sheet's own section, *Scheduling*: it narrows
/// the status choices instead of adding to them.
const String lateStatus = 'late';

/// The domain of the statuses chosen in the sheet.
///
/// The chips of the *Status* section are alternatives: a work order matches if
/// it matches any of them. *Late* is a section of its own and, like Odoo's
/// search view, where it sits in a group apart, it applies too: *Ready* +
/// *Late* is the work orders that are both.
List<dynamic> workOrderStatusesDomain(
  List<String> statuses, {
  required bool usesBlockedState,
  bool? readyExcludesDraftOrders,
  DateTime? now,
}) {
  List<dynamic> domainOf(String status) => workOrderStatusDomain(
    status,
    usesBlockedState: usesBlockedState,
    readyExcludesDraftOrders: readyExcludesDraftOrders,
    now: now,
  );

  final alternatives = [
    for (final status in statuses)
      if (status != lateStatus) domainOf(status),
  ];

  return [
    // `a | b | c` in Polish notation is two `|` in front of three terms.
    for (var i = 1; i < alternatives.length; i++) '|',
    for (final domain in alternatives) ...domain,
    if (statuses.contains(lateStatus)) ...domainOf(lateStatus),
  ];
}

/// The prefix of a work center among the choices of the filter sheet, which
/// holds statuses as plain words: `wc:12` is the work center with id 12.
const String workCenterFilterPrefix = 'wc:';

/// The chips of the sheet's Work Center group: name → `wc:<id>`. Two centers
/// with one name are told apart by their id, since the name is the chip's key.
Map<String, String> workCenterFilterChoices(List<WorkCenter> centers) {
  final uses = <String, int>{};
  for (final center in centers) {
    uses[center.name] = (uses[center.name] ?? 0) + 1;
  }
  return {
    for (final center in centers)
      (uses[center.name] == 1 ? center.name : '${center.name} (#${center.id})'):
          '$workCenterFilterPrefix${center.id}',
  };
}

/// What the sheet shows as selected for the filters applied to the list.
List<String> appliedWorkOrderChoices({
  required List<String> statuses,
  required List<int> workCenterIds,
}) => [
  ...statuses,
  for (final id in workCenterIds) '$workCenterFilterPrefix$id',
];
