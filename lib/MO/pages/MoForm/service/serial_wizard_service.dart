import '../../../../core/company/session/company_session_manager.dart';
import '../../../../shared/models/odoo_wizard_action.dart';
import '../../../../shared/services/lot_service.dart';
import '../../../../shared/utils/odoo_error.dart';
import '../models/produce_outcome.dart';
import 'mo_production_service.dart' show OdooCall;

/// Which of Odoo's serial-number wizards is in play. Each release rebuilt it:
///
/// | | model | opened by |
/// |---|---|---|
/// | 17 | `stock.assign.serial` | the *Mass Produce* header button |
/// | 18 | `mrp.batch.produce` | *Mark as Done* on a serial order it cannot auto-fill |
/// | 19 | `mrp.production.serials` | *Generate Serial* / *Mark as Done* |
/// | 20 | `mrp.production.serials` (same; *Mark as Done* now generates the numbers itself) | *Generate/Edit Serial Numbers* |
enum SerialWizardKind {
  assignSerial('stock.assign.serial'),
  batchProduce('mrp.batch.produce'),
  productionSerials('mrp.production.serials');

  final String model;
  const SerialWizardKind(this.model);

  static SerialWizardKind? forModel(String model) {
    for (final kind in values) {
      if (kind.model == model) return kind;
    }
    return null;
  }
}

/// One of the buttons in the wizard footer.
class SerialApplyOption {
  /// Server method pressed on the wizard.
  final String method;
  final String label;

  /// One-line explanation shown under the button.
  final String hint;

  /// The default action, drawn as the filled button.
  final bool primary;

  const SerialApplyOption({
    required this.method,
    required this.label,
    required this.hint,
    this.primary = false,
  });
}

/// A wizard that has been opened: Odoo's suggested values plus the rules of the
/// version it belongs to.
///
/// The pure parts (generate, validate, which buttons apply) live here so they
/// can be tested without a server; [SerialWizardService] does the RPC.
class SerialWizardSession {
  final SerialWizardKind kind;
  final OdooWizardAction action;

  /// The order the serial numbers are for.
  final int productionId;
  final String productionName;
  final String productName;
  final int? productId;
  final int? companyId;

  /// Pre-created wizard record (18/19). 17 creates it when applied, because
  /// its *First SN* is mandatory and may still be blank here.
  final int? wizardId;

  /// Quantity the order still has to produce — the most serial numbers that
  /// make sense.
  final double expectedQty;

  /// Odoo's suggestion for *First SN* / *Number of SN*.
  final String firstSerial;
  final int count;

  /// Serial numbers already attached to the order (19).
  final List<String> initialSerials;

  /// Warning Odoo wants shown above the footer (17: components with several
  /// lot reservations).
  final String? warning;

  const SerialWizardSession({
    required this.kind,
    required this.action,
    required this.productionId,
    required this.productionName,
    required this.productName,
    required this.productId,
    required this.companyId,
    required this.wizardId,
    required this.expectedQty,
    required this.firstSerial,
    required this.count,
    required this.initialSerials,
    required this.warning,
  });

  /// Odoo 17's wording for entering more serial numbers than units.
  static const tooManyMessage =
      'There are more Serial Numbers than the Quantity to Produce';

  /// Window title, as each version words it.
  String get title => switch (kind) {
    SerialWizardKind.assignSerial => 'Serial Mass Produce',
    SerialWizardKind.batchProduce => 'Mass Produce',
    SerialWizardKind.productionSerials => 'Serial Numbers',
  };

  /// 17 refuses serial numbers that already exist
  /// (`_onchange_serial_numbers`); 18/19 reuse an existing lot instead.
  bool get rejectsExisting => kind == SerialWizardKind.assignSerial;

  /// Serial numbers produced by pressing *Generate*, given what is already in
  /// the box.
  ///
  /// All versions build the run with `generate_lot_names`. They differ only in
  /// what happens to the box:
  /// • 17 appends to whatever is typed (`generate_serial_numbers_production`)
  /// • 18 replaces it (`action_generate_production_text`)
  /// • 19 replaces it and drops repeats (`action_generate_serial_numbers` →
  ///   `_onchange_serial_numbers`)
  List<String> generate({
    required String first,
    required int count,
    List<String> current = const [],
  }) {
    final names = LotService.generateLotNames(first.trim(), count);
    switch (kind) {
      case SerialWizardKind.assignSerial:
        return [...current, ...names];
      case SerialWizardKind.batchProduce:
        return names;
      case SerialWizardKind.productionSerials:
        // `dict.fromkeys` — keeps the first occurrence, preserves order.
        return names.toSet().toList();
    }
  }

  /// Why [serials] cannot be applied, or null when they can.
  ///
  /// Mirrors the checks in 17's `_onchange_serial_numbers`; they are applied to
  /// every version because none of them can produce a sensible order with
  /// repeated numbers or more numbers than units.
  String? validate(List<String> serials) {
    final repeated = LotService.duplicateSerials(serials);
    if (repeated.isNotEmpty) {
      return 'Duplicate Serial Numbers (${repeated.join(',')})';
    }
    if (serials.length > expectedQty) return tooManyMessage;
    return null;
  }

