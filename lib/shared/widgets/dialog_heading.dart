import 'package:flutter/material.dart';

/// A dialog's heading with the grey line under it, edge to edge, as mobo
/// CRM's dialogs: the [child] (the title, or a row with a close button) in
/// [padding], 16 under it, then a 1px rule across the whole dialog.
///
/// For an `AlertDialog`, pass it as `title` with `titlePadding:
/// EdgeInsets.zero` — the rule could not reach the edges through the
/// dialog's own title padding.
class DialogHeading extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;

  const DialogHeading({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(24, 24, 24, 0),
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: padding.add(const EdgeInsets.only(bottom: 16)),
          child: child,
        ),
        Divider(
          height: 1,
          thickness: 1,
          color: isDark ? Colors.grey[700] : Colors.grey[200],
        ),
      ],
    );
  }
}
