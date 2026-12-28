import 'package:flutter/material.dart';

import '../../shared/widgets/mobo/mobo_theme.dart';
import '../../shared/widgets/no_results_empty_state.dart' show RetryButton;

/// What an MO sub-page (Overview, Inventory Moves, Traceability) or a tab of the
/// order (Components, Work Orders) shows in place of its table when loading
/// failed: the message, centred, under a [title] and above a Retry button when
/// those are given.
///
/// The message is already readable text (see `odooErrorMessage`), so there is
/// no "Error:" label and nothing technical around it.
class MoPageError extends StatelessWidget {
  final String message;

  /// What could not be loaded ("Could not load the components").
  final String? title;

  /// Loads it again; without it there is no Retry button.
  final VoidCallback? onRetry;

  const MoPageError(this.message, {super.key, this.title, this.onRetry});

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
            if (title != null) ...[
              Text(
                title!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: isDark ? Colors.white : Colors.black87,
                ),
              ),
              const SizedBox(height: 4),
            ],
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: title == null ? 15 : 13,
                height: 1.4,
                color: isDark ? Colors.white70 : Colors.grey.shade700,
              ),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 14),
              RetryButton(onPressed: onRetry),
            ],
          ],
        ),
      ),
    );
  }
}

/// [MoPageError] for a tab of the order: the same soft panel the tab's empty
/// state sits in, scrolling when Odoo's reason is long.
class MoSectionError extends StatelessWidget {
  final String title;
  final String message;
  final VoidCallback? onRetry;

  const MoSectionError({
    super.key,
    required this.title,
    required this.message,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      width: double.infinity,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.05)
            : Colors.grey.shade100,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? Colors.white12 : Colors.grey.shade300,
        ),
      ),
      child: SingleChildScrollView(
        child: MoPageError(message, title: title, onRetry: onRetry),
      ),
    );
  }
}

/// The notice above an order whose last reload failed: what is shown is what
/// was loaded before, so it stays on screen, but it may no longer be true.
class MoOutOfDateNotice extends StatelessWidget {
  final VoidCallback? onRetry;

  const MoOutOfDateNotice({super.key, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final color = StatusColors.warningText(isDark);

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
      decoration: BoxDecoration(
        color: StatusColors.warningFill(isDark),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: StatusColors.warningBorder(isDark)),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Could not refresh this order. What is shown may be out of date.',
              style: TextStyle(fontSize: 13, color: color),
            ),
          ),
          TextButton(
            onPressed: onRetry,
            style: TextButton.styleFrom(foregroundColor: color),
            child: const Text(
              'Retry',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }
}
