import 'package:flutter/material.dart';

/// A [Scaffold] whose body stays clear of the system navigation bar and of
/// side cut-outs.
///
/// The app draws edge to edge, so a plain [Scaffold] body runs underneath the
/// 3-button or gesture bar: the last card is half hidden and a floating
/// button sits on top of the bar. [Scaffold] only keeps its own app bar and
/// bottom bar clear of the insets, not the body, so this wraps the body in a
/// [SafeArea]. The top is left alone because the app bar already handles it.
///
/// Where a [bottomNavigationBar] is given, [Scaffold] has already taken the
/// bottom inset away from the body, so the wrapper adds nothing there.
class SafeScaffold extends StatelessWidget {
  const SafeScaffold({
    super.key,
    this.backgroundColor,
    this.appBar,
    this.body,
    this.bottomNavigationBar,
  });

  final Color? backgroundColor;
  final PreferredSizeWidget? appBar;
  final Widget? body;
  final Widget? bottomNavigationBar;

  @override
  Widget build(BuildContext context) {
    final body = this.body;

    return Scaffold(
      backgroundColor: backgroundColor,
      appBar: appBar,
      body: body == null ? null : SafeArea(top: false, child: body),
      bottomNavigationBar: bottomNavigationBar,
    );
  }
}
