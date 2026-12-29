import 'package:flutter/material.dart';

import '../../core/colors/app_colors.dart';
import 'mobo/mobo_loader.dart';
import 'mobo/mobo_theme.dart';

/// A utility class that provides consistent button styles for dialog boxes.
///
/// This class contains static methods to create three types of dialog buttons:
/// - **Success button** (primary action - filled)
/// - **Cancel button** (secondary action - outlined)
/// - **Negative button** (destructive action - subtle outlined)
///
/// All buttons automatically adapt to light and dark themes and follow the app's
/// design system with consistent border radius, typography, and colors.
class DialogButtonStyle {
  /// Space between a button's edge and its label, so a long label never
  /// touches the border.
  static const double horizontalPadding = 16;

  /// Every dialog button is at least this tall, so a pair always lines up.
  static const double minHeight = 48;

  /// Creates a prominent success/primary button suitable for affirmative actions
  /// such as "Save", "Confirm", "Yes", "Submit", etc.
  ///
  /// Brand fill with white text in both themes, as every Mobo app: what is
  /// Mobo in light mode stays Mobo in dark mode. Disabled, it is the app's
  /// grey disabled fill (lighter in light mode) with white text.
  ///
  /// While [busy] it keeps its colours, ignores taps and shows the wave
  /// loader before [busyLabel] ("Deleting...") — the request runs in the
  /// button, not in a dialog over the screen.
  static Widget successButton({
    required BuildContext context,
    required VoidCallback? onPressed,
    required String title,
    bool busy = false,
    String? busyLabel,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isEnabled = onPressed != null || busy;
    const busyForeground = Colors.white;
    final background = isEnabled
        ? AppColors.primary
        : MoboTheme.disabledButtonFillOn(isDark);
    const foreground = Colors.white;

    return ElevatedButton(
      // Off while busy, but drawn in its usual colours.
      onPressed: busy ? null : onPressed,
      style: ElevatedButton.styleFrom(
        elevation: 0,
        minimumSize: const Size(0, minHeight),
        padding: const EdgeInsets.symmetric(
          horizontal: horizontalPadding,
          vertical: 12,
        ),
        backgroundColor: background,
        foregroundColor: foreground,
        disabledBackgroundColor: background,
        disabledForegroundColor: foreground,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      child: busy
          ? ButtonLoading(
              label: busyLabel ?? title,
              color: busyForeground,
              fontSize: 16,
              loaderSize: 22,
            )
          : Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
    );
  }

  /// Creates a subtle negative/destructive button (e.g., "Delete", "Remove", "No").
  ///
  /// The app's outlined button: a 1.5px brand border and brand text on no
  /// fill, the same in both themes.
  static Widget negativeButton({
    required BuildContext context,
    required VoidCallback? onPressed,
    required String title,
  }) {
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, minHeight),
        padding: const EdgeInsets.symmetric(
          horizontal: horizontalPadding,
          vertical: 12,
        ),
        foregroundColor: AppColors.primary,
        backgroundColor: Colors.transparent,
        side: const BorderSide(color: AppColors.primary, width: 1.5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      child: Text(
        title,
        textAlign: TextAlign.center,
        style: TextStyle(
          color: AppColors.primary,
          fontWeight: FontWeight.w500,
          fontSize: 16,
        ),
      ),
    );
  }
}
