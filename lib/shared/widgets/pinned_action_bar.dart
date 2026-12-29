import 'package:flutter/material.dart';

import 'mobo/mobo_theme.dart';

/// The fixed footer that holds a form's Save / Create button, as mobo CRM's:
/// the surface colour with a soft shadow along its top edge, 16 at the sides
/// and bottom, 12 on top, clear of the system navigation area.
///
/// Used as a Scaffold's `bottomNavigationBar`, so the button stays pinned
/// under the scrolling fields.
class PinnedActionBar extends StatelessWidget {
  final Widget child;

  const PinnedActionBar({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      decoration: BoxDecoration(
        color: MoboTheme.surface(isDark),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 8,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: child,
        ),
      ),
    );
  }
}
