import '../../core/company/session/company_session_manager.dart';
import '../utils/odoo_error.dart';
import '../utils/odoo_fields.dart';
import '../utils/odoo_html.dart';
import 'quality_check.dart';

/// The quality checks of a work order, done the way Odoo's Shop Floor does
/// them: the values the check takes are written on it, then the button the
/// Shop Floor presses is pressed on the server —
/// • Pass / Fail → `action_pass_and_next` / `action_fail_and_next`
/// • a measure → `do_measure` (Odoo compares it with the tolerance)
/// • everything else → `action_next` (Odoo validates the step)
///
/// So every rule — what passes, what a failure triggers, which step comes next
/// — stays Odoo's.
///
/// Quality is an Odoo Enterprise app. On a server without it there is no
/// `quality.check` model; [loadChecks] then answers null and nothing about
/// quality checks is shown.
class QualityCheckService {
  final Future<dynamic> Function(Map<String, dynamic> payload) _call;
  final Future<Set<String>?> Function(String model) _fieldsOf;

  QualityCheckService({
    Future<dynamic> Function(Map<String, dynamic> payload)? call,
    Future<Set<String>?> Function(String model)? fieldsOf,
  }) : _call =
           call ??
           ((payload) => CompanySessionManager.callKwWithCompany(payload)),
       _fieldsOf = fieldsOf ?? OdooFields.of;

  /// What is read of a check; each only when the server has it (the
  /// measure fields come with the Quality Control app, the quantities with
  /// the work order integration, and versions differ).
  static const _wanted = [
    'title',
    'test_type',
    'quality_state',
    'note',
    'point_id',
    'measure',
    'tolerance_min',
    'tolerance_max',
    'norm_unit',
    'failure_message',
    'qty_done',
    'component_id',
    'product_tracking',
  ];

  /// The checks of work order [workOrderId], in the order the Shop Floor
  /// shows them; null when the server has no quality checks at all.
  Future<List<QualityCheck>?> loadChecks(int workOrderId) async {
    final fields = await _fieldsOf('quality.check');
    if (fields == null || !fields.contains('workorder_id')) return null;

    final rows = await _call({
      'model': 'quality.check',
      'method': 'search_read',
      'args': [
        [
          ['workorder_id', '=', workOrderId],
        ],
      ],
      'kwargs': {
        'fields': [
          for (final field in _wanted)
            if (fields.contains(field)) field,
        ],
        'order': 'id',
      },
    });
    if (rows is! List) return const [];
    return [
      for (final row in rows.whereType<Map>())
        if (row['id'] is int) QualityCheck.fromJson(row),
    ];
  }

  /// *Pass*.
  Future<String?> pass(int checkId) =>
      _press(checkId, 'action_pass_and_next', fallback: 'do_pass');

  /// *Fail*. Answers what Odoo says to do about it, if it says anything.
  Future<String?> fail(int checkId) =>
      _press(checkId, 'action_fail_and_next', fallback: 'do_fail');

  /// *Validate* a measure: Odoo passes it inside the tolerance and fails it
  /// outside.
  Future<String?> measure(int checkId, double value) async {
    await _write(checkId, {'measure': value});
    return _press(checkId, 'do_measure');
  }

  /// *Validate* a picture check with [base64Image].
  Future<String?> picture(int checkId, String base64Image) async {
    await _write(checkId, {'picture': base64Image});
    return validate(checkId);
  }

  /// *Validate* the quantity produced.
  Future<String?> registerProduction(int checkId, double quantity) async {
    await _write(checkId, {'qty_done': quantity});
    return validate(checkId);
  }

  /// *Generate* a lot/serial for the produced product and validate.
  Future<String?> generateLotAndValidate(int checkId) =>
      _press(checkId, 'action_generate_serial_number_and_pass');

  /// *Next* / *Validate* on any other step (an instruction, a label…).
  Future<String?> validate(int checkId) =>
      _press(checkId, 'action_next', fallback: 'do_pass');

  Future<void> _write(int checkId, Map<String, dynamic> values) => _call({
    'model': 'quality.check',
    'method': 'write',
    'args': [
      [checkId],
      values,
    ],
    'kwargs': {},
  });

  /// Presses [method] on the check; [fallback] when this server does not
  /// have [method] (it comes with the work order integration).
  ///
  /// Answers the failure message Odoo shows when the press opens its *Quality
  /// Check Failed* wizard, else null.
  Future<String?> _press(int checkId, String method, {String? fallback}) async {
    dynamic result;
    try {
      result = await _call({
        'model': 'quality.check',
        'method': method,
        'args': [
          [checkId],
        ],
        'kwargs': {},
      });
    } catch (e) {
      if (fallback == null || !_isMissingMethod(e, method)) rethrow;
      result = await _call({
        'model': 'quality.check',
        'method': fallback,
        'args': [
          [checkId],
        ],
        'kwargs': {},
      });
    }
    return failureMessageOf(result);
  }

  static bool _isMissingMethod(Object error, String method) {
    final text = '$error ${odooErrorMessage(error, fallback: '')}';
    return text.contains(method) &&
        (text.contains('has no attribute') ||
            text.contains('does not exist') ||
            text.contains('not found'));
  }

  /// The message of Odoo's *Quality Check Failed* wizard, when [action] is
  /// that wizard.
  static String? failureMessageOf(dynamic action) {
    if (action is! Map || action['res_model'] != 'quality.check.wizard') {
      return null;
    }
    final context = action['context'];
    if (context is! Map) return null;
    for (final key in const [
      'default_failure_message',
      'default_warning_message',
    ]) {
      final text = htmlToPlainText(context[key]).trim();
      if (text.isNotEmpty) return text;
    }
    return null;
  }
}
