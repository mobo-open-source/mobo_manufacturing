import 'package:flutter/foundation.dart';

import '../../shared/utils/odoo_html.dart';
import '../model/bom_models.dart';
import 'bom_schema.dart';

/// The parts of the form a validation message belongs to.
enum BomFormField {
  product,
  quantity,
  batchSize,
  components,
  byproducts,
  operations,
}

/// Whether Odoo shows the Operations tab for a BoM of [type]
/// (`invisible="type not in ('normal', 'phantom')"`).
bool bomShowsOperations(String type) => type == 'normal' || type == 'phantom';

/// Whether Odoo shows the By-products tab for a BoM of [type]
/// (`invisible="type != 'normal'"`) — a kit is only exploded, never produced.
bool bomShowsByproducts(String type) => type == 'normal';

/// Whether Odoo shows the batch size and continuous production for a BoM of
/// [type] (`invisible="type != 'normal'"`).
bool bomShowsBatch(String type) => type == 'normal';

/// Whether Odoo shows the production settings (readiness, lead time…) for a
/// BoM of [type] (`invisible="type == 'phantom'"`).
bool bomShowsProduction(String type) => type != 'phantom';

/// A bill of materials as it is being edited: what the create and edit form
/// holds until it is saved.
///
/// Mutable on purpose — the form changes one field at a time — so it is
/// compared with [sameAs] instead of `==`.
class BomDraft {
  int? productTemplateId;
  String productName;
  int? variantId;
  String variantName;
  double quantity;
  int? uomId;
  String uomName;
  String code;
  String type;
  int? companyId;
  String readiness;
  String? consumption;
  int produceDelay;
  int daysToPrepare;
  int? pickingTypeId;
  String pickingTypeName;
  bool allowOperationDependencies;
  bool enableBatchSize;
  double batchSize;
  bool continuous;
  String note;
  List<BomComponent> components;
  List<BomByproduct> byproducts;
  List<BomOperation> operations;

  BomDraft({
    this.productTemplateId,
    this.productName = '',
    this.variantId,
    this.variantName = '',
    this.quantity = 1,
    this.uomId,
    this.uomName = '',
    this.code = '',
    this.type = 'normal',
    this.companyId,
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
    List<BomComponent>? components,
    List<BomByproduct>? byproducts,
    List<BomOperation>? operations,
  }) : components = components ?? [],
       byproducts = byproducts ?? [],
       operations = operations ?? [];

  /// A kit is exploded into its components instead of being produced.
  bool get isKit => type == 'phantom';

  /// Takes the operation at [index] out, and every reference to it: another
  /// operation that waited for it no longer does, and a component or by-product
  /// that belonged to it belongs to none (Odoo would refuse the save).
  void removeOperationAt(int index) {
    final removed = operations.removeAt(index);
    final id = removed.id;
    if (id == null) return;

    for (var i = 0; i < operations.length; i++) {
      final operation = operations[i];
      if (operation.blockedByIds.contains(id)) {
        operations[i] = operation.copyWith(
          blockedByIds: [
            for (final other in operation.blockedByIds)
              if (other != id) other,
          ],
        );
      }
    }
    for (var i = 0; i < components.length; i++) {
      if (components[i].operationId == id) {
        components[i] = components[i].copyWith(operation: (id: null, name: ''));
      }
    }
    for (var i = 0; i < byproducts.length; i++) {
      if (byproducts[i].operationId == id) {
        byproducts[i] = byproducts[i].copyWith(operation: (id: null, name: ''));
      }
    }
  }

  /// The draft of an existing bill of materials, to edit it.
  factory BomDraft.fromDetail(BomDetail detail) {
    return BomDraft(
      productTemplateId: detail.productTemplateId,
      productName: detail.productName,
      variantId: detail.variantId,
      variantName: detail.variantName,
      quantity: detail.quantity,
      uomId: detail.uomId,
      uomName: detail.uomName,
      code: detail.code,
      type: detail.type,
      companyId: detail.companyId,
      readiness: detail.readiness,
      consumption: detail.consumption,
      produceDelay: detail.produceDelay,
      daysToPrepare: detail.daysToPrepare,
      pickingTypeId: detail.pickingTypeId,
      pickingTypeName: detail.pickingTypeName,
      allowOperationDependencies: detail.allowOperationDependencies,
      enableBatchSize: detail.enableBatchSize,
      batchSize: detail.batchSize,
      continuous: detail.continuous,
      note: detail.note,
      components: List.of(detail.components),
      byproducts: List.of(detail.byproducts),
      operations: List.of(detail.operations),
    );
  }

