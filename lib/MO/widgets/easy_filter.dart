import 'package:flutter/material.dart';

/// Horizontal filter bar for quick status filtering.
///
/// Contains filter chips for high-level inventory stages (Raw Materials, WIP,
/// Finished Goods). The List / Kanban / Calendar / Graph switcher lives in
/// [ListKanbanHeaderWidget] above this bar.
///
/// Responsive font size based on screen width.
class EasyFilterBar extends StatelessWidget {
  final String? selectedStatus;
  final Function(String?) onSelected;

  const EasyFilterBar({
    super.key,
    required this.selectedStatus,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final statuses = ["Raw Materials", "Work in Progress", "Finished Goods"];

    // Responsive font sizing based on screen width
    final screenWidth = MediaQuery.of(context).size.width;
    double fontSize;
    if (screenWidth < 450) {
      fontSize = 11;
    } else if (screenWidth < 600) {
      fontSize = 13;
    } else if (screenWidth < 900) {
      fontSize = 15;
    } else {
      fontSize = 17;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            // Status filter chips
            for (int i = 0; i < statuses.length; i++) ...[
              _FilterChip(
                label: statuses[i],
                isSelected: selectedStatus == statuses[i],
                fontSize: fontSize,
                theme: theme,
                onTap: () => onSelected(
                  selectedStatus == statuses[i] ? null : statuses[i],
                ),
              ),
              if (i != statuses.length - 1) const SizedBox(width: 8),
            ],
          ],
        ),
      ),
    );
  }
}

/// Reusable chip widget for status filters (toggle on/off)
class _FilterChip extends StatelessWidget {
  final String label;
  final bool isSelected;
  final double fontSize;
  final ThemeData theme;
  final VoidCallback onTap;

  const _FilterChip({
    required this.label,
    required this.isSelected,
    required this.fontSize,
    required this.theme,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Container(
      decoration: BoxDecoration(
        color: isSelected
            ? (isDark ? Colors.grey[800] : Colors.black)
            : Colors.white,
        borderRadius: BorderRadius.circular(25),
        border: Border.all(
          color: isSelected ? Colors.black : Colors.grey[300]!,
          width: 1,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(25),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Text(
            label,
            style: TextStyle(
              fontSize: fontSize,
              fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
              color: isSelected ? Colors.white : Colors.black,
            ),
          ),
        ),
      ),
    );
  }
}
