import 'package:equatable/equatable.dart';

import '../../shared/utils/odoo_html.dart';

/// The id of an Odoo many2one value (`[id, display_name]`, or a bare id), or
/// null when it is empty (`false`).
int? many2oneId(dynamic value) {
  if (value is List && value.isNotEmpty) {
    final first = value.first;
    if (first is int) return first;
  }
  if (value is int) return value;
  return null;
}

/// The display name of an Odoo many2one value, or an empty string when unset.
String many2oneName(dynamic value) {
  if (value is List && value.length > 1) {
    final name = value[1];
    if (name is String) return name;
  }
  return '';
}

/// The id of a record row, or null when the row has none (a row that has not
/// been saved) or it is not a number.
int? odooId(dynamic value) => value is int ? value : null;

/// The ids of a many2many / one2many value (`[1, 2]`); anything else is none.
List<int> odooIds(dynamic value) => value is List
    ? [
        for (final id in value)
          if (id is int) id,
      ]
    : const [];

/// The rows of a `search_read` / `read` answer as maps.
///
/// Anything that is not a map is skipped instead of cast, so a server that
/// answers with something unexpected yields fewer rows, never a crash.
List<Map<String, dynamic>> odooRows(dynamic rows) => rows is List
    ? [
        for (final row in rows)
          if (row is Map) Map<String, dynamic>.from(row),
      ]
    : const [];

/// The first row of a `search_read` / `read` answer, or null when there is none.
Map<String, dynamic>? odooFirstRow(dynamic rows) {
  final all = odooRows(rows);
  return all.isEmpty ? null : all.first;
}

/// A text field of an Odoo record: empty fields come back as `false`, which
/// must never reach the screen as the word "false".
String odooText(dynamic value) {
  if (value is String) return value;
  return '';
}

/// A number field of an Odoo record, `0` when it is unset.
double odooNumber(dynamic value) => value is num ? value.toDouble() : 0;

/// A whole-number field of an Odoo record, `0` when it is unset.
int odooInt(dynamic value) => value is num ? value.toInt() : 0;

/// The unit of measure of a BoM row.
///
/// Odoo 20 renamed `product_uom_id` to `uom_id` on the BoM, its lines and its
/// by-products, and a response only ever carries the one the server has — so
/// both are tried instead of guessing from a version number.
dynamic uomValue(Map<String, dynamic> json) =>
    json['uom_id'] ?? json['product_uom_id'];

/// A quantity as people write it: `2` rather than `2.0`, `0.25` rather than
/// `0.2500`.
String formatQuantity(double value) {
  if (value == value.roundToDouble()) return value.toInt().toString();
  var text = value.toStringAsFixed(4);
  text = text.replaceFirst(RegExp(r'0+$'), '');
  return text.endsWith('.') ? text.substring(0, text.length - 1) : text;
}

/// A duration given in minutes as people read it: `45 min`, `1 h 30 min`.
String formatMinutes(double minutes) {
  if (minutes < 60) return '${formatQuantity(minutes)} min';
  final hours = minutes ~/ 60;
  final rest = minutes - hours * 60;
  return rest == 0 ? '$hours h' : '$hours h ${formatQuantity(rest)} min';
}

/// A duration given in minutes as `HH:MM`, the way every duration is written
/// in the manufacturing order (`02:30`).
String formatClock(double minutes) {
  final total = minutes.isFinite ? minutes.round() : 0;
  final hours = total ~/ 60;
  final rest = total % 60;
  return '${hours.toString().padLeft(2, '0')}:'
      '${rest.toString().padLeft(2, '0')}';
}

/// The minutes in a `HH:MM` duration, or null when it is not one.
double? minutesFromClock(String clock) {
  final parts = clock.split(':');
  if (parts.length < 2) return null;
  final hours = int.tryParse(parts[0].trim());
  final minutes = int.tryParse(parts[1].trim());
  if (hours == null || minutes == null) return null;
  return (hours * 60 + minutes).toDouble();
}

/// A quantity as a table cell shows it: two decimals like every manufacturing
/// order table (`4.00`), and more only where the value really has them.
String formatTableQuantity(double value) {
  final cents = value * 100;
  return cents == cents.roundToDouble()
      ? value.toStringAsFixed(2)
      : formatQuantity(value);
}