  /// An independent copy: the lists are copied, their (immutable) rows are not.
  BomDraft clone() => BomDraft(
    productTemplateId: productTemplateId,
    productName: productName,
    variantId: variantId,
    variantName: variantName,
    quantity: quantity,
    uomId: uomId,
    uomName: uomName,
    code: code,
    type: type,
    companyId: companyId,
    readiness: readiness,
    consumption: consumption,
    produceDelay: produceDelay,
    daysToPrepare: daysToPrepare,
    pickingTypeId: pickingTypeId,
    pickingTypeName: pickingTypeName,
    allowOperationDependencies: allowOperationDependencies,
    enableBatchSize: enableBatchSize,
    batchSize: batchSize,
    continuous: continuous,
    note: note,
    components: List.of(components),
    byproducts: List.of(byproducts),
    operations: List.of(operations),
  );

  /// Whether [other] holds exactly the same values.
  bool sameAs(BomDraft other) =>
      productTemplateId == other.productTemplateId &&
      variantId == other.variantId &&
      quantity == other.quantity &&
      uomId == other.uomId &&
      code.trim() == other.code.trim() &&
      type == other.type &&
      companyId == other.companyId &&
      readiness == other.readiness &&
      consumption == other.consumption &&
      produceDelay == other.produceDelay &&
      daysToPrepare == other.daysToPrepare &&
      pickingTypeId == other.pickingTypeId &&
      allowOperationDependencies == other.allowOperationDependencies &&
      enableBatchSize == other.enableBatchSize &&
      batchSize == other.batchSize &&
      continuous == other.continuous &&
      note.trim() == other.note.trim() &&
      listEquals(components, other.components) &&
      listEquals(byproducts, other.byproducts) &&
      listEquals(operations, other.operations);
}

/// Builds what the form sends to Odoo, and checks it first.
///
/// Everything here is a pure function of the draft and the [BomSchema], so the
/// four Odoo versions can be tested without a server.
class BomPayload {
  const BomPayload._();

  /// What is wrong with [draft], by the part of the form it belongs to — empty
  /// when it can be saved.
  ///
  /// The wording is Odoo's own where it has a message for the same mistake, so
  /// the same thing reads the same wherever it is caught.
  static Map<BomFormField, String> validate(BomDraft draft) {
    final problems = <BomFormField, String>{};

    if (draft.productTemplateId == null) {
      problems[BomFormField.product] = 'Please select the product to make.';
    }

    // `qty_positive`: check (product_qty > 0).
    if (draft.quantity <= 0) {
      problems[BomFormField.quantity] =
          'The quantity to produce must be positive!';
    }

    // A component that is the product itself would consume what it makes;
    // Odoo's `_check_bom_cycle` rejects it on save.
    final template = draft.productTemplateId;
    for (final component in draft.components) {
      if (component.quantity < 0) {
        problems[BomFormField.components] =
            'Component quantities must be zero or more.';
        break;
      }
      if (template != null && component.productTemplateId == template) {
        problems[BomFormField.components] =
            '${component.productName} cannot be a component of its own '
            'bill of materials.';
        break;
      }
    }

    if (bomShowsByproducts(draft.type)) {
      var totalShare = 0.0;
      for (final byproduct in draft.byproducts) {
        if (template != null && byproduct.productTemplateId == template) {
          problems[BomFormField.byproducts] =
              'By-product ${byproduct.productName} should not be the same '
              'as the BoM product.';
          break;
        }
        if (byproduct.costShare < 0) {
          problems[BomFormField.byproducts] =
              'By-products cost shares must be positive.';
          break;
        }
        totalShare += byproduct.costShare;
      }
      if (!problems.containsKey(BomFormField.byproducts) && totalShare > 100) {
        problems[BomFormField.byproducts] =
            "The total cost share for a BoM's by-products cannot exceed 100.";
      }
    }

    // `_check_valid_batch_size`.
    if (draft.enableBatchSize &&
        bomShowsBatch(draft.type) &&
        draft.batchSize <= 0) {
      problems[BomFormField.batchSize] = 'The batch size must be positive!';
    }

    if (bomShowsOperations(draft.type)) {
      for (final operation in draft.operations) {
        if (operation.name.trim().isEmpty || operation.workcenterId <= 0) {
          problems[BomFormField.operations] =
              'Every operation needs a name and a work center.';
          break;
        }
      }
    }

    return problems;
  }

