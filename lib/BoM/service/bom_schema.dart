/// What the connected Odoo server's bill of materials looks like.
///
/// Four major versions of Odoo are supported and the BoM models drifted between
/// them (checked against the 17, 18, 19 and 20 sources):
///
/// | change                                    | 17  | 18  | 19  | 20  |
/// |-------------------------------------------|-----|-----|-----|-----|
/// | unit of measure field on BoM/line/by-prod | `product_uom_id` | `product_uom_id` | `product_uom_id` | `uom_id` |
/// | `mrp.bom.consumption`                     | yes | yes | yes | removed |
/// | `uom.uom.category_id`                     | yes | yes | removed | removed |
/// | `mrp.bom.component_count` / sub-assemblies | –   | –   | –   | yes |
/// | `enable_batch_size` / `batch_size`        | –   | –   | yes | yes |
/// | `mrp.bom.continuous`, `mrp.bom.note`      | –   | –   | –   | yes |
/// | `mrp.bom.line.manual_consumption`         | yes | yes | –   | –   |
/// | operation worksheet (type, note, slide)   | yes | yes | –   | –   |
/// | operation `cost_mode`                     | –   | –   | yes | yes |
///
/// `write()` and `read()` reject a field the model does not have — one wrong
/// name fails the whole call — so the field names are not taken from a version
/// number (a `19.5` alpha server reports itself as 19 but already has Odoo
/// 20's names). They are read from the server once, with `fields_get`, and the
/// rest of the module asks this class what to send.
class BomSchema {
  final Set<String> bomFields;
  final Set<String> lineFields;
  final Set<String> byproductFields;
  final Set<String> operationFields;
  final Set<String> uomFields;
  final Set<String> templateFields;

  /// `mrp.bom.type` as the server defines it: value → label.
  ///
  /// Read from the server rather than fixed, because `mrp_subcontracting` adds
  /// a third type and the labels are translated.
  final Map<String, String> typeLabels;

  /// `mrp.bom.ready_to_produce`: value → label.
  final Map<String, String> readinessLabels;

  /// `mrp.bom.consumption`: value → label; empty on Odoo 20, which removed it.
  final Map<String, String> consumptionLabels;

  /// `mrp.routing.workcenter.time_mode`: value → label.
  final Map<String, String> timeModeLabels;

  /// `mrp.routing.workcenter.cost_mode`: value → label; empty before Odoo 19.
  final Map<String, String> costModeLabels;

  /// `mrp.routing.workcenter.worksheet_type`: value → label; empty from 19.
  final Map<String, String> worksheetTypeLabels;

  const BomSchema({
    required this.bomFields,
    required this.lineFields,
    required this.byproductFields,
    required this.operationFields,
    required this.uomFields,
    required this.templateFields,
    this.typeLabels = const {},
    this.readinessLabels = const {},
    this.consumptionLabels = const {},
    this.timeModeLabels = const {},
    this.costModeLabels = const {},
    this.worksheetTypeLabels = const {},
  });

  /// Builds the schema from the answers of `fields_get` for each model.
  ///
  /// Each answer is `{field: {type, string, selection?}}`.
  factory BomSchema.fromFieldsGet({
    required Map<String, dynamic> bom,
    required Map<String, dynamic> line,
    required Map<String, dynamic> byproduct,
    required Map<String, dynamic> operation,
    required Map<String, dynamic> uom,
    required Map<String, dynamic> template,
  }) {
    return BomSchema(
      bomFields: bom.keys.toSet(),
      lineFields: line.keys.toSet(),
      byproductFields: byproduct.keys.toSet(),
      operationFields: operation.keys.toSet(),
      uomFields: uom.keys.toSet(),
      templateFields: template.keys.toSet(),
      typeLabels: _selection(bom['type']),
      readinessLabels: _selection(bom['ready_to_produce']),
      consumptionLabels: _selection(bom['consumption']),
      timeModeLabels: _selection(operation['time_mode']),
      costModeLabels: _selection(operation['cost_mode']),
      worksheetTypeLabels: _selection(operation['worksheet_type']),
    );
  }

