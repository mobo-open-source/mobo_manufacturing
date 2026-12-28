import 'package:mobo_manufacturing_app/BoM/service/bom_schema.dart';
import 'package:mobo_manufacturing_app/BoM/service/bom_service.dart';

/// Stands in for the Odoo server: records every `call_kw` payload and answers
/// from a table keyed by `model.method`.
class FakeOdoo {
  final calls = <Map<String, dynamic>>[];
  final handlers = <String, dynamic Function(Map<String, dynamic>)>{};

  Future<dynamic> call(Map<String, dynamic> payload) async {
    calls.add(payload);
    final key = '${payload['model']}.${payload['method']}';
    final handler = handlers[key];
    if (handler == null) throw StateError('Unexpected call: $key');
    return handler(payload);
  }

  void on(String key, dynamic Function(Map<String, dynamic>) handler) =>
      handlers[key] = handler;

  List<Map<String, dynamic>> callsTo(String key) => [
    for (final c in calls)
      if ('${c['model']}.${c['method']}' == key) c,
  ];

  Map<String, dynamic> callTo(String key) => callsTo(key).first;

  List<dynamic> argsOf(String key) => callTo(key)['args'] as List;

  Map<String, dynamic> kwargsOf(String key) =>
      Map<String, dynamic>.from(callTo(key)['kwargs'] as Map);

  List<String> get methods => [
    for (final c in calls) '${c['model']}.${c['method']}',
  ];
}

/// The Odoo versions the Bill of Materials feature supports.
enum OdooVersion { v17, v18, v19, v20 }

Map<String, dynamic> _fields(
  Iterable<String> names, {
  Map<String, List<List<String>>> selections = const {},
}) => {
  for (final name in names)
    name: {
      'type': selections.containsKey(name) ? 'selection' : 'char',
      'string': name,
      if (selections.containsKey(name)) 'selection': selections[name],
    },
};

/// `fields_get` of the models the schema probes, as each version defines them.
///
/// Taken from the model definitions of the Odoo 17.0, 18.0, 19.0 and 20 (19.5
/// alpha) sources:
/// * the unit field is `uom_id` only on 20;
/// * `mrp.bom.consumption` exists on 17-19, not 20;
/// * `uom.uom.category_id` exists on 17-18;
/// * `product.template.detailed_type` is 17's, `uom_ids` is 19-20's;
/// * `enable_batch_size` / `batch_size` are 19-20's, `continuous` and `note` 20's;
/// * a component's `manual_consumption` and an operation's worksheet are 17-18's;
/// * an operation's `cost_mode` is 19-20's.
Map<String, Map<String, dynamic>> fieldsGetFor(OdooVersion version) {
  final is20 = version == OdooVersion.v20;
  final isOld = version == OdooVersion.v17 || version == OdooVersion.v18;
  final hasBatch = version == OdooVersion.v19 || is20;
  final hasConsumption = !is20;
  final unit = is20 ? 'uom_id' : 'product_uom_id';

  return {
    'mrp.bom': _fields(
      [
        'code',
        'active',
        'type',
        'product_tmpl_id',
        'product_id',
        'bom_line_ids',
        'byproduct_ids',
        'product_qty',
        unit,
        'sequence',
        'operation_ids',
        'ready_to_produce',
        'picking_type_id',
        'company_id',
        if (hasConsumption) 'consumption',
        'produce_delay',
        'days_to_prepare_mo',
        'allow_operation_dependencies',
        if (hasBatch) ...['enable_batch_size', 'batch_size'],
        if (is20) ...['component_count', 'continuous', 'note'],
      ],
      selections: {
        'type': [
          ['normal', 'Manufacture this product'],
          ['phantom', 'Kit'],
        ],
        'ready_to_produce': [
          ['all_available', ' When all components are available'],
          ['asap', 'When components for 1st operation are available'],
        ],
        if (hasConsumption)
          'consumption': [
            ['flexible', 'Allowed'],
            ['warning', 'Allowed with warning'],
            ['strict', 'Blocked'],
          ],
      },
    ),
    'mrp.bom.line': _fields([
      'product_id',
      'product_tmpl_id',
      'product_qty',
      unit,
      'sequence',
      'bom_id',
      'operation_id',
      'child_bom_id',
      'bom_product_template_attribute_value_ids',
      if (isOld) 'manual_consumption',
    ]),
    'mrp.bom.byproduct': _fields([
      'product_id',
      'product_qty',
      unit,
      'cost_share',
      'sequence',
      'bom_id',
      'operation_id',
      'bom_product_template_attribute_value_ids',
    ]),
    'mrp.routing.workcenter': _fields(
      [
        'name',
        'active',
        'workcenter_id',
        'sequence',
        'bom_id',
        'time_mode',
        'time_mode_batch',
        'time_cycle_manual',
        'blocked_by_operation_ids',
        'bom_product_template_attribute_value_ids',
        if (!isOld) 'cost_mode',
        if (isOld) ...[
          'worksheet_type',
          'worksheet',
          'worksheet_google_slide',
          'note',
        ],
      ],
      selections: {
        'time_mode': [
          ['auto', 'Compute based on tracked time'],
          ['manual', 'Set duration manually'],
        ],
        if (!isOld)
          'cost_mode': [
            ['actual', 'Actual time'],
            ['estimated', 'Theoretical time'],
          ],
        if (isOld)
          'worksheet_type': [
            ['pdf', 'PDF'],
            ['google_slide', 'Google Slide'],
            ['text', 'Text'],
          ],
      },
    ),
    'uom.uom': _fields([
      'name',
      if (version == OdooVersion.v17 || version == OdooVersion.v18)
        'category_id',
    ]),
    'product.template': _fields([
      'name',
      'type',
      'uom_id',
      if (version == OdooVersion.v17) 'detailed_type',
      if (version == OdooVersion.v19 || is20) 'uom_ids',
    ]),
  };
}

/// Teaches [odoo] to answer the schema probe as [version] would.
void installSchema(FakeOdoo odoo, OdooVersion version) {
  final fields = fieldsGetFor(version);
  for (final entry in fields.entries) {
    odoo.on('${entry.key}.fields_get', (_) => entry.value);
  }
}

/// The schema of [version], without a server.
BomSchema schemaFor(OdooVersion version) {
  final fields = fieldsGetFor(version);
  return BomSchema.fromFieldsGet(
    bom: fields['mrp.bom']!,
    line: fields['mrp.bom.line']!,
    byproduct: fields['mrp.bom.byproduct']!,
    operation: fields['mrp.routing.workcenter']!,
    uom: fields['uom.uom']!,
    template: fields['product.template']!,
  );
}

/// A [BomService] wired to [odoo], online, in the groups given.
BomService serviceFor(
  FakeOdoo odoo, {
  String server = 'test',
  Set<String> groups = const {},
  Future<void> Function()? ensureOnline,
}) => BomService(
  call: odoo.call,
  ensureOnline: ensureOnline ?? () async {},
  serverKey: () async => server,
  inGroup: (group) async => groups.contains(group),
  activeCompany: () async => 1,
);
