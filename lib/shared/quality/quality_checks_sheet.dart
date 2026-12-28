import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/colors/app_colors.dart';
import '../../core/security/app_lock.dart';
import '../utils/odoo_error.dart';
import '../widgets/mobo/mobo_theme.dart';
import 'quality_check.dart';
import 'quality_check_service.dart';
import '../widgets/dialog_heading.dart';
import '../widgets/mobo/mobo_loader.dart';

/// Called before a work order is finished: if it has quality checks Odoo still
/// wants done, they are shown to be done first. Answers whether to go on with
/// finishing it.
///
/// Without this, Odoo refused the finish with "You need to complete Quality
/// Checks using the Shop Floor…", and the app had no way to do them.
///
/// When the checks cannot be read (no Quality app on the server, no
/// connection), the finish goes ahead and the server decides, as before.
Future<bool> ensureQualityChecksDone(
  BuildContext context, {
  required int workOrderId,
  String workOrderName = '',
  QualityCheckService? service,
}) async {
  final checks = service ?? QualityCheckService();
  List<QualityCheck>? loaded;
  try {
    loaded = await checks.loadChecks(workOrderId);
  } catch (_) {
    return true;
  }
  if (loaded == null || !loaded.any((check) => check.blocksFinish)) {
    return true;
  }
  if (!context.mounted) return false;
  final finish = await showQualityChecksSheet(
    context,
    workOrderId: workOrderId,
    workOrderName: workOrderName,
    finishLabel: 'Finish Work Order',
    service: checks,
    initial: loaded,
  );
  return finish == true;
}

/// The quality checks of a work order, in a bottom sheet. With [finishLabel],
/// a button by that name closes it answering true once nothing is left to do;
/// otherwise it only closes.
Future<bool?> showQualityChecksSheet(
  BuildContext context, {
  required int workOrderId,
  String workOrderName = '',
  String? finishLabel,
  QualityCheckService? service,
  List<QualityCheck>? initial,
  ImagePicker? imagePicker,
}) {
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => QualityChecksSheet(
      workOrderId: workOrderId,
      workOrderName: workOrderName,
      finishLabel: finishLabel,
      service: service ?? QualityCheckService(),
      initial: initial,
      imagePicker: imagePicker,
    ),
  );
}

class QualityChecksSheet extends StatefulWidget {
  final int workOrderId;
  final String workOrderName;
  final String? finishLabel;
  final QualityCheckService service;
  final List<QualityCheck>? initial;
  final ImagePicker? imagePicker;

  const QualityChecksSheet({
    super.key,
    required this.workOrderId,
    required this.service,
    this.workOrderName = '',
    this.finishLabel,
    this.initial,
    this.imagePicker,
  });

  @override
  State<QualityChecksSheet> createState() => _QualityChecksSheetState();
}

class _QualityChecksSheetState extends State<QualityChecksSheet> {
  List<QualityCheck>? _checks;
  String? _error;

  /// The check an action is running on; every button waits meanwhile.
  int? _busyCheck;

  final Map<int, TextEditingController> _fields = {};

  @override
  void initState() {
    super.initState();
    _checks = widget.initial;
    if (_checks == null) _reload();
  }