  /// Footer buttons for [serialCount] numbers, in the order Odoo shows them.
  List<SerialApplyOption> optionsFor(int serialCount) {
    if (serialCount <= 0) return const [];
    switch (kind) {
      case SerialWizardKind.assignSerial:
        if (serialCount == expectedQty) {
          return const [
            SerialApplyOption(
              method: 'apply',
              label: 'Apply',
              hint: 'Produce every unit with the serial numbers above.',
              primary: true,
            ),
          ];
        }
        if (serialCount < expectedQty) {
          return const [
            SerialApplyOption(
              method: 'create_backorder',
              label: 'Create Backorder',
              hint:
                  'Produce these units now and keep the rest in a backorder '
                  'for later.',
              primary: true,
            ),
            SerialApplyOption(
              method: 'no_backorder',
              label: 'No Backorder',
              hint: 'Produce these units and drop the remaining quantity.',
            ),
          ];
        }
        return const [];
      case SerialWizardKind.batchProduce:
        return const [
          SerialApplyOption(
            method: 'action_done',
            label: 'Produce',
            hint: 'Split the order per serial number and mark them all done.',
            primary: true,
          ),
          SerialApplyOption(
            method: 'action_prepare',
            label: 'Prepare MO',
            hint: 'Split the order per serial number, to finish each later.',
          ),
        ];
      case SerialWizardKind.productionSerials:
        return const [
          SerialApplyOption(
            method: 'action_apply',
            label: 'Apply',
            hint: 'Keep one order and record all these serial numbers on it.',
            primary: true,
          ),
          SerialApplyOption(
            method: 'action_split_and_assign_serials',
            label: 'Prepare MO',
            hint: 'Split into one order per serial number.',
          ),
        ];
    }
  }
}

/// Opens and applies Odoo's serial-number wizards for a manufacturing order.
class SerialWizardService {
  final OdooCall _call;

  SerialWizardService({OdooCall? call})
    : _call =
          call ??
          ((payload) => CompanySessionManager.callKwWithCompany(payload));

  /// Opens [action] and reads Odoo's suggested values.
  ///
  /// Throws when the server refuses; callers turn the error into a message
  /// with `odooErrorMessage`.
  Future<SerialWizardSession> open(OdooWizardAction action) async {
    final kind = SerialWizardKind.forModel(action.resModel);
    if (kind == null) {
      throw StateError('${action.resModel} is not a serial-numbers wizard.');
    }

    final defaults = action.defaults;
    final productionId = _id(defaults['production_id']);
    if (productionId == null) {
      throw StateError('The wizard does not say which order it is for.');
    }

    final production = await _readProduction(productionId);

    int? wizardId;
    var first = '';
    var count = 0;
    var expected = _number(production['product_qty']);
    var initial = <String>[];
    String? warning;

    switch (kind) {
      case SerialWizardKind.assignSerial:
        // Values come straight from the action context — the record is only
        // created when applied.
        first = _text(defaults['next_serial_number']);
        count = _number(defaults['next_serial_count']).toInt();
        final shown = _number(defaults['expected_qty']);
        if (shown > 0) expected = shown;
        final components = _text(defaults['multiple_lot_components_names']);
        if (components.isNotEmpty) {
          warning =
              'Components $components have multiple lot reservations. '
              'Do you want to confirm anyway?';
        }
      case SerialWizardKind.batchProduce:
        wizardId = await _createWizard(action);
        final row = await _readWizard(wizardId, kind, ['lot_name', 'lot_qty']);
        first = _text(row['lot_name']);
        count = _number(row['lot_qty']).toInt();
      case SerialWizardKind.productionSerials:
        wizardId = await _createWizard(action);
        final row = await _readWizard(wizardId, kind, [
          'lot_name',
          'lot_quantity',
          'serial_numbers',
        ]);
        first = _text(row['lot_name']);
        count = _number(row['lot_quantity']).toInt();
        initial = LotService.parseSerialNumbers(_text(row['serial_numbers']));
    }

    return SerialWizardSession(
      kind: kind,
      action: action,
      productionId: productionId,
      productionName: _text(production['display_name']),
      productName: _many2oneName(production['product_id']),
      productId: _id(production['product_id']),
      companyId: _id(production['company_id']),
      wizardId: wizardId,
      expectedQty: expected,
      firstSerial: first,
      count: count,
      initialSerials: initial,
      warning: warning,
    );
  }

  /// Serial numbers in [serials] that already exist as lots of the order's
  /// product — what 17 refuses with *Existing Serial Numbers (…)*.
  Future<List<String>> existingSerials(
    SerialWizardSession session,
    List<String> serials,
  ) async {
    final productId = session.productId;
    if (serials.isEmpty || productId == null) return const [];

    final rows = await _call({
      // All three serial wizards exist only from Odoo 17, where the lot model
      // is already called `stock.lot`.
      'model': 'stock.lot',
      'method': 'search_read',
      'args': [
        [
          ['product_id', '=', productId],
          if (session.companyId != null) ...[
            '|',
            ['company_id', '=', false],
            ['company_id', '=', session.companyId],
          ],
          ['name', 'in', serials],
        ],
      ],
      'kwargs': {
        'fields': ['name'],
      },
    });
    if (rows is! List) return const [];
    return rows
        .whereType<Map>()
        .map((row) => (row['name'] ?? '').toString())
        .toList();
  }

