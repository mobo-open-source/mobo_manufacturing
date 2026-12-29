import 'package:flutter/material.dart';

/// Takes the keyboard away from whatever field has it.
void unfocusCurrentField() => FocusManager.instance.primaryFocus?.unfocus();

/// `MaterialApp.builder`: a tap that lands on nothing that wants it (empty
/// space, plain text) clears the focused field, app-wide, so a field and its
/// keyboard do not sit open until the user finds the way to close them.
///
/// Done once here instead of per screen or per field. It is `translucent`, so
/// it never hides a widget from the taps below it, and a tap that a field or a
/// button takes for itself is not seen here at all: tapping another text field
/// still moves the focus to it.
Widget unfocusOnOutsideTap(BuildContext context, Widget? child) {
  return GestureDetector(
    behavior: HitTestBehavior.translucent,
    onTap: unfocusCurrentField,
    child: child,
  );
}

/// Clears the focus when a route is pushed or popped.
///
/// Without it the keyboard can come back behind a screen after popping to it:
/// the screen under the new one remembers which field had the focus and takes
/// it again when the new one goes away. Unfocusing as the new one comes in
/// leaves nothing to remember.
class UnfocusNavigatorObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      unfocusCurrentField();

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      unfocusCurrentField();
}