/// Short label of a `mrp.bom.type` value for chips and cards.
///
/// The long labels ("Manufacture this product") belong to the form; a card
/// needs one word. `subcontract` is added by `mrp_subcontracting`.
String bomTypeLabel(String type) {
  switch (type) {
    case 'normal':
      return 'Manufacture';
    case 'phantom':
      return 'Kit';
    case 'subcontract':
      return 'Subcontracting';
    default:
      if (type.isEmpty) return '';
      final words = type.replaceAll('_', ' ');
      return words[0].toUpperCase() + words.substring(1);
  }
}

/// One row of the bill of materials list.
class BomItem extends Equatable {
  final int id;

  /// `code` — the internal reference.
  final String code;
  final int? productTemplateId;
  final String productName;

  /// The variant the BoM is limited to, empty when it covers every variant.
  final String variantName;
  final String type;
  final double quantity;
  final String uomName;
  final String companyName;
  final bool active;
  final int componentCount;
  final int operationCount;
  final int byproductCount;

  const BomItem({
    required this.id,
    this.code = '',
    this.productTemplateId,
    this.productName = '',
    this.variantName = '',
    this.type = 'normal',
    this.quantity = 1,
    this.uomName = '',
    this.companyName = '',
    this.active = true,
    this.componentCount = 0,
    this.operationCount = 0,
    this.byproductCount = 0,
  });

  factory BomItem.fromJson(Map<String, dynamic> json) {
    final type = odooText(json['type']);
    return BomItem(
      id: odooInt(json['id']),
      code: odooText(json['code']),
      productTemplateId: many2oneId(json['product_tmpl_id']),
      productName: many2oneName(json['product_tmpl_id']),
      variantName: many2oneName(json['product_id']),
      type: type.isEmpty ? 'normal' : type,
      quantity: odooNumber(json['product_qty']),
      uomName: many2oneName(uomValue(json)),
      companyName: many2oneName(json['company_id']),
      active: json['active'] != false,
      componentCount: _count(json['bom_line_ids']),
      operationCount: _count(json['operation_ids']),
      byproductCount: _count(json['byproduct_ids']),
    );
  }

  static int _count(dynamic ids) => ids is List ? ids.length : 0;

  /// What a card calls this BoM: the product, which is what Odoo's own list
  /// shows (`_rec_name = product_tmpl_id`).
  String get title => productName.isEmpty ? 'Bill of Materials' : productName;

  @override
  List<Object?> get props => [
    id,
    code,
    productTemplateId,
    productName,
    variantName,
    type,
    quantity,
    uomName,
    companyName,
    active,
    componentCount,
    operationCount,
    byproductCount,
  ];
}

/// A component line of a bill of materials (`mrp.bom.line`).
///
/// [id] is null for a line that has not been saved yet.
class BomComponent extends Equatable {
  final int? id;
  final int productId;
  final String productName;

  /// The product's own template — what a component must not be, or the BoM
  /// would consume the very thing it makes. Only known for a line picked in
  /// this session; a saved line is checked by the server.
  final int? productTemplateId;
  final double quantity;
  final int? uomId;
  final String uomName;
  final int sequence;

  /// `operation_id` — where the component is consumed, null when anywhere.
  final int? operationId;
  final String operationName;

  /// Whether the component is itself made from a bill of materials
  /// (`child_bom_id`), which Odoo calls a sub-assembly.
  final bool hasSubBom;

  /// `manual_consumption` (Odoo 17 and 18): the component is consumed by hand
  /// on the work order instead of automatically.
  final bool manualConsumption;

  /// `bom_product_template_attribute_value_ids` — the variants of the finished
  /// product the component applies to; empty when it applies to all.
  final List<int> attributeValueIds;

  const BomComponent({
    this.id,
    required this.productId,
    required this.productName,
    this.productTemplateId,
    this.quantity = 1,
    this.uomId,
    this.uomName = '',
    this.sequence = 1,
    this.operationId,
    this.operationName = '',
    this.hasSubBom = false,
    this.manualConsumption = false,
    this.attributeValueIds = const [],
  });

