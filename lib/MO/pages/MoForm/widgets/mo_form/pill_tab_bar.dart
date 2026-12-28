import 'package:flutter/material.dart';

/// Segmented pill row that switches the tabs of the enclosing
/// [DefaultTabController].
///
/// A plain [TabBar] renders one shared indicator sliding across the tabs; what
/// the MO screens want instead is each tab as its own independent pill — filled
/// when selected, outlined when not — so this drives the controller directly
/// rather than using TabBar/Tab.
///
/// Shared by the MO detail form and the Create MO screen so the two switchers
/// cannot drift apart.
class PillTabBar extends StatelessWidget {
  /// Labels, in the same order as the [TabBarView] children. Its length must
  /// match the controller's.
  final List<String> tabs;

  const PillTabBar({super.key, required this.tabs});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final controller = DefaultTabController.of(context);

    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < tabs.length; i++) ...[
              if (i > 0) const SizedBox(width: 10),
              _PillTabButton(
                label: tabs[i],
                selected: controller.index == i,
                isDark: isDark,
                onTap: () => controller.animateTo(i),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _PillTabButton extends StatelessWidget {
  final String label;
  final bool selected;
  final bool isDark;
  final VoidCallback onTap;

  const _PillTabButton({
    required this.label,
    required this.selected,
    required this.isDark,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final activeColor = isDark ? Colors.white : Colors.black;

    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
        decoration: BoxDecoration(
          color: selected
              ? activeColor
              : (isDark ? Colors.grey[850] : Colors.white),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected
                ? activeColor
                : (isDark ? Colors.grey[700]! : Colors.grey[300]!),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: selected
                ? (isDark ? Colors.black : Colors.white)
                : (isDark ? Colors.white70 : Colors.black87),
          ),
        ),
      ),
    );
  }
}
