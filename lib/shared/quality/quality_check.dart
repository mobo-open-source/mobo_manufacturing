import '../utils/odoo_html.dart';

/// One quality check (`quality.check`) of a work order: a step Odoo's Shop
/// Floor walks the operator through — read an instruction, pass or fail a
/// test, take a measure or a picture, register the quantity produced.
///
/// Odoo will not finish a work order while one of them is still to do
/// ("You need to complete Quality Checks using the Shop Floor before marking
/// Work Order as Done"), except the kinds it validates by itself when the work
/// order is finished ([passesOnFinish]).
class QualityCheck {
  final int id;
  final String title;

  /// Odoo's technical name of the kind of check: `instructions`, `passfail`,
  /// `measure`, `picture`, `register_production`, `print_label`,
  /// `register_consumed_materials`, `register_byproducts`, `worksheet`,
  /// `spreadsheet`…
  final String testType;

  /// `none` (to do), `pass` or `fail`.
  final String state;

  /// The instruction, as plain text.
  final String note;

  final double measure;
  final double? toleranceMin;
  final double? toleranceMax;
  final String normUnit;

  /// What to do when the check fails, as plain text.
  final String failureMessage;

  final double qtyDone;

  /// The component a consumption check is about.
  final String componentName;

  /// How the produced product is tracked: `none`, `lot`, `serial`.
  final String productTracking;

  const QualityCheck({
    required this.id,
    required this.title,
    required this.testType,
    required this.state,
    this.note = '',
    this.measure = 0,
    this.toleranceMin,
    this.toleranceMax,
    this.normUnit = '',
    this.failureMessage = '',
    this.qtyDone = 0,
    this.componentName = '',
    this.productTracking = 'none',
  });

  factory QualityCheck.fromJson(Map<dynamic, dynamic> json) {
    String text(dynamic value) => value is String ? value : '';
    double? number(dynamic value) => value is num ? value.toDouble() : null;
    String name(dynamic value) =>
        value is List && value.length > 1 ? value[1].toString() : '';

    final testType = text(json['test_type']);
    final title = text(json['title']).trim();
    return QualityCheck(
      id: json['id'] as int,
      title: title.isNotEmpty
          ? title
          : name(json['point_id']).isNotEmpty
          ? name(json['point_id'])
          : typeLabelOf(testType),
      testType: testType,
      state: json['quality_state'] is String
          ? json['quality_state'] as String
          : 'none',
      note: htmlToPlainText(json['note']).trim(),
      measure: number(json['measure']) ?? 0,
      toleranceMin: number(json['tolerance_min']),
      toleranceMax: number(json['tolerance_max']),
      normUnit: text(json['norm_unit']),
      failureMessage: htmlToPlainText(json['failure_message']).trim(),
      qtyDone: number(json['qty_done']) ?? 0,
      componentName: name(json['component_id']),
      productTracking: json['product_tracking'] is String
          ? json['product_tracking'] as String
          : 'none',
    );
  }

  bool get isDone => state == 'pass' || state == 'fail';
  bool get isPassed => state == 'pass';
  bool get isFailed => state == 'fail';

  /// The kinds Odoo passes by itself when the work order is finished
  /// (`mrp.workorder.verify_quality_checks`): reading an instruction, and the
  /// consumption and by-product registrations, which follow the components.
  bool get passesOnFinish => const {
    'instructions',
    'register_consumed_materials',
    'register_byproducts',
  }.contains(testType);

  /// Whether this check stops the work order from being finished.
  bool get blocksFinish => !isDone && !passesOnFinish;

  /// Whether the app can do this check. A worksheet or a spreadsheet is a form
  /// designed in Odoo, filled in Odoo's Shop Floor only.
  bool get canBeDoneInApp =>
      !const {'worksheet', 'spreadsheet'}.contains(testType);

  /// The accepted range of a measure, e.g. `9.5 – 10.5 mm`; empty when Odoo
  /// gave none.
  String get toleranceText {
    final min = toleranceMin;
    final max = toleranceMax;
    if (min == null || max == null || (min == 0 && max == 0)) return '';
    String format(double value) => value == value.roundToDouble()
        ? value.toStringAsFixed(0)
        : value.toString();
    final unit = normUnit.isEmpty ? '' : ' $normUnit';
    return '${format(min)} – ${format(max)}$unit';
  }

  String get typeLabel => typeLabelOf(testType);

  /// Odoo's name for a kind of check.
  static String typeLabelOf(String testType) => switch (testType) {
    'instructions' => 'Instructions',
    'passfail' => 'Pass - Fail',
    'measure' => 'Measure',
    'picture' => 'Take a Picture',
    'register_production' => 'Register Production',
    'register_consumed_materials' => 'Register Consumed Materials',
    'register_byproducts' => 'Register By-products',
    'print_label' => 'Print Label',
    'worksheet' => 'Worksheet',
    'spreadsheet' => 'Spreadsheet',
    _ => 'Quality Check',
  };
}
