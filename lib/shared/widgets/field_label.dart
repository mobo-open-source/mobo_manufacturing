import 'package:flutter/material.dart';

import 'mobo/mobo_theme.dart';

/// Label for a form field: a trailing red bold `*` when [isRequired] is true,
/// as on every Mobo form (mobo Event's `FieldLabel`).
///
/// Keeps the caller's own [style] so every screen's existing label typography
/// is preserved — this only adds the marker.
class FieldLabel extends StatelessWidget {
  final String text;
  final TextStyle? style;
  final bool isRequired;

  const FieldLabel({
    super.key,
    required this.text,
    this.style,
    this.isRequired = false,
  });

  @override
  Widget build(BuildContext context) {
    if (!isRequired) {
      return Text(text, style: style);
    }

    // Text.rich, not RichText: RichText ignores the ambient text style, so
    // the label fell back to the platform font instead of the app's.
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: text, style: style),
          const TextSpan(
            text: ' *',
            style: TextStyle(
              color: StatusColors.red,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }
}