  factory BomComponent.fromJson(Map<String, dynamic> json) {
    return BomComponent(
      id: odooId(json['id']),
      productId: many2oneId(json['product_id']) ?? 0,
      productName: many2oneName(json['product_id']),
      productTemplateId: many2oneId(json['product_tmpl_id']),
      quantity: odooNumber(json['product_qty']),
      uomId: many2oneId(uomValue(json)),
      uomName: many2oneName(uomValue(json)),
      sequence: odooInt(json['sequence']),
      operationId: many2oneId(json['operation_id']),
      operationName: many2oneName(json['operation_id']),
      hasSubBom: many2oneId(json['child_bom_id']) != null,
      manualConsumption: json['manual_consumption'] == true,
      attributeValueIds: odooIds(
        json['bom_product_template_attribute_value_ids'],
      ),
    );
  }

  /// A copy with the given values. [operation] replaces the operation — pass
  /// `(id: null, name: '')` to take it away; a null [operation] means unchanged.
  BomComponent copyWith({
    int? productId,
    String? productName,
    int? productTemplateId,
    double? quantity,
    int? uomId,
    String? uomName,
    ({int? id, String name})? operation,
    bool? manualConsumption,
    List<int>? attributeValueIds,
  }) {
    return BomComponent(
      id: id,
      productId: productId ?? this.productId,
      productName: productName ?? this.productName,
      productTemplateId: productTemplateId ?? this.productTemplateId,
      quantity: quantity ?? this.quantity,
      uomId: uomId ?? this.uomId,
      uomName: uomName ?? this.uomName,
      sequence: sequence,
      operationId: operation == null ? operationId : operation.id,
      operationName: operation == null ? operationName : operation.name,
      hasSubBom: hasSubBom,
      manualConsumption: manualConsumption ?? this.manualConsumption,
      attributeValueIds: attributeValueIds ?? this.attributeValueIds,
    );
  }

  @override
  List<Object?> get props => [
    id,
    productId,
    productName,
    productTemplateId,
    quantity,
    uomId,
    uomName,
    sequence,
    operationId,
    operationName,
    hasSubBom,
    manualConsumption,
    attributeValueIds,
  ];
}

/// A by-product of a bill of materials (`mrp.bom.byproduct`).
class BomByproduct extends Equatable {
  final int? id;
  final int productId;
  final String productName;
  final int? productTemplateId;
  final double quantity;
  final int? uomId;
  final String uomName;

  /// `cost_share` — the percentage of the production cost this by-product
  /// takes. All of a BoM's by-products together may not exceed 100.
  final double costShare;
  final int sequence;

  /// `operation_id` — the operation the by-product comes out of, null when
  /// any.
  final int? operationId;
  final String operationName;

  /// `bom_product_template_attribute_value_ids` — the variants of the finished
  /// product it applies to; empty when it applies to all.
  final List<int> attributeValueIds;

  const BomByproduct({
    this.id,
    required this.productId,
    required this.productName,
    this.productTemplateId,
    this.quantity = 1,
    this.uomId,
    this.uomName = '',
    this.costShare = 0,
    this.sequence = 0,
    this.operationId,
    this.operationName = '',
    this.attributeValueIds = const [],
  });

  factory BomByproduct.fromJson(Map<String, dynamic> json) {
    return BomByproduct(
      id: odooId(json['id']),
      productId: many2oneId(json['product_id']) ?? 0,
      productName: many2oneName(json['product_id']),
      quantity: odooNumber(json['product_qty']),
      uomId: many2oneId(uomValue(json)),
      uomName: many2oneName(uomValue(json)),
      costShare: odooNumber(json['cost_share']),
      sequence: odooInt(json['sequence']),
      operationId: many2oneId(json['operation_id']),
      operationName: many2oneName(json['operation_id']),
      attributeValueIds: odooIds(
        json['bom_product_template_attribute_value_ids'],
      ),
    );
  }