  /// The values of `mrp.bom.create` for [draft].
  static Map<String, dynamic> create(BomDraft draft, BomSchema schema) {
    final values = <String, dynamic>{
      'product_tmpl_id': draft.productTemplateId,
      if (draft.variantId != null) 'product_id': draft.variantId,
      'product_qty': draft.quantity,
      if (draft.uomId != null) schema.bomUom: draft.uomId,
      if (draft.code.trim().isNotEmpty) 'code': draft.code.trim(),
      'type': draft.type,
      // Always sent: leaving it out means "the current company", and a bill of
      // materials that is meant to be visible to all companies has to say so.
      'company_id': draft.companyId ?? false,
      ..._production(draft, schema),
      ..._extras(draft, schema),
    };

    final variantFree = draft.variantId == null;
    final lines = _lineCommands(
      const [],
      draft.components,
      schema,
      variantFree: variantFree,
    );
    if (lines.isNotEmpty) values['bom_line_ids'] = lines;

    if (bomShowsByproducts(draft.type)) {
      final byproducts = _byproductCommands(
        const [],
        draft.byproducts,
        schema,
        variantFree: variantFree,
      );
      if (byproducts.isNotEmpty) values['byproduct_ids'] = byproducts;
    }

    if (bomShowsOperations(draft.type)) {
      final operations = _operationCommands(
        const [],
        draft.operations,
        schema,
        variantFree: variantFree,
      );
      if (operations.isNotEmpty) values['operation_ids'] = operations;
    }

    return values;
  }

  /// The values of `mrp.bom.write` that turn [original] into [edited] — only
  /// what changed, so saving never overwrites a field the user did not touch
  /// (or that another user changed meanwhile). Empty when nothing changed.
  static Map<String, dynamic> update(
    BomDetail original,
    BomDraft edited,
    BomSchema schema,
  ) {
    final values = <String, dynamic>{};

    if (edited.productTemplateId != original.productTemplateId) {
      values['product_tmpl_id'] = edited.productTemplateId;
    }
    if (edited.variantId != original.variantId) {
      values['product_id'] = edited.variantId ?? false;
    }
    if (edited.quantity != original.quantity) {
      values['product_qty'] = edited.quantity;
    }
    if (edited.uomId != original.uomId && edited.uomId != null) {
      values[schema.bomUom] = edited.uomId;
    }
    if (edited.code.trim() != original.code.trim()) {
      values['code'] = edited.code.trim().isEmpty ? false : edited.code.trim();
    }
    if (edited.type != original.type) values['type'] = edited.type;
    if (edited.companyId != original.companyId) {
      values['company_id'] = edited.companyId ?? false;
    }

    if (bomShowsProduction(edited.type)) {
      if (edited.readiness != original.readiness) {
        values['ready_to_produce'] = edited.readiness;
      }
      if (schema.hasConsumption &&
          edited.consumption != null &&
          edited.consumption != original.consumption) {
        values['consumption'] = edited.consumption;
      }
      if (edited.produceDelay != original.produceDelay) {
        values['produce_delay'] = edited.produceDelay;
      }
      if (edited.daysToPrepare != original.daysToPrepare) {
        values['days_to_prepare_mo'] = edited.daysToPrepare;
      }
      if (edited.pickingTypeId != original.pickingTypeId) {
        values['picking_type_id'] = edited.pickingTypeId ?? false;
      }
    }

    values.addAll(_extraChanges(original, edited, schema));

    final variantFree = edited.variantId == null;
    final lines = _lineCommands(
      original.components,
      edited.components,
      schema,
      variantFree: variantFree,
    );
    if (lines.isNotEmpty) values['bom_line_ids'] = lines;

    if (bomShowsByproducts(edited.type)) {
      final byproducts = _byproductCommands(
        original.byproducts,
        edited.byproducts,
        schema,
        variantFree: variantFree,
      );
      if (byproducts.isNotEmpty) values['byproduct_ids'] = byproducts;
    }

    if (bomShowsOperations(edited.type)) {
      final operations = _operationCommands(
        original.operations,
        edited.operations,
        schema,
        variantFree: variantFree,
      );
      if (operations.isNotEmpty) values['operation_ids'] = operations;
    }

    return values;
  }

