import 'package:mobo_manufacturing_app/WorkCenters/service/work_center_schema.dart';
import 'package:mobo_manufacturing_app/WorkCenters/service/work_center_service.dart';

import '../BoM/bom_fixtures.dart';

/// `fields_get` of `mrp.workcenter` as each Odoo version defines it, taken from
/// the 17.0, 18.0, 19.0 and 20 (19.5 alpha) sources:
/// * `default_capacity` is 17 and 18 only;
/// * `kanban_dashboard_graph` (weekly load) is 18 and later;
/// * `barcode` is 20 only.
Map<String, dynamic> workCenterFieldsFor(OdooVersion version) {
  final has18 = version != OdooVersion.v17;
  final names = <String>[
    'id',
    'name',
    'code',
    'active',
    'working_state',
    'company_id',
    'resource_calendar_id',
    'tag_ids',
    'alternative_workcenter_ids',
    'time_efficiency',
    'oee_target',
    'time_start',
    'time_stop',
    'costs_hour',
    'note',
    'oee',
    'blocked_time',
    'workcenter_load',
    'performance',
    'workorder_count',
    'workorder_ready_count',
    'workorder_progress_count',
    'workorder_late_count',
    'sequence',
    'capacity_ids',
    if (version == OdooVersion.v17 || version == OdooVersion.v18)
      'default_capacity',
    if (has18) 'kanban_dashboard_graph',
    if (version == OdooVersion.v20) 'barcode',
  ];
  return {
    for (final name in names) name: {'type': 'char', 'string': name},
  };
}

/// `fields_get` of `mrp.workcenter.capacity`: the product is required up to
/// Odoo 18, and the unit is `uom_id` on 20 only.
Map<String, dynamic> capacityFieldsFor(OdooVersion version) {
  final productRequired =
      version == OdooVersion.v17 || version == OdooVersion.v18;
  return {
    'id': {'type': 'integer'},
    'workcenter_id': {'type': 'many2one', 'required': true},
    'product_id': {'type': 'many2one', 'required': productRequired},
    version == OdooVersion.v20 ? 'uom_id' : 'product_uom_id': {
      'type': 'many2one',
    },
    'capacity': {'type': 'float'},
    'time_start': {'type': 'float'},
    'time_stop': {'type': 'float'},
  };
}

/// Teaches [odoo] the two `fields_get` answers of [version].
void installWorkCenterSchema(FakeOdoo odoo, OdooVersion version) {
  odoo.on('mrp.workcenter.fields_get', (_) => workCenterFieldsFor(version));
  odoo.on(
    'mrp.workcenter.capacity.fields_get',
    (_) => capacityFieldsFor(version),
  );
}

/// The schema of [version], built the way the service builds it.
WorkCenterSchema workCenterSchemaFor(OdooVersion version) =>
    WorkCenterSchema.fromFieldsGet(
      workcenter: workCenterFieldsFor(version),
      capacity: capacityFieldsFor(version),
    );

/// A service on [odoo] for a server named [server] (the schema cache is keyed
/// by it, so tests do not see each other's).
WorkCenterService workCenterServiceFor(
  FakeOdoo odoo, {
  String server = 'wc-test',
  bool manager = true,
  bool multiCompany = false,
  int? company = 1,
}) => WorkCenterService(
  call: odoo.call,
  ensureOnline: () async {},
  serverKey: () async => server,
  inGroup: (group) async => switch (group) {
    'mrp.group_mrp_manager' => manager,
    'base.group_multi_company' => multiCompany,
    _ => false,
  },
  activeCompany: () async => company,
);

/// A `mrp.workcenter` row as `search_read` returns it.
Map<String, dynamic> wcRow(
  int id,
  String name, {
  String code = '',
  String state = 'normal',
  bool active = true,
  List<int> tags = const [],
  int count = 0,
  int ready = 0,
  int progress = 0,
  int late = 0,
  double oee = 0,
  double target = 90,
  String company = '',
}) => {
  'id': id,
  'name': name,
  'code': code.isEmpty ? false : code,
  'active': active,
  'working_state': state,
  'company_id': company.isEmpty ? false : [1, company],
  'tag_ids': tags,
  'workorder_count': count,
  'workorder_ready_count': ready,
  'workorder_progress_count': progress,
  'workorder_late_count': late,
  'oee': oee,
  'oee_target': target,
  'sequence': 1,
};

/// The header row of one work center, as `loadDetail` reads it on [version].
Map<String, dynamic> wcDetailRow(
  OdooVersion version, {
  int id = 7,
  String name = 'Assembly Line',
  bool active = true,
  List<int> tags = const [3],
  List<int> alternatives = const [8],
}) => {
  'id': id,
  'name': name,
  'code': 'AL-1',
  'active': active,
  'working_state': 'done',
  'company_id': [1, 'My Company'],
  'resource_calendar_id': [2, 'Standard 40 hours/week'],
  'tag_ids': tags,
  'alternative_workcenter_ids': alternatives,
  'time_efficiency': 85.0,
  'oee_target': 90.0,
  if (version == OdooVersion.v17 || version == OdooVersion.v18)
    'default_capacity': 2.0,
  if (version == OdooVersion.v20) 'barcode': 'WC-0007',
  'time_start': 15.0,
  'time_stop': 5.0,
  'costs_hour': 42.5,
  'note': '<p>Main line</p><p>Second shift only</p>',
  'oee': 78.4,
  'blocked_time': 3.5,
  'workcenter_load': 600.0,
  'performance': 92,
  'workorder_count': 9,
  'workorder_ready_count': 4,
  'workorder_progress_count': 2,
  'workorder_late_count': 1,
};

/// Teaches [odoo] one whole work center (id 7) as [version] answers.
void installWorkCenter(
  FakeOdoo odoo,
  OdooVersion version, {
  bool active = true,
}) {
  installWorkCenterSchema(odoo, version);
  final uom = version == OdooVersion.v20 ? 'uom_id' : 'product_uom_id';

  odoo.on(
    'mrp.workcenter.search_read',
    (_) => [wcDetailRow(version, active: active)],
  );
  odoo.on('mrp.workcenter.search_count', (_) => 1);
  odoo.on(
    'mrp.workcenter.tag.read',
    (_) => [
      {'id': 3, 'name': 'Heavy', 'color': 2},
    ],
  );
  odoo.on(
    'mrp.workcenter.read',
    (_) => [
      {'id': 8, 'display_name': 'Paint Booth'},
    ],
  );
  odoo.on(
    'mrp.workcenter.capacity.search_read',
    (_) => [
      {
        'id': 11,
        'product_id': [21, 'Table'],
        uom: [1, 'Units'],
        'capacity': 4.0,
        'time_start': 10.0,
        'time_stop': 5.0,
      },
    ],
  );
}