  /// `{value: label}` of a selection field's `fields_get` entry.
  static Map<String, String> _selection(dynamic field) {
    final options = field is Map ? field['selection'] : null;
    if (options is! List) return const {};
    final labels = <String, String>{};
    for (final option in options) {
      if (option is! List || option.length < 2) continue;
      final value = option.first;
      if (value is String) labels[value] = option[1].toString().trim();
    }
    return labels;
  }

  /// The unit of measure field of `mrp.bom`.
  String get bomUom =>
      bomFields.contains('uom_id') ? 'uom_id' : 'product_uom_id';

  /// The unit of measure field of `mrp.bom.line`.
  String get lineUom =>
      lineFields.contains('uom_id') ? 'uom_id' : 'product_uom_id';

  /// The unit of measure field of `mrp.bom.byproduct`.
  String get byproductUom =>
      byproductFields.contains('uom_id') ? 'uom_id' : 'product_uom_id';

  /// Whether the BoM has a `consumption` setting (17-19).
  bool get hasConsumption => bomFields.contains('consumption');

  /// Whether the BoM has the "Custom Operation Dependencies" switch.
  bool get hasOperationDependencies =>
      bomFields.contains('allow_operation_dependencies');

  /// Whether the BoM can produce in batches (Odoo 19 and later).
  bool get hasBatchSize =>
      bomFields.contains('enable_batch_size') &&
      bomFields.contains('batch_size');

  /// Whether the BoM has "Continuous Production" (Odoo 20).
  bool get hasContinuous => bomFields.contains('continuous');

  /// Whether the BoM has its own notes (Odoo 20).
  bool get hasNote => bomFields.contains('note');

  /// Whether a component can be marked as consumed by hand (Odoo 17 and 18).
  bool get hasManualConsumption => lineFields.contains('manual_consumption');

  /// Whether a component, by-product or operation can be limited to some
  /// variants of the finished product.
  bool get lineHasVariants =>
      lineFields.contains('bom_product_template_attribute_value_ids');
  bool get byproductHasVariants =>
      byproductFields.contains('bom_product_template_attribute_value_ids');
  bool get operationHasVariants =>
      operationFields.contains('bom_product_template_attribute_value_ids');

  /// Whether a component or by-product can name the operation it belongs to.
  bool get lineHasOperation => lineFields.contains('operation_id');
  bool get byproductHasOperation => byproductFields.contains('operation_id');

  /// Whether an operation has a duration mode (`auto` / `manual`).
  bool get hasTimeMode =>
      operationFields.contains('time_mode') &&
      operationFields.contains('time_mode_batch');

  /// Whether an operation says which time its cost is counted on (19+).
  bool get hasCostMode => operationFields.contains('cost_mode');

  /// Whether an operation can wait for other operations.
  bool get hasBlockedBy => operationFields.contains('blocked_by_operation_ids');

  /// Whether an operation has a worksheet (Odoo 17 and 18).
  bool get hasWorksheet => operationFields.contains('worksheet_type');

  /// Whether units of measure are grouped into categories (17-18). From 19 a
  /// unit is related to a reference unit instead, and a unit's family is the
  /// root of its `parent_path`.
  bool get uomHasCategory => uomFields.contains('category_id');

  /// [wanted] without the fields this model does not have, in the order given.
  ///
  /// `read` and `search_read` raise an access error for a field that is not
  /// there, so a field list is always filtered through here.
  List<String> only(Set<String> available, Iterable<String> wanted) => [
    for (final field in wanted)
      if (available.contains(field)) field,
  ];

  /// Fields read for a row of the list.
  List<String> get listFields => only(bomFields, [
    'id',
    'code',
    'product_tmpl_id',
    'product_id',
    'type',
    'product_qty',
    bomUom,
    'company_id',
    'active',
    'sequence',
    // Only the ids: enough to say "4 components" without reading the lines.
    'bom_line_ids',
    'byproduct_ids',
    'operation_ids',
  ]);