  /// The settings of a new bill of materials beyond the production ones: the
  /// operation dependencies, batch size, continuous production and notes — each
  /// only where the server has the field, and only when it is switched on (an
  /// unset field is already its default).
  static Map<String, dynamic> _extras(BomDraft d, BomSchema schema) => {
    if (schema.hasOperationDependencies && d.allowOperationDependencies)
      'allow_operation_dependencies': true,
    if (schema.hasBatchSize && bomShowsBatch(d.type) && d.enableBatchSize) ...{
      'enable_batch_size': true,
      'batch_size': d.batchSize,
    },
    if (schema.hasContinuous && bomShowsBatch(d.type) && d.continuous)
      'continuous': true,
    if (schema.hasNote && d.note.trim().isNotEmpty)
      'note': plainTextToHtml(d.note),
  };

  /// What changed in the settings [_extras] covers.
  static Map<String, dynamic> _extraChanges(
    BomDetail original,
    BomDraft edited,
    BomSchema schema,
  ) {
    final values = <String, dynamic>{};

    if (schema.hasOperationDependencies &&
        edited.allowOperationDependencies !=
            original.allowOperationDependencies) {
      values['allow_operation_dependencies'] =
          edited.allowOperationDependencies;
    }
    if (schema.hasBatchSize && bomShowsBatch(edited.type)) {
      if (edited.enableBatchSize != original.enableBatchSize) {
        values['enable_batch_size'] = edited.enableBatchSize;
      }
      if (edited.enableBatchSize && edited.batchSize != original.batchSize) {
        values['batch_size'] = edited.batchSize;
      }
    }
    if (schema.hasContinuous &&
        bomShowsBatch(edited.type) &&
        edited.continuous != original.continuous) {
      values['continuous'] = edited.continuous;
    }
    if (schema.hasNote && edited.note.trim() != original.note.trim()) {
      values['note'] = plainTextToHtml(edited.note);
    }
    return values;
  }

  /// The settings of a bill of materials that is produced.
  static Map<String, dynamic> _production(BomDraft d, BomSchema schema) {
    if (!bomShowsProduction(d.type)) return const {};
    return {
      'ready_to_produce': d.readiness,
      if (schema.hasConsumption && d.consumption != null)
        'consumption': d.consumption,
      'produce_delay': d.produceDelay,
      'days_to_prepare_mo': d.daysToPrepare,
      if (d.pickingTypeId != null) 'picking_type_id': d.pickingTypeId,
    };
  }

  /// `[6, 0, ids]` — Odoo's command to set a many2many to exactly [ids].
  static List<dynamic> _setIds(List<int> ids) => [6, 0, ids];

  /// [ids] as a set, for comparing two choices regardless of their order.
  static Set<int> _asSet(List<int> ids) => ids.toSet();

  static bool _sameIds(List<int> a, List<int> b) {
    final left = _asSet(a);
    final right = _asSet(b);
    return left.length == right.length && left.containsAll(right);
  }

  /// The variants a row applies to as they are sent: none when the bill of
  /// materials is itself for one variant (Odoo refuses both together).
  static List<int> _variants(List<int> ids, bool variantFree) =>
      variantFree ? ids : const [];

  static List<List<dynamic>> _lineCommands(
    List<BomComponent> before,
    List<BomComponent> after,
    BomSchema schema, {
    required bool variantFree,
  }) {
    return _diff<BomComponent>(
      before: before,
      after: after,
      idOf: (line) => line.id,
      sequenceOf: (line) => line.sequence,
      step: 1,
      create: (line, sequence) => {
        'product_id': line.productId,
        'product_qty': line.quantity,
        if (line.uomId != null) schema.lineUom: line.uomId,
        'sequence': sequence,
        if (schema.lineHasOperation && line.operationId != null)
          'operation_id': line.operationId,
        if (schema.hasManualConsumption && line.manualConsumption)
          'manual_consumption': true,
        if (schema.lineHasVariants &&
            _variants(line.attributeValueIds, variantFree).isNotEmpty)
          'bom_product_template_attribute_value_ids': [
            _setIds(_variants(line.attributeValueIds, variantFree)),
          ],
      },
      changes: (was, now) => {
        if (was.productId != now.productId) 'product_id': now.productId,
        if (was.quantity != now.quantity) 'product_qty': now.quantity,
        // A new product brings its own unit, which the row was already given
        // when it was picked; the unit is sent whenever either changed.
        if ((was.uomId != now.uomId || was.productId != now.productId) &&
            now.uomId != null)
          schema.lineUom: now.uomId,
        if (schema.lineHasOperation && was.operationId != now.operationId)
          'operation_id': now.operationId ?? false,
        if (schema.hasManualConsumption &&
            was.manualConsumption != now.manualConsumption)
          'manual_consumption': now.manualConsumption,
        if (schema.lineHasVariants &&
            !_sameIds(
              was.attributeValueIds,
              _variants(now.attributeValueIds, variantFree),
            ))
          'bom_product_template_attribute_value_ids': [
            _setIds(_variants(now.attributeValueIds, variantFree)),
          ],
      },
    );
  }