  /// A copy with the given values. [operation] replaces the operation — pass
  /// `(id: null, name: '')` to take it away; a null [operation] means unchanged.
  BomByproduct copyWith({
    int? productId,
    String? productName,
    int? productTemplateId,
    double? quantity,
    int? uomId,
    String? uomName,
    double? costShare,
    ({int? id, String name})? operation,
    List<int>? attributeValueIds,
  }) {
    return BomByproduct(
      id: id,
      productId: productId ?? this.productId,
      productName: productName ?? this.productName,
      productTemplateId: productTemplateId ?? this.productTemplateId,
      quantity: quantity ?? this.quantity,
      uomId: uomId ?? this.uomId,
      uomName: uomName ?? this.uomName,
      costShare: costShare ?? this.costShare,
      sequence: sequence,
      operationId: operation == null ? operationId : operation.id,
      operationName: operation == null ? operationName : operation.name,
      attributeValueIds: attributeValueIds ?? this.attributeValueIds,
    );
  }

  @override
  List<Object?> get props => [
    id,
    productId,
    productName,
    productTemplateId,
    quantity,
    uomId,
    uomName,
    costShare,
    sequence,
    operationId,
    operationName,
    attributeValueIds,
  ];
}

/// An operation of a bill of materials (`mrp.routing.workcenter`): a step done
/// at a work center, which becomes a work order on every manufacturing order.
class BomOperation extends Equatable {
  final int? id;
  final String name;
  final int workcenterId;
  final String workcenterName;

  /// `time_cycle_manual` — the duration, in minutes, when it is set by hand.
  final double durationMinutes;
  final int sequence;

  /// `time_mode` — `manual` (the duration is set by hand) or `auto` (computed
  /// from the last [timeModeBatch] work orders).
  final String timeMode;

  /// `time_mode_batch` — how many finished work orders the computed duration
  /// is based on.
  final int timeModeBatch;

  /// `cost_mode` (Odoo 19+): `actual` or `estimated`; null when the server has
  /// none.
  final String? costMode;

  /// `blocked_by_operation_ids` — the operations that must be done first.
  final List<int> blockedByIds;

  /// `bom_product_template_attribute_value_ids` — the variants it applies to;
  /// empty when it applies to all.
  final List<int> attributeValueIds;

  /// `worksheet_type` (Odoo 17 and 18): `pdf`, `google_slide` or `text`; null
  /// when the server has no worksheets.
  final String? worksheetType;

  /// The worksheet's text (`note`) and Google Slide link
  /// (`worksheet_google_slide`).
  final String worksheetNote;
  final String worksheetSlide;

  /// A PDF picked in this session, base64, to upload as the worksheet; null
  /// when none was picked (the saved one, if any, is left alone).
  final String? worksheetPdf;
  final String worksheetPdfName;

  const BomOperation({
    this.id,
    required this.name,
    required this.workcenterId,
    required this.workcenterName,
    this.durationMinutes = 60,
    this.sequence = 100,
    this.timeMode = 'manual',
    this.timeModeBatch = 10,
    this.costMode,
    this.blockedByIds = const [],
    this.attributeValueIds = const [],
    this.worksheetType,
    this.worksheetNote = '',
    this.worksheetSlide = '',
    this.worksheetPdf,
    this.worksheetPdfName = '',
  });

  factory BomOperation.fromJson(Map<String, dynamic> json) {
    return BomOperation(
      id: odooId(json['id']),
      name: odooText(json['name']),
      workcenterId: many2oneId(json['workcenter_id']) ?? 0,
      workcenterName: many2oneName(json['workcenter_id']),
      durationMinutes: odooNumber(json['time_cycle_manual']),
      sequence: odooInt(json['sequence']),
      timeMode: odooText(json['time_mode']).isEmpty
          ? 'manual'
          : odooText(json['time_mode']),
      timeModeBatch: json['time_mode_batch'] == null
          ? 10
          : odooInt(json['time_mode_batch']),
      costMode: odooText(json['cost_mode']).isEmpty
          ? null
          : odooText(json['cost_mode']),
      blockedByIds: odooIds(json['blocked_by_operation_ids']),
      attributeValueIds: odooIds(
        json['bom_product_template_attribute_value_ids'],
      ),
      worksheetType: odooText(json['worksheet_type']).isEmpty
          ? null
          : odooText(json['worksheet_type']),
      worksheetNote: odooText(json['note']),
      worksheetSlide: odooText(json['worksheet_google_slide']),
    );
  }

