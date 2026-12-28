import 'package:flutter/material.dart';

/// What an MO sub-page (Overview, Inventory Moves, Traceability) shows in place
/// of its table when loading failed: just the message, centred.
///
/// The message is already readable text (see `odooErrorMessage`), so there is
/// no "Error:" label and nothing technical around it.
class MoPageError extends StatelessWidget {
  final String message;

  const MoPageError(this.message, {super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.error_outline_rounded,
              size: 36,
              color: isDark ? Colors.white38 : Colors.grey.shade400,
            ),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 15,
                height: 1.4,
                color: isDark ? Colors.white70 : Colors.grey.shade700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
