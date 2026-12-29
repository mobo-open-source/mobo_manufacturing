import '../../core/company/session/company_session_manager.dart';

/// Whether the server's `mrp.production` has `is_delayed` (Odoo 18 on), which
/// the *Delays* filter needs to match Odoo's own "Delayed Productions".
///
/// Asked of the server rather than guessed from its version, once per account
/// and remembered. A failed probe says "no" for now but is forgotten, so the
/// next request asks again instead of caching a guess.
class MoDelaySupport {
  Future<bool>? _known;

  /// The account the answer was learned for: the next one may live on a server
  /// of another version.
  int _generation = -1;

  /// [call] sends one `call_kw` payload to Odoo.
  Future<bool> hasIsDelayed(
    Future<dynamic> Function(Map<String, dynamic> payload) call,
  ) {
    final generation = CompanySessionManager.identityGeneration;
    final known = _known;
    if (known != null && _generation == generation) return known;

    final probe = () async {
      try {
        final response = await Future.sync(
          () => call({
            'model': 'mrp.production',
            'method': 'fields_get',
            'args': [
              ['is_delayed'],
              ['type'],
            ],
            'kwargs': <String, dynamic>{},
          }),
        );
        return response is Map && response.containsKey('is_delayed');
      } catch (_) {
        // Forgotten, so the next request asks again.
        _known = null;
        return false;
      }
    }();
    _known = probe;
    _generation = generation;
    return probe;
  }

  /// Forgets what was learned, as when the account changes.
  void reset() => _known = null;
}