  @override
  void dispose() {
    for (final controller in _fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  TextEditingController _field(QualityCheck check, double initial) =>
      _fields.putIfAbsent(
        check.id,
        () => TextEditingController(
          text: initial == 0
              ? ''
              : (initial == initial.roundToDouble()
                    ? initial.toStringAsFixed(0)
                    : initial.toString()),
        ),
      );

  Future<void> _reload() async {
    try {
      final checks = await widget.service.loadChecks(widget.workOrderId);
      if (!mounted) return;
      setState(() {
        _checks = checks ?? const [];
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(
        () => _error = odooErrorMessage(
          e,
          fallback: 'Could not load the quality checks.',
        ),
      );
    }
  }

  /// Runs [action] on [check], then reads the checks again — one step can
  /// change the next ones — and shows what Odoo said about a failure.
  Future<void> _run(
    QualityCheck check,
    Future<String?> Function() action,
  ) async {
    if (_busyCheck != null) return;
    setState(() {
      _busyCheck = check.id;
      _error = null;
    });
    String? failure;
    try {
      failure = await action();
      await _reload();
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = odooErrorMessage(
            e,
            fallback: 'Could not save the quality check. Please try again.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busyCheck = null);
    }
    if (failure != null && mounted) {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          titlePadding: EdgeInsets.zero,
          title: DialogHeading(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
            child: Text('Quality Check Failed'),
          ),
          content: Text(failure!),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      );
    }
  }

  double? _number(TextEditingController controller) =>
      double.tryParse(controller.text.trim().replaceAll(',', '.'));

  Future<void> _takePicture(QualityCheck check, ImageSource source) async {
    final picker = widget.imagePicker ?? ImagePicker();
    final XFile? image;
    try {
      image = await AppLock.errand(
        () =>
            picker.pickImage(source: source, maxWidth: 1600, imageQuality: 80),
      );
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = odooErrorMessage(
            e,
            fallback: 'Could not open the camera.',
          ),
        );
      }
      return;
    }
    if (image == null) return;
    final bytes = await image.readAsBytes();
    await _run(
      check,
      () => widget.service.picture(check.id, base64Encode(bytes)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final checks = _checks;
    final blocking = checks?.where((check) => check.blocksFinish).length ?? 0;
    final canFinish =
        widget.finishLabel != null && checks != null && blocking == 0;

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.9,
      ),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E1E1E) : Colors.grey[50],
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      ),
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                margin: const EdgeInsets.only(top: 12, bottom: 8),
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: isDark ? Colors.grey[700] : Colors.grey[300],
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Quality Checks',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        if (widget.workOrderName.isNotEmpty)
                          Text(
                            widget.workOrderName,
                            style: TextStyle(
                              fontSize: 13,
                              color: isDark
                                  ? Colors.grey[400]
                                  : Colors.grey[600],
                            ),
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(false),
                  ),
                ],
              ),
            ),
            if (widget.finishLabel != null && blocking > 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(
                  'Odoo needs these checks done before the work order can be '
                  'finished.',
                  style: TextStyle(
                    fontSize: 13,
                    color: isDark ? Colors.white60 : Colors.black54,
                  ),
                ),
              ),
            if (_error != null)
              Container(
                margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: StatusColors.red.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _error!,
                  style: const TextStyle(color: StatusColors.red),
                ),
              ),
            Flexible(
              child: checks == null
                  ? const Padding(
                      padding: EdgeInsets.all(32),
                      child: Center(child: MoboLoader()),
                    )
                  : checks.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.all(32),
                      child: Center(child: Text('No quality checks.')),
                    )
                  : ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                      children: [
                        for (var i = 0; i < checks.length; i++)
                          _buildCheck(context, i + 1, checks[i], isDark),
                      ],
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: SizedBox(
                height: 48,
                child: canFinish
                    ? IgnorePointer(
                        ignoring: _busyCheck != null,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            elevation: 0,
                            backgroundColor: AppColors.primary,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onPressed: () => Navigator.of(context).pop(true),
                          child: Text(
                            widget.finishLabel!,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      )
                    : OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.primary,
                          side: BorderSide(
                            color: AppColors.primary,
                            width: 1.5,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        onPressed: () => Navigator.of(context).pop(false),
                        child: const Text(
                          'Close',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCheck(
    BuildContext context,
    int step,
    QualityCheck check,
    bool isDark,
  ) {
    final meta = isDark ? Colors.white60 : Colors.black54;
    final (label, color) = check.isPassed
        ? ('Passed', StatusColors.green)
        : check.isFailed
        ? ('Failed', StatusColors.red)
        : check.passesOnFinish
        ? ('On finish', StatusColors.grey)
        : ('To Do', StatusColors.orange);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? Colors.grey[850] : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? Colors.grey[850]! : Colors.grey[200]!,
          width: 0.5,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0D000000),
            offset: Offset(0, 6),
            blurRadius: 16,
            spreadRadius: 2,
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  '$step. ${check.title}',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: AppColors.primary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: color,
                    letterSpacing: 0.1,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            check.componentName.isEmpty
                ? check.typeLabel
                : '${check.typeLabel} · ${check.componentName}',
            style: TextStyle(fontSize: 12, color: meta),
          ),
          if (check.note.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(check.note, style: const TextStyle(fontSize: 14)),
          ],
          if (check.testType == 'measure' &&
              check.toleranceText.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'Accepted: ${check.toleranceText}',
              style: TextStyle(fontSize: 13, color: meta),
            ),
          ],
          if (check.isDone && check.testType == 'measure') ...[
            const SizedBox(height: 6),
            Text(
              'Measured: ${check.measure} ${check.normUnit}'.trim(),
              style: TextStyle(fontSize: 13, color: meta),
            ),
          ],
          if (!check.isDone) ..._actions(context, check, isDark, meta),
        ],
      ),
    );
  }

  List<Widget> _actions(
    BuildContext context,
    QualityCheck check,
    bool isDark,
    Color meta,
  ) {
    final busy = _busyCheck != null;
    final running = _busyCheck == check.id;
    final service = widget.service;

    Widget note(String text) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 13,
          fontStyle: FontStyle.italic,
          color: meta,
        ),
      ),
    );

    if (!check.canBeDoneInApp) {
      return [note("Fill in this check in Odoo's Shop Floor.")];
    }
    if (check.testType == 'register_consumed_materials' ||
        check.testType == 'register_byproducts') {
      return [note('Validated when the work order is finished.')];
    }

    // While one check saves, the others ignore taps but keep their look:
    // a null onPressed would grey every button in the sheet.
    Widget primary(String text, VoidCallback? onPressed) => SizedBox(
      height: 44,
      child: IgnorePointer(
        ignoring: busy,
        child: ElevatedButton(
          style: ElevatedButton.styleFrom(
            elevation: 0,
            backgroundColor: AppColors.primary,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          onPressed: onPressed,
          child: running
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: MoboLoader(color: Colors.white),
                )
              : Text(text, style: const TextStyle(fontWeight: FontWeight.bold)),
        ),
      ),
    );

    Widget secondary(String text, VoidCallback? onPressed) => SizedBox(
      height: 44,
      child: IgnorePointer(
        ignoring: busy,
        child: OutlinedButton(
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.primary,
            side: BorderSide(color: AppColors.primary, width: 1.5),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          onPressed: onPressed,
          child: Text(
            text,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
      ),
    );

    Widget pair(Widget left, Widget right) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        children: [
          Expanded(child: left),
          const SizedBox(width: 12),
          Expanded(child: right),
        ],
      ),
    );

    Widget single(Widget button) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: SizedBox(width: double.infinity, child: button),
    );

    Widget numberField(TextEditingController controller, String hint) =>
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: TextField(
            controller: controller,
            keyboardType: const TextInputType.numberWithOptions(
              decimal: true,
              signed: true,
            ),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.,\-]')),
            ],
            onChanged: (_) => setState(() {}),
            style: const TextStyle(fontWeight: FontWeight.w600),
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: TextStyle(
                fontWeight: FontWeight.w400,
                fontStyle: FontStyle.italic,
                color: isDark ? Colors.grey[400] : Colors.grey[600],
              ),
              filled: true,
              fillColor: MoboTheme.inputFill(isDark),
              isDense: true,
              border: OutlineInputBorder(
                borderSide: BorderSide.none,
                borderRadius: BorderRadius.circular(12),
              ),
              focusedBorder: OutlineInputBorder(
                borderSide: const BorderSide(
                  color: AppColors.primary,
                  width: 2,
                ),
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        );

    switch (check.testType) {
      case 'passfail':
        return [
          pair(
            secondary('Fail', () => _run(check, () => service.fail(check.id))),
            primary('Pass', () => _run(check, () => service.pass(check.id))),
          ),
        ];
      case 'measure':
        final controller = _field(check, check.measure);
        final value = _number(controller);
        final unit = check.normUnit.isEmpty ? '' : ' (${check.normUnit})';
        return [
          numberField(controller, 'Measure$unit'),
          single(
            primary(
              'Validate',
              value == null
                  ? null
                  : () => _run(check, () => service.measure(check.id, value)),
            ),
          ),
        ];
      case 'picture':
        return [
          pair(
            secondary(
              'Gallery',
              () => _takePicture(check, ImageSource.gallery),
            ),
            primary(
              'Take Picture',
              () => _takePicture(check, ImageSource.camera),
            ),
          ),
        ];
      case 'register_production':
        if (check.productTracking != 'none') {
          return [
            note('Odoo generates the lot/serial number and validates.'),
            single(
              primary(
                'Generate & Validate',
                () =>
                    _run(check, () => service.generateLotAndValidate(check.id)),
              ),
            ),
          ];
        }
        final controller = _field(check, check.qtyDone);
        final value = _number(controller);
        return [
          numberField(controller, 'Quantity produced'),
          single(
            primary(
              'Validate',
              value == null || value <= 0
                  ? null
                  : () => _run(
                      check,
                      () => service.registerProduction(check.id, value),
                    ),
            ),
          ),
        ];
      case 'print_label':
        return [
          note('Labels are printed from Odoo.'),
          single(
            primary(
              'Validate',
              () => _run(check, () => service.validate(check.id)),
            ),
          ),
        ];
      default:
        // An instruction, or any other step Odoo validates with *Next*.
        return [
          single(
            primary(
              'Next',
              () => _run(check, () => service.validate(check.id)),
            ),
          ),
        ];
    }
  }
}
