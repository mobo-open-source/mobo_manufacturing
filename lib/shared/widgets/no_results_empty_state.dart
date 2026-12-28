import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';

import '../../core/colors/app_colors.dart';

/// The empty state of every list screen, as in mobo CRM: the ghost animation,
/// a message and, when a search, filter or group-by is what emptied the list,
/// a "Clear All Filters" button.
///
/// A 220px animation, a bold 18px title under it, a grey subtitle and the
/// button, centred horizontally and 120px from the top of the list.
///
/// It scrolls (always, even when it fits), so a `RefreshIndicator` around it
/// can still be pulled on an empty list; pass [scrollable] false to place it
/// inside a list that already scrolls.
class NoResultsEmptyState extends StatelessWidget {
  /// The title when nothing narrows the list (e.g. "No work orders found").
  final String emptyTitle;

  /// A line under [emptyTitle] when nothing narrows the list, such as how to
  /// add the first record.
  final String? emptyMessage;

  /// A search, filter or group-by emptied the list: shows the "No results
  /// found" wording and the way out.
  final bool showClearFilters;

  /// Resets the search, the filters and the group-by.
  final VoidCallback? onClearFilters;

  final bool scrollable;

  const NoResultsEmptyState({
    super.key,
    required this.emptyTitle,
    this.emptyMessage,
    this.showClearFilters = false,
    this.onClearFilters,
    this.scrollable = true,
  });

  /// A phone in landscape is only ~300-400dp tall, so the animation shrinks
  /// and the top gap goes, leaving room for the message and the button.
  static const double _shortScreenHeight = 500;

  @override
  Widget build(BuildContext context) {
    final short = MediaQuery.sizeOf(context).height < _shortScreenHeight;
    final illustration = short ? 130.0 : 220.0;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final message = showClearFilters
        ? 'Try adjusting your filters or group by'
        : emptyMessage;

    final content = Padding(
      padding: EdgeInsets.only(top: short ? 0 : 120, bottom: 24),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: illustration,
              child: Lottie.asset(
                'assets/empty_ghost.json',
                width: illustration,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Text(
                showClearFilters ? 'No results found' : emptyTitle,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: isDark ? Colors.white : const Color(0xFF101010),
                ),
              ),
            ),
            if (message != null) ...[
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  message,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 14,
                    color: isDark ? Colors.white60 : Colors.black54,
                  ),
                ),
              ),
            ],
            if (showClearFilters) ...[
              SizedBox(height: short ? 12 : 20),
              ClearAllFiltersButton(onPressed: onClearFilters),
            ],
          ],
        ),
      ),
    );

    if (!scrollable) return content;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [content],
    );
  }
}

/// The outlined action under an empty or error state ("Clear All Filters",
/// "Retry"): Mobo border (1.5) and bold 16 text in both themes, 48px tall,
/// radius 12.
class MoboOutlinedAction extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;

  const MoboOutlinedAction({
    super.key,
    required this.label,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 48,
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.primary,
          side: const BorderSide(color: AppColors.primary, width: 1.5),
          padding: const EdgeInsets.symmetric(horizontal: 24),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        child: Text(
          label,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
      ),
    );
  }
}

/// The action of a list's "No results found" state: clears the filters, the
/// search and the group-by together.
class ClearAllFiltersButton extends StatelessWidget {
  final VoidCallback? onPressed;

  const ClearAllFiltersButton({super.key, required this.onPressed});

  @override
  Widget build(BuildContext context) =>
      MoboOutlinedAction(label: 'Clear All Filters', onPressed: onPressed);
}

/// The action of a "Something went wrong" state: loads the screen again.
class RetryButton extends StatelessWidget {
  final VoidCallback? onPressed;

  const RetryButton({super.key, required this.onPressed});

  @override
  Widget build(BuildContext context) =>
      MoboOutlinedAction(label: 'Retry', onPressed: onPressed);
}