  static List<List<dynamic>> _byproductCommands(
    List<BomByproduct> before,
    List<BomByproduct> after,
    BomSchema schema, {
    required bool variantFree,
  }) {
    return _diff<BomByproduct>(
      before: before,
      after: after,
      idOf: (line) => line.id,
      sequenceOf: (line) => line.sequence,
      step: 1,
      create: (line, sequence) => {
        'product_id': line.productId,
        'product_qty': line.quantity,
        if (line.uomId != null) schema.byproductUom: line.uomId,
        'cost_share': line.costShare,
        'sequence': sequence,
        if (schema.byproductHasOperation && line.operationId != null)
          'operation_id': line.operationId,
        if (schema.byproductHasVariants &&
            _variants(line.attributeValueIds, variantFree).isNotEmpty)
          'bom_product_template_attribute_value_ids': [
            _setIds(_variants(line.attributeValueIds, variantFree)),
          ],
      },
      changes: (was, now) => {
        if (was.productId != now.productId) 'product_id': now.productId,
        if (was.quantity != now.quantity) 'product_qty': now.quantity,
        if ((was.uomId != now.uomId || was.productId != now.productId) &&
            now.uomId != null)
          schema.byproductUom: now.uomId,
        if (was.costShare != now.costShare) 'cost_share': now.costShare,
        if (schema.byproductHasOperation && was.operationId != now.operationId)
          'operation_id': now.operationId ?? false,
        if (schema.byproductHasVariants &&
            !_sameIds(
              was.attributeValueIds,
              _variants(now.attributeValueIds, variantFree),
            ))
          'bom_product_template_attribute_value_ids': [
            _setIds(_variants(now.attributeValueIds, variantFree)),
          ],
      },
    );
  }

  static List<List<dynamic>> _operationCommands(
    List<BomOperation> before,
    List<BomOperation> after,
    BomSchema schema, {
    required bool variantFree,
  }) {
    // Operations that still exist: an operation can only wait for one of
    // those, and a saved one that is being deleted cannot be waited for.
    final present = {
      for (final operation in after)
        if (operation.id case final id?) id,
    };
    List<int> blockedBy(BomOperation operation) => [
      for (final id in operation.blockedByIds)
        if (present.contains(id) && id != operation.id) id,
    ];

    return _diff<BomOperation>(
      before: before,
      after: after,
      idOf: (operation) => operation.id,
      sequenceOf: (operation) => operation.sequence,
      step: 10,
      create: (operation, sequence) => {
        'name': operation.name.trim(),
        'workcenter_id': operation.workcenterId,
        'time_mode': schema.hasTimeMode ? operation.timeMode : 'manual',
        if (schema.hasTimeMode && operation.timeMode == 'auto')
          'time_mode_batch': operation.timeModeBatch,
        'time_cycle_manual': operation.durationMinutes,
        'sequence': sequence,
        if (schema.hasCostMode && operation.costMode != null)
          'cost_mode': operation.costMode,
        if (schema.hasBlockedBy && blockedBy(operation).isNotEmpty)
          'blocked_by_operation_ids': [_setIds(blockedBy(operation))],
        if (schema.operationHasVariants &&
            _variants(operation.attributeValueIds, variantFree).isNotEmpty)
          'bom_product_template_attribute_value_ids': [
            _setIds(_variants(operation.attributeValueIds, variantFree)),
          ],
        ..._worksheet(operation, schema),
      },
      changes: (was, now) => {
        if (was.name.trim() != now.name.trim()) 'name': now.name.trim(),
        if (was.workcenterId != now.workcenterId)
          'workcenter_id': now.workcenterId,
        if (was.durationMinutes != now.durationMinutes)
          'time_cycle_manual': now.durationMinutes,
        if (schema.hasTimeMode && was.timeMode != now.timeMode)
          'time_mode': now.timeMode,
        if (schema.hasTimeMode &&
            now.timeMode == 'auto' &&
            was.timeModeBatch != now.timeModeBatch)
          'time_mode_batch': now.timeModeBatch,
        if (schema.hasCostMode &&
            now.costMode != null &&
            was.costMode != now.costMode)
          'cost_mode': now.costMode,
        if (schema.hasBlockedBy && !_sameIds(was.blockedByIds, blockedBy(now)))
          'blocked_by_operation_ids': [_setIds(blockedBy(now))],
        if (schema.operationHasVariants &&
            !_sameIds(
              was.attributeValueIds,
              _variants(now.attributeValueIds, variantFree),
            ))
          'bom_product_template_attribute_value_ids': [
            _setIds(_variants(now.attributeValueIds, variantFree)),
          ],
        ..._worksheetChanges(was, now, schema),
      },
    );
  }

