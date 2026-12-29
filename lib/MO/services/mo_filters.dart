/// What the Manufacturing Orders list is filtered by when it is first opened:
/// *To Do*, as Odoo's own action opens (`search_default_todo`). The user can
/// take it off, and nothing puts it back until the account changes.
const List<String> manufacturingOrderDefaultFilters = ['to_do'];

/// The orders the Manufacturing Orders list can be shown in: label → the
/// `order` sent to Odoo. The empty one is Odoo's own (`priority desc,
/// date_start asc, id`: starred first, then the earliest start), so the list
/// opens as Odoo's does.
const Map<String, String> manufacturingOrderSorts = {
  'Default (as in Odoo)': '',
  'Latest created first': 'create_date desc, id desc',
  'Latest start date first': 'date_start desc, id desc',
};

/// What Odoo's own Manufacturing Orders action starts from, whatever the
/// filters: the orders of an operation type that is still active. Orders of an
/// archived one are in the database but never listed or counted by Odoo, so a
/// count that left this out would be higher than the one Odoo shows.
const List<dynamic> manufacturingOrderBaseDomain = [
  ['picking_type_id.active', '=', true],
];

/// The sections of the Manufacturing Orders filter sheet: title → label shown →
/// filter key.
///
/// The sections are also how filters combine, as in Odoo's search view, where
/// the filters between two separators are alternatives and the groups all
/// apply: *Draft* and *Confirmed* list both kinds of order, while *Draft* and
/// *To Do* list the orders that are both.
const Map<String, Map<String, String>> manufacturingOrderFilterSections = {
  'Status': {
    'Draft': 'draft',
    'Confirmed': 'confirm',
    'Planned': 'planned',
    'In Progress': 'progress',
    'To Close': 'close',
    'Done': 'done',
    'Cancelled': 'cancel',
  },
  'Components': {
    'MO Ready': 'mo_ready',
    'Awaiting Components': 'waiting_components',
    'Late Components': 'late_components',
  },
  'Scheduling': {'To Do': 'to_do', 'Delays': 'delays'},
};

/// The domain of the Manufacturing Orders list's filters (`mrp.production`).
///
/// The keys are the ones of [manufacturingOrderFilterSections]. Within a
/// section the keys are alternatives (an order matches if it matches any of
/// them); the sections all apply (an order must match each section that has a
/// key chosen). So *Draft* + *To Do* is the draft orders, and *Draft* +
/// *Confirmed* is both kinds.
///
/// One definition for everyone: the list uses it to fetch and count, and the
/// dashboard to count the orders behind each card, so a card's number is always
/// the number of rows its tap opens.
///
/// [now] is only for tests; `delays` compares against the present.
///
/// [hasIsDelayed] is whether the server has the `is_delayed` field (Odoo 18
/// on), which `delays` then uses as Odoo's own filter does; see
/// [MoDelaySupport] for how it is learned.
List<dynamic> manufacturingOrderFilterDomain(
  List<String> filters, {
  DateTime? now,
  bool hasIsDelayed = false,
}) {
  final domain = <dynamic>[];

  for (final section in manufacturingOrderFilterSections.values) {
    // The terms of the chosen keys of this section, in the sheet's order.
    final alternatives = <List<dynamic>>[
      for (final key in section.values)
        if (filters.contains(key))
          ?_filterTerm(key, now: now, hasIsDelayed: hasIsDelayed),
    ];

    // `a | b | c` in Polish notation is two `|` in front of three terms.
    for (var i = 1; i < alternatives.length; i++) {
      domain.add('|');
    }
    for (final alternative in alternatives) {
      domain.addAll(alternative);
    }
  }
  return domain;
}

/// What one filter key selects, as the terms of a domain.
List<dynamic>? _filterTerm(
  String filter, {
  DateTime? now,
  required bool hasIsDelayed,
}) {
  switch (filter) {
    case 'to_do':
      return [
        [
          'state',
          'in',
          ['draft', 'confirmed', 'progress', 'to_close'],
        ],
      ];
    case 'done':
      return [
        ['state', '=', 'done'],
      ];
    case 'cancel':
      return [
        ['state', '=', 'cancel'],
      ];
    case 'draft':
      return [
        ['state', '=', 'draft'],
      ];
    case 'confirm':
      return [
        ['state', '=', 'confirmed'],
      ];
    case 'planned':
      return [
        ['is_planned', '=', true],
      ];
    case 'progress':
      return [
        ['state', '=', 'progress'],
      ];
    case 'close':
      return [
        ['state', '=', 'to_close'],
      ];
    case 'waiting_components':
      return [
        [
          'reservation_state',
          'in',
          ['waiting', 'confirmed'],
        ],
      ];
    case 'mo_ready':
      return [
        ['reservation_state', '=', 'assigned'],
      ];
    case 'delays' when hasIsDelayed:
      // Odoo 18+'s "Delayed Productions": a delay alert, or an order that is
      // `is_delayed` — confirmed, in progress or to close, with a deadline
      // that is past or earlier than its scheduled end.
      return [
        '|',
        ['delay_alert_date', '!=', false],
        ['is_delayed', '=', true],
      ];
    case 'delays':
      // Odoo 17's *Delays*: a delay alert, or a confirmed order past its
      // deadline.
      return [
        '|',
        ['delay_alert_date', '!=', false],
        '&',
        [
          'date_deadline',
          '<',
          (now ?? DateTime.now()).toUtc().toString().substring(0, 19),
        ],
        ['state', '=', 'confirmed'],
      ];
    case 'late_components':
      return [
        ['components_availability_state', '=', 'late'],
      ];
  }
  return null;
}
