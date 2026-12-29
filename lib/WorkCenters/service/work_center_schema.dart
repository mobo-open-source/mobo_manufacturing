/// What the connected Odoo server's work centers look like.
///
/// `mrp.workcenter` changed between the four supported versions (checked
/// against the 17, 18, 19 and 20 sources):
///
/// | field                                    | 17  | 18  | 19  | 20  |
/// |------------------------------------------|-----|-----|-----|-----|
/// | `default_capacity`                       | yes | yes | –   | –   |
/// | `barcode`                                | –   | –   | –   | yes |
/// | `kanban_dashboard_graph` (weekly load)   | –   | yes | yes | yes |
/// | `workorder_pending_count`/`_blocked_count` | pending | pending | blocked | blocked |
/// | capacity: product required               | yes | yes | no  | no  |
/// | capacity: unit field                     | `product_uom_id` | `product_uom_id` | `product_uom_id` | `uom_id` |
///
/// A read or write naming a field the model lacks fails as a whole, so the
/// names are read from the server once (`fields_get`) instead of being taken
/// from a version number, which a `19.5` alpha would get wrong.
class WorkCenterSchema {
  final Set<String> fields;
  final Set<String> capacityFields;

  /// Whether a product capacity must name a product (Odoo 17 and 18); from 19 a
  /// capacity without one holds for every product.
  final bool capacityProductRequired;

  const WorkCenterSchema({
    required this.fields,
    required this.capacityFields,
    this.capacityProductRequired = false,
  });

  /// Builds the schema from the answers of `fields_get`
  /// (`{field: {type, string, required}}`) of the two models.
  factory WorkCenterSchema.fromFieldsGet({
    required Map<String, dynamic> workcenter,
    required Map<String, dynamic> capacity,
  }) {
    final product = capacity['product_id'];
    return WorkCenterSchema(
      fields: workcenter.keys.toSet(),
      capacityFields: capacity.keys.toSet(),
      capacityProductRequired: product is Map && product['required'] == true,
    );
  }

  /// Odoo 17 and 18 hold one capacity for the whole work center.
  bool get hasDefaultCapacity => fields.contains('default_capacity');

  bool get hasBarcode => fields.contains('barcode');

  /// Whether the server can draw the weekly load (Odoo 18 and later).
  bool get hasLoadGraph => fields.contains('kanban_dashboard_graph');

  /// Whether the server has product capacities at all.
  bool get hasCapacities =>
      fields.contains('capacity_ids') && capacityFields.isNotEmpty;

  /// The unit field of a product capacity.
  String get capacityUom =>
      capacityFields.contains('uom_id') ? 'uom_id' : 'product_uom_id';

  /// [wanted] without the fields the model does not have, in the order given.
  List<String> only(Set<String> available, Iterable<String> wanted) => [
    for (final field in wanted)
      if (available.contains(field)) field,
  ];

  /// Fields read for a row of the list.
  List<String> get listFields => only(fields, [
    'id',
    'name',
    'code',
    'active',
    'working_state',
    'company_id',
    'tag_ids',
    'workorder_count',
    'workorder_ready_count',
    'workorder_progress_count',
    'workorder_late_count',
    'oee',
    'oee_target',
    'sequence',
  ]);

  /// Fields read for the header of one work center.
  List<String> get detailFields => only(fields, [
    'id',
    'name',
    'code',
    'barcode',
    'active',
    'working_state',
    'company_id',
    'resource_calendar_id',
    'tag_ids',
    'alternative_workcenter_ids',
    'time_efficiency',
    'oee_target',
    'default_capacity',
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
  ]);

  /// Fields read for the product capacities.
  List<String> get capacityReadFields => only(capacityFields, [
    'id',
    'product_id',
    capacityUom,
    'capacity',
    'time_start',
    'time_stop',
  ]);
}