  /// A copy with the given values. The worksheet PDF is replaced through
  /// [pdf] (`(data: base64, name: file name)`); `null` keeps what it was.
  BomOperation copyWith({
    String? name,
    int? workcenterId,
    String? workcenterName,
    double? durationMinutes,
    String? timeMode,
    int? timeModeBatch,
    String? costMode,
    List<int>? blockedByIds,
    List<int>? attributeValueIds,
    String? worksheetType,
    String? worksheetNote,
    String? worksheetSlide,
    ({String data, String name})? pdf,
  }) {
    return BomOperation(
      id: id,
      name: name ?? this.name,
      workcenterId: workcenterId ?? this.workcenterId,
      workcenterName: workcenterName ?? this.workcenterName,
      durationMinutes: durationMinutes ?? this.durationMinutes,
      sequence: sequence,
      timeMode: timeMode ?? this.timeMode,
      timeModeBatch: timeModeBatch ?? this.timeModeBatch,
      costMode: costMode ?? this.costMode,
      blockedByIds: blockedByIds ?? this.blockedByIds,
      attributeValueIds: attributeValueIds ?? this.attributeValueIds,
      worksheetType: worksheetType ?? this.worksheetType,
      worksheetNote: worksheetNote ?? this.worksheetNote,
      worksheetSlide: worksheetSlide ?? this.worksheetSlide,
      worksheetPdf: pdf == null ? worksheetPdf : pdf.data,
      worksheetPdfName: pdf == null ? worksheetPdfName : pdf.name,
    );
  }

  @override
  List<Object?> get props => [
    id,
    name,
    workcenterId,
    workcenterName,
    durationMinutes,
    sequence,
    timeMode,
    timeModeBatch,
    costMode,
    blockedByIds,
    attributeValueIds,
    worksheetType,
    worksheetNote,
    worksheetSlide,
    worksheetPdf,
    worksheetPdfName,
  ];
}

/// A whole bill of materials, as the detail screen shows it and the form edits
/// it.
///
/// The header fields mirror `mrp.bom`; [consumption] and the like are null on
/// a server that does not have the field (see `BomSchema`).
class BomDetail extends Equatable {
  final int id;
  final String code;
  final bool active;
  final String type;
  final int productTemplateId;
  final String productName;
  final int? variantId;
  final String variantName;
  final double quantity;
  final int? uomId;
  final String uomName;
  final int? companyId;
  final String companyName;

  /// `ready_to_produce` — when manufacturing may start.
  final String readiness;

  /// `consumption` — Odoo 17-19 only, null when the server does not have it.
  final String? consumption;

  /// `produce_delay` — manufacturing lead time, in days.
  final int produceDelay;

  /// `days_to_prepare_mo`.
  final int daysToPrepare;
  final int? pickingTypeId;
  final String pickingTypeName;

  /// `allow_operation_dependencies` — the operations have their own order
  /// instead of running one after the other.
  final bool allowOperationDependencies;

  /// `enable_batch_size` / `batch_size` (Odoo 19+): automatically created
  /// manufacturing orders are of this size.
  final bool enableBatchSize;
  final double batchSize;

  /// `continuous` (Odoo 20): producing on a work order unblocks the next one.
  final bool continuous;

  /// `note` (Odoo 20), as plain text.
  final String note;
  final List<BomComponent> components;
  final List<BomByproduct> byproducts;
  final List<BomOperation> operations;

  const BomDetail({
    required this.id,
    this.code = '',
    this.active = true,
    this.type = 'normal',
    required this.productTemplateId,
    required this.productName,
    this.variantId,
    this.variantName = '',
    this.quantity = 1,
    this.uomId,
    this.uomName = '',
    this.companyId,
    this.companyName = '',
    this.readiness = 'all_available',
    this.consumption,
    this.produceDelay = 0,
    this.daysToPrepare = 0,
    this.pickingTypeId,
    this.pickingTypeName = '',
    this.allowOperationDependencies = false,
    this.enableBatchSize = false,
    this.batchSize = 1,
    this.continuous = false,
    this.note = '',
    this.components = const [],
    this.byproducts = const [],
    this.operations = const [],
  });

