import 'package:flutter/material.dart';

import '../../core/colors/app_colors.dart';
import 'mobo/mobo_theme.dart';

/// A reusable card-style tile designed specifically for use inside
/// [CustomKanbanBoard].
///
/// Provides a consistent look for Kanban items with built-in support for:
/// - Custom content ([child])
/// - An optional [footer] row along the bottom of the card
/// - An optional context menu in the top-right corner ([menuItems])
/// - Dark mode support
///
/// The tile is wrapped in an [InkWell] for tap gestures.
class CustomKanbanTile extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;

  /// Rendered under [child], separated by 12px — status bullets, chips, etc.
  final Widget? footer;

  /// Entries of the top-right popup menu. The menu is hidden when empty.
  final List<PopupMenuEntry<String>> menuItems;
  final ValueChanged<String>? onSelected;

  const CustomKanbanTile({
    super.key,
    required this.child,
    this.onTap,
    this.footer,
    this.menuItems = const [],
    this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hasMenu = menuItems.isNotEmpty;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          // As mobo CRM's kanban cards: grey[850] on the #1E1E1E column in
          // dark mode with a grey[700] hairline, white with grey[200] in light.
          color: isDark ? Colors.grey[850] : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isDark ? Colors.grey[700]! : Colors.grey[200]!,
          ),
        ),
        child: Stack(
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  // Keeps the content clear of the corner menu.
                  padding: EdgeInsets.only(right: hasMenu ? 24 : 0),
                  child: child,
                ),
                if (footer != null) ...[const SizedBox(height: 12), footer!],
              ],
            ),
            if (hasMenu)
              Positioned(
                top: -8,
                right: -8,
                child: PopupMenuButton<String>(
                  offset: const Offset(0, 28),
                  color: isDark ? MoboTheme.darkPopupSurface : Colors.white,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                  icon: Icon(
                    Icons.more_vert,
                    size: 16,
                    color: isDark ? Colors.white70 : AppColors.textPrimary,
                  ),
                  onSelected: onSelected,
                  itemBuilder: (context) => menuItems,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