  /// The worksheet of a new operation (Odoo 17 and 18): its kind, and only the
  /// content that kind uses.
  static Map<String, dynamic> _worksheet(
    BomOperation operation,
    BomSchema schema,
  ) {
    final type = operation.worksheetType;
    if (!schema.hasWorksheet || type == null) return const {};
    return {
      'worksheet_type': type,
      if (type == 'text' && operation.worksheetNote.trim().isNotEmpty)
        'note': plainTextToHtml(operation.worksheetNote),
      if (type == 'google_slide' && operation.worksheetSlide.trim().isNotEmpty)
        'worksheet_google_slide': operation.worksheetSlide.trim(),
      if (type == 'pdf' && operation.worksheetPdf != null)
        'worksheet': operation.worksheetPdf,
    };
  }

  /// What changed in the worksheet of a saved operation.
  static Map<String, dynamic> _worksheetChanges(
    BomOperation was,
    BomOperation now,
    BomSchema schema,
  ) {
    final type = now.worksheetType;
    if (!schema.hasWorksheet || type == null) return const {};
    return {
      if (was.worksheetType != type) 'worksheet_type': type,
      if (type == 'text' &&
          (was.worksheetType != type ||
              was.worksheetNote.trim() != now.worksheetNote.trim()))
        'note': plainTextToHtml(now.worksheetNote),
      if (type == 'google_slide' &&
          (was.worksheetType != type ||
              was.worksheetSlide.trim() != now.worksheetSlide.trim()))
        'worksheet_google_slide': now.worksheetSlide.trim(),
      if (type == 'pdf' &&
          now.worksheetPdf != null &&
          now.worksheetPdf != was.worksheetPdf)
        'worksheet': now.worksheetPdf,
    };
  }

  /// The one2many commands that turn [before] into [after]:
  /// `(0, 0, vals)` creates, `(1, id, vals)` updates, `(2, id, 0)` deletes.
  ///
  /// New rows get a sequence after every existing one, so they land at the end
  /// of the list even where the existing rows were reordered in Odoo's web
  /// client (a row's default sequence is a constant, which would put it first).
  static List<List<dynamic>> _diff<T extends Object>({
    required List<T> before,
    required List<T> after,
    required int? Function(T) idOf,
    required int Function(T) sequenceOf,
    required int step,
    required Map<String, dynamic> Function(T row, int sequence) create,
    required Map<String, dynamic> Function(T was, T now) changes,
  }) {
    final commands = <List<dynamic>>[];
    final existing = <int, T>{};
    for (final row in before) {
      final id = idOf(row);
      if (id != null) existing[id] = row;
    }

    var sequence = before.fold<int>(
      0,
      (highest, row) => sequenceOf(row) > highest ? sequenceOf(row) : highest,
    );

    final keptIds = <int>{};
    for (final row in after) {
      final id = idOf(row);
      final saved = id == null ? null : existing[id];
      if (id == null || saved == null) {
        sequence += step;
        commands.add([0, 0, create(row, sequence)]);
        continue;
      }
      keptIds.add(id);
      final delta = changes(saved, row);
      if (delta.isNotEmpty) commands.add([1, id, delta]);
    }

    for (final id in existing.keys) {
      if (!keptIds.contains(id)) commands.add([2, id, 0]);
    }
    return commands;
  }
}