  /// Fields read for the header of one bill of materials.
  List<String> get detailFields => only(bomFields, [
    'id',
    'code',
    'active',
    'type',
    'product_tmpl_id',
    'product_id',
    'product_qty',
    bomUom,
    'company_id',
    'ready_to_produce',
    'consumption',
    'produce_delay',
    'days_to_prepare_mo',
    'picking_type_id',
    'allow_operation_dependencies',
    'enable_batch_size',
    'batch_size',
    'continuous',
    'note',
  ]);

  /// Fields read for the components of a bill of materials.
  List<String> get lineReadFields => only(lineFields, [
    'id',
    'product_id',
    'product_tmpl_id',
    'product_qty',
    lineUom,
    'sequence',
    'operation_id',
    'child_bom_id',
    'manual_consumption',
    'bom_product_template_attribute_value_ids',
  ]);

  /// Fields read for the by-products of a bill of materials.
  List<String> get byproductReadFields => only(byproductFields, [
    'id',
    'product_id',
    'product_qty',
    byproductUom,
    'cost_share',
    'sequence',
    'operation_id',
    'bom_product_template_attribute_value_ids',
  ]);

  /// Fields read for the operations of a bill of materials.
  List<String> get operationReadFields => only(operationFields, [
    'id',
    'name',
    'workcenter_id',
    'time_cycle_manual',
    'time_mode',
    'time_mode_batch',
    'cost_mode',
    'blocked_by_operation_ids',
    'bom_product_template_attribute_value_ids',
    'worksheet_type',
    'worksheet_google_slide',
    'note',
    'sequence',
  ]);

  /// The label of a BoM type, from the server when it said, else a default.
  String typeLabel(String type) {
    final label = typeLabels[type];
    if (label != null && label.isNotEmpty) return label;
    switch (type) {
      case 'normal':
        return 'Manufacture this product';
      case 'phantom':
        return 'Kit';
      case 'subcontract':
        return 'Subcontracting';
      default:
        return type;
    }
  }

  /// The BoM types to offer, in the server's order.
  ///
  /// Falls back to the two every version has when the server's list is missing.
  Map<String, String> get typeOptions => typeLabels.isNotEmpty
      ? typeLabels
      : const {'normal': 'Manufacture this product', 'phantom': 'Kit'};

  /// The readiness options, with Odoo's own labels when the server gave them.
  Map<String, String> get readinessOptions => readinessLabels.isNotEmpty
      ? readinessLabels
      : const {
          'all_available': 'When all components are available',
          'asap': 'When components for 1st operation are available',
        };

  /// The consumption options, empty when the server has no such setting.
  Map<String, String> get consumptionOptions => hasConsumption
      ? (consumptionLabels.isNotEmpty
            ? consumptionLabels
            : const {
                'flexible': 'Allowed',
                'warning': 'Allowed with warning',
                'strict': 'Blocked',
              })
      : const {};

  /// The duration modes of an operation, with Odoo's own labels when the
  /// server gave them.
  Map<String, String> get timeModeOptions => timeModeLabels.isNotEmpty
      ? timeModeLabels
      : const {
          'auto': 'Compute based on tracked time',
          'manual': 'Set duration manually',
        };

  /// The cost modes of an operation, empty when the server has none.
  Map<String, String> get costModeOptions => hasCostMode
      ? (costModeLabels.isNotEmpty
            ? costModeLabels
            : const {'actual': 'Actual time', 'estimated': 'Theoretical time'})
      : const {};

  /// The worksheet types of an operation, empty when the server has none.
  Map<String, String> get worksheetTypeOptions => hasWorksheet
      ? (worksheetTypeLabels.isNotEmpty
            ? worksheetTypeLabels
            : const {
                'pdf': 'PDF',
                'google_slide': 'Google Slide',
                'text': 'Text',
              })
      : const {};
}
