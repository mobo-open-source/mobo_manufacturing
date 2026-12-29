import 'package:flutter/material.dart';
import 'mobo/mobo_theme.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// The wait of a blocking write: a thin Mobo bar across the top of the
/// screen, with no dialog or card over what the user is looking at.
///
/// The one look every blocking write in the app uses: [SavingOverlay],
/// [showBlockingLoadingDialog] and the profile screen's save all draw it.
/// [message] (and [hint]) are not printed but are read out by a screen
/// reader, so the wait is still said.
class SavingProgressBar extends StatelessWidget {
  final String message;
  final String? hint;

  const SavingProgressBar({super.key, required this.message, this.hint});

  @override
  Widget build(BuildContext context) {
    final hint = this.hint;
    return Semantics(
      liveRegion: true,
      label: hint == null ? message : '$message. $hint',
      child: LinearProgressIndicator(
        minHeight: 3,
        color: MoboTheme.primaryColor,
        backgroundColor: MoboTheme.primaryColor.withValues(alpha: 0.15),
      ),
    );
  }
}

/// [SavingProgressBar] pinned under the status bar, over a transparent
/// barrier that takes every tap — what both the overlay and the dialog show.
class _BlockingProgress extends StatelessWidget {
  final String message;
  final String? hint;

  const _BlockingProgress({required this.message, this.hint});

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        const ModalBarrier(dismissible: false, color: Colors.transparent),
        Positioned(
          top: MediaQuery.paddingOf(context).top,
          left: 0,
          right: 0,
          child: SavingProgressBar(message: message, hint: hint),
        ),
      ],
    );
  }
}

/// Blocks [child] while [isSaving], showing the wait as a [SavingProgressBar]
/// across the top instead of a dialog.
///
/// Sits over the whole screen it wraps, app bar included, so a create or
/// update cannot be submitted a second time and nothing else can be tapped
/// until the write finishes. [child] stays mounted underneath, keeping what
/// the user typed.
class SavingOverlay extends StatelessWidget {
  final bool isSaving;
  final String message;
  final String? hint;
  final Widget child;

  const SavingOverlay({
    super.key,
    required this.isSaving,
    required this.message,
    this.hint,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        if (isSaving) _BlockingProgress(message: message, hint: hint),
      ],
    );
  }
}

/// [SavingOverlay] driven by a bloc: shown while [isSaving] is true for the
/// bloc's current state, so a screen needs one widget and no listener.
///
/// ```dart
/// BlocSavingOverlay<TicketBloc, TicketState>(
///   isSaving: (state) => state.isSaving,
///   message: 'Saving Changes',
///   child: Scaffold(...),
/// )
/// ```
class BlocSavingOverlay<B extends StateStreamable<S>, S>
    extends StatelessWidget {
  final bool Function(S state) isSaving;
  final String message;
  final Widget child;

  /// Replace [message] / the wait note while saving, from the state. An empty
  /// or null answer keeps the defaults. A save that installs apps says so, and
  /// says that it takes a while, instead of the plain "Saving".
  final String? Function(S state)? messageOf;
  final String? Function(S state)? hintOf;

  const BlocSavingOverlay({
    super.key,
    required this.isSaving,
    required this.message,
    required this.child,
    this.messageOf,
    this.hintOf,
  });

  @override
  Widget build(BuildContext context) {
    return BlocSelector<B, S, (bool, String?, String?)>(
      selector: (state) =>
          (isSaving(state), messageOf?.call(state), hintOf?.call(state)),
      builder: (context, shown) {
        final (saving, customMessage, customHint) = shown;
        return SavingOverlay(
          isSaving: saving,
          message: (customMessage?.isNotEmpty ?? false)
              ? customMessage!
              : message,
          hint: (customHint?.isNotEmpty ?? false) ? customHint : null,
          child: child,
        );
      },
    );
  }
}

/// Blocks the whole app, showing the wait as a [SavingProgressBar] across the
/// top, and returns what ends it.
///
/// For work that is not tied to one screen's body — switching account, which
/// ends by replacing every screen. It is a route with a transparent barrier:
/// no dialog is drawn, but nothing can be tapped and going back does nothing.
///
/// The returned callback closes it, and only once: call it on every way out
/// (failure, success, an exception) without worrying that a second call pops
/// the screen underneath. It uses the navigator it was opened on, so it still
/// works after the screen that opened it is gone.
VoidCallback showBlockingLoadingDialog(
  BuildContext context, {
  required String message,
  String? hint,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  var open = true;

  showBlockingProgress(
    context,
    message: message,
    hint: hint,
  ).whenComplete(() => open = false);

  return () {
    if (!open) return;
    open = false;
    navigator.pop();
  };
}

/// Pushes the blocking progress route; it closes with a plain pop of the root
/// navigator. [showBlockingLoadingDialog] wraps it with a close-once callback.
Future<void> showBlockingProgress(
  BuildContext context, {
  required String message,
  String? hint,
}) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: false,
    barrierColor: Colors.transparent,
    transitionDuration: Duration.zero,
    pageBuilder: (_, _, _) => PopScope(
      canPop: false,
      child: _BlockingProgress(message: message, hint: hint),
    ),
  );
}