  factory BomDetail.fromJson(
    Map<String, dynamic> json, {
    List<BomComponent> components = const [],
    List<BomByproduct> byproducts = const [],
    List<BomOperation> operations = const [],
  }) {
    final consumption = json['consumption'];
    final type = odooText(json['type']);
    final readiness = odooText(json['ready_to_produce']);
    return BomDetail(
      id: odooInt(json['id']),
      code: odooText(json['code']),
      active: json['active'] != false,
      type: type.isEmpty ? 'normal' : type,
      productTemplateId: many2oneId(json['product_tmpl_id']) ?? 0,
      productName: many2oneName(json['product_tmpl_id']),
      variantId: many2oneId(json['product_id']),
      variantName: many2oneName(json['product_id']),
      quantity: odooNumber(json['product_qty']),
      uomId: many2oneId(uomValue(json)),
      uomName: many2oneName(uomValue(json)),
      companyId: many2oneId(json['company_id']),
      companyName: many2oneName(json['company_id']),
      readiness: readiness.isEmpty ? 'all_available' : readiness,
      consumption: consumption is String ? consumption : null,
      produceDelay: odooInt(json['produce_delay']),
      daysToPrepare: odooInt(json['days_to_prepare_mo']),
      pickingTypeId: many2oneId(json['picking_type_id']),
      pickingTypeName: many2oneName(json['picking_type_id']),
      allowOperationDependencies: json['allow_operation_dependencies'] == true,
      enableBatchSize: json['enable_batch_size'] == true,
      batchSize: json['batch_size'] == null
          ? 1
          : odooNumber(json['batch_size']),
      continuous: json['continuous'] == true,
      note: htmlToPlainText(json['note']),
      components: components,
      byproducts: byproducts,
      operations: operations,
    );
  }

  /// A kit is not produced; it is only exploded into its components, so Odoo
  /// hides the by-products and the production settings for it.
  bool get isKit => type == 'phantom';

  /// The title of the screen: the product, with the reference when there is
  /// one (`[code] Product`, as Odoo's `display_name`).
  String get title {
    final name = productName.isEmpty ? 'Bill of Materials' : productName;
    return code.isEmpty ? name : '[$code] $name';
  }

  @override
  List<Object?> get props => [
    id,
    code,
    active,
    type,
    productTemplateId,
    productName,
    variantId,
    variantName,
    quantity,
    uomId,
    uomName,
    companyId,
    companyName,
    readiness,
    consumption,
    produceDelay,
    daysToPrepare,
    pickingTypeId,
    pickingTypeName,
    allowOperationDependencies,
    enableBatchSize,
    batchSize,
    continuous,
    note,
    components,
    byproducts,
    operations,
  ];
}

/// A page of the bill of materials list with the total behind it.
class BomPage {
  final List<BomItem> items;

  /// How many records the filters match — or, for a grouped list, how many
  /// groups, which is what Odoo's pager counts then.
  final int total;

  const BomPage(this.items, this.total);
}

/// A product offered by a picker: a record found by a server search.
class BomProductOption extends Equatable {
  final int id;
  final String name;

  /// The product's template — itself, for a template result.
  final int? templateId;

  /// The product's own unit of measure, what a new row is created in.
  final int? uomId;
  final String uomName;

  const BomProductOption({
    required this.id,
    required this.name,
    this.templateId,
    this.uomId,
    this.uomName = '',
  });

  factory BomProductOption.fromJson(
    Map<String, dynamic> json, {
    bool isTemplate = false,
  }) {
    final name = odooText(json['display_name']);
    final id = odooInt(json['id']);
    return BomProductOption(
      id: id,
      name: name.isEmpty ? odooText(json['name']) : name,
      templateId: isTemplate ? id : many2oneId(json['product_tmpl_id']),
      uomId: many2oneId(json['uom_id']),
      uomName: many2oneName(json['uom_id']),
    );
  }

  @override
  List<Object?> get props => [id, name, templateId, uomId, uomName];
}

/// A plain `{id, name}` choice: a unit of measure, a work center, a company…
class BomChoice extends Equatable {
  final int id;
  final String name;

  /// A fact shown beside the name, where the choice has one: a unit's size
  /// next to the product's own (`6 Units`).
  final String detail;

  const BomChoice(this.id, this.name, {this.detail = ''});

  @override
  List<Object?> get props => [id, name, detail];
}
