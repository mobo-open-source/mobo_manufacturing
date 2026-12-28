import 'package:flutter/foundation.dart';

import '../../core/company/session/company_session_manager.dart';

/// The names the connected Odoo gives the states of a work order.
///
/// The backend calls `ready` "To Do" on Odoo 19 and 20 and "Ready" on 17 and
/// 18, and says "Finished" for `done`. The app used fixed English names, so a
/// work order read "Ready" here and "To Do" in the backend. The names are read
/// from the server's own `state` selection (`fields_get`) when the work orders
/// are first loaded, and used wherever a work order state is shown.
///
/// Until they have been read — or when they cannot be — [text] gives the name
/// the caller passes, which is what the app always showed.
class WorkOrderStateLabels {
  WorkOrderStateLabels._();

  static Map<String, String> _labels = const {};

  /// The [CompanySessionManager.identityGeneration] [_labels] were read for:
  /// the next account may be on another Odoo version, with other names.
  static int _generation = -1;

  /// The server's name for [state], or [fallback].
  static String text(String? state, String fallback) {
    if (state == null ||
        _generation != CompanySessionManager.identityGeneration) {
      return fallback;
    }
    return _labels[state.toLowerCase()] ?? fallback;
  }

  /// Records the names from a `state` selection: a list of `[key, label]`.
  static void updateFromSelection(List<dynamic> options) {
    final labels = <String, String>{};
    for (final option in options) {
      if (option is List && option.length >= 2 && option[1] != null) {
        labels[option.first.toString()] = option[1].toString();
      }
    }
    _labels = Map.unmodifiable(labels);
    _generation = CompanySessionManager.identityGeneration;
  }

  /// Reads the names once per account, for a screen that shows work orders
  /// without having gone through the Work Orders list. Best effort: on failure
  /// the callers' own names stay.
  static Future<void> ensureLoaded(
    Future<dynamic> Function(Map<String, dynamic> payload) call,
  ) async {
    if (_generation == CompanySessionManager.identityGeneration &&
        _labels.isNotEmpty) {
      return;
    }
    try {
      final response = await call({
        'model': 'mrp.workorder',
        'method': 'fields_get',
        'args': [
          ['state'],
          ['selection'],
        ],
        'kwargs': {},
      });
      final state = response is Map ? response['state'] : null;
      final options = state is Map ? state['selection'] : null;
      if (options is List && options.isNotEmpty) updateFromSelection(options);
    } catch (_) {
      // The built-in labels are used until the next load.
    }
  }

  @visibleForTesting
  static void reset() {
    _labels = const {};
    _generation = -1;
  }
}
