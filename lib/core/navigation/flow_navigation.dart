import 'package:flutter/widgets.dart';

/// Pops [screens] routes off the navigator that owns [context], stopping early
/// if there is nothing left to pop.
///
/// Used to leave a multi-screen flow in one go. Adding an account from
/// Configuration is Configuration → server address → credentials (→ 2FA code),
/// and when the server or the account is refused none of those screens can be
/// completed, so the flow is abandoned back to Configuration rather than left
/// on a form that can only fail again.
///
/// Guarded with `canPop()`: a shallower-than-expected stack ends up on the
/// bottom-most screen instead of popping past the app's own root and leaving
/// the navigator with nothing to show.
void popFlowScreens(BuildContext context, int screens) {
  // Taken once up front — the first pop disposes the screen [context] belongs
  // to, so looking the navigator up again would hit a dead element.
  final navigator = Navigator.of(context);
  for (var i = 0; i < screens && navigator.canPop(); i++) {
    navigator.pop();
  }
}
