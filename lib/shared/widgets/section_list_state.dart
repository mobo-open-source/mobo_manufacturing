import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';

import 'mobo/mobo_theme.dart';

/// Heading of a list section inside a form card, as mobo Event's create form
/// (its "Ticket Information"): the title in bold 18 and, once the list has
/// items, a compact outlined "Add" button at its right end — the only add
/// action then. Leave [onAdd] null while the list is empty:
/// [EmptySectionState] carries the add button in that case.
class SectionHeader extends StatelessWidget {
  final String title;
  final VoidCallback? onAdd;

  const SectionHeader({super.key, required this.title, this.onAdd});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return SizedBox(
      height: 36,
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: MoboTheme.textPrimaryOn(isDark),
              ),
            ),
          ),
          if (onAdd != null)
            // Outlined like the app's secondary button, at the 12 radius of
            // the other buttons.
            Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppRadius.md),
                border: Border.all(color: MoboTheme.primaryColor, width: 1.5),
              ),
              child: Material(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(AppRadius.md),
                child: InkWell(
                  onTap: onAdd,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          HugeIcons.strokeRoundedAdd01,
                          size: 16,
                          color: MoboTheme.primaryColor,
                        ),
                        SizedBox(width: 4),
                        Text(
                          'Add',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: MoboTheme.primaryColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Gives a section's empty state the whole space the section has, so
/// [EmptySectionState] fills it instead of sitting against the top. It
/// scrolls only when the content is taller than that space (a small screen,
/// a large text size), so nothing is cut off. Give it a bounded height, e.g.
/// as the child of an `Expanded`.
class CenteredSectionBody extends StatelessWidget {
  final Widget child;

  const CenteredSectionBody({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: constraints.hasBoundedHeight ? constraints.maxHeight : 0,
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Empty list section, as mobo Event's: a bordered, softly filled box with a
/// grey icon, a bold title and a hint, then a grey "Add …" button.
///
/// [onAction] is null for an account that may not add to this list: the hint
/// and the button are left off, and only the icon and title remain.
class EmptySectionState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String actionLabel;
  final VoidCallback? onAction;

  /// A 40-tall button sized to its label and centred under the hint, instead
  /// of the 48-tall one that spans the box.
  final bool compactAction;

  const EmptySectionState({
    super.key,
    required this.icon,
    required this.title,
    required this.actionLabel,
    this.onAction,
    this.compactAction = true,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final muted = MoboTheme.secondaryLabelColor(isDark);

    final content = Container(
      width: double.infinity,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: MoboTheme.inputFill(isDark),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(
          color: isDark ? Colors.grey[700]! : Colors.grey[300]!,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 44, color: muted),
          const SizedBox(height: 16),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: MoboTheme.textPrimaryOn(isDark),
            ),
          ),
          if (onAction != null) ...[
            const SizedBox(height: 6),
            Text(
              'Tap "$actionLabel" to get started',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 14, color: muted),
            ),
            const SizedBox(height: 24),
            SizedBox(
              height: compactAction ? 40 : 48,
              // Null lets the Column hand the button loose width, so it sizes
              // to its label and sits centred.
              width: compactAction ? null : double.infinity,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  elevation: 0,
                  backgroundColor: isDark ? Colors.grey[700] : Colors.grey[500],
                  foregroundColor: Colors.white,
                  padding: compactAction
                      ? const EdgeInsets.symmetric(horizontal: 20)
                      : null,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                ),
                onPressed: onAction,
                icon: const Icon(
                  HugeIcons.strokeRoundedAdd01,
                  size: 20,
                  color: Colors.white,
                ),
                label: Text(
                  actionLabel,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );

    // In landscape a full-width box would span the window: capped and
    // centred there.
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    return SizedBox(
      width: double.infinity,
      child: landscape
          ? Align(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: content,
              ),
            )
          : content,
    );
  }
}