  /// Hands [serials] to the wizard and presses [option].
  ///
  /// [first] and [count] are the *First SN* / *Number of SN* boxes; the server
  /// stores them on the record even though the numbers themselves are what
  /// matter.
  Future<ProduceOutcome> apply(
    SerialWizardSession session,
    SerialApplyOption option,
    List<String> serials, {
    required String first,
    required int count,
  }) async {
    try {
      final text = serials.join('\n');
      final context = session.action.context;
      final firstName = first.trim().isEmpty ? serials.first : first.trim();

      final int wizardId;
      switch (session.kind) {
        case SerialWizardKind.assignSerial:
          wizardId = await _create(session.action, {
            'production_id': session.productionId,
            'expected_qty': session.expectedQty,
            'serial_numbers': text,
            'produced_qty': serials.length,
            // `next_serial_number` is mandatory and `next_serial_count` must be
            // at least 1 (`_check_next_serial_count`).
            'next_serial_number': firstName,
            'next_serial_count': count < 1 ? serials.length : count,
            'show_apply': serials.length == session.expectedQty,
            'show_backorders':
                serials.isNotEmpty && serials.length < session.expectedQty,
            // The default comes from the button that opened the wizard.
            'mark_as_done': session.action.defaults['mark_as_done'] == true,
          });
        case SerialWizardKind.batchProduce:
          wizardId = session.wizardId!;
          await _write(session.kind, wizardId, context, {
            'production_text': text,
            'lot_name': firstName,
            'lot_qty': serials.length,
          });
        case SerialWizardKind.productionSerials:
          wizardId = session.wizardId!;
          await _write(session.kind, wizardId, context, {
            'serial_numbers': text,
            'lot_name': firstName,
            'lot_quantity': serials.length,
          });
      }

      final result = await _call({
        'model': session.kind.model,
        'method': option.method,
        'args': [
          [wizardId],
        ],
        'kwargs': {'context': context},
      });

      // Producing straight away (18's *Produce*) can end in the backorder or
      // consumption question, so the answer is not always "done".
      final next = OdooWizardAction.tryParse(result);
      return next == null ? const ProduceDone() : ProduceWizard(next);
    } catch (e) {
      return ProduceFailed(
        odooErrorMessage(e, fallback: 'Could not apply the serial numbers.'),
      );
    }
  }

  // ── RPC helpers ────────────────────────────────────────────────────

  Future<Map<dynamic, dynamic>> _readProduction(int id) async {
    final rows = await _call({
      'model': 'mrp.production',
      'method': 'read',
      'args': [
        [id],
        ['display_name', 'product_id', 'company_id', 'product_qty'],
      ],
      'kwargs': {},
    });
    if (rows is List && rows.isNotEmpty && rows.first is Map) {
      return rows.first as Map;
    }
    throw StateError('The manufacturing order could not be read.');
  }

  Future<int> _createWizard(OdooWizardAction action) =>
      _create(action, const {});

  Future<int> _create(
    OdooWizardAction action,
    Map<String, dynamic> vals,
  ) async {
    final created = await _call({
      'model': action.resModel,
      'method': 'create',
      'args': [vals],
      'kwargs': {'context': action.context},
    });
    if (created is int) return created;
    if (created is List && created.isNotEmpty && created.first is int) {
      return created.first as int;
    }
    throw StateError('Odoo did not return the wizard id.');
  }

  Future<Map<dynamic, dynamic>> _readWizard(
    int wizardId,
    SerialWizardKind kind,
    List<String> fields,
  ) async {
    final rows = await _call({
      'model': kind.model,
      'method': 'read',
      'args': [
        [wizardId],
        fields,
      ],
      'kwargs': {},
    });
    if (rows is List && rows.isNotEmpty && rows.first is Map) {
      return rows.first as Map;
    }
    return const {};
  }

  Future<void> _write(
    SerialWizardKind kind,
    int wizardId,
    Map<String, dynamic> context,
    Map<String, dynamic> vals,
  ) async {
    await _call({
      'model': kind.model,
      'method': 'write',
      'args': [
        [wizardId],
        vals,
      ],
      'kwargs': {'context': context},
    });
  }

  // ── Value parsing ──────────────────────────────────────────────────

  static int? _id(dynamic value) {
    if (value is int) return value;
    if (value is List && value.isNotEmpty && value.first is int) {
      return value.first as int;
    }
    return null;
  }

  static String _many2oneName(dynamic value) =>
      value is List && value.length > 1 ? value[1].toString() : '';

  static double _number(dynamic value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value) ?? 0;
    return 0;
  }

  /// Odoo reports an empty Char as `false`.
  static String _text(dynamic value) => value is String ? value : '';
}
