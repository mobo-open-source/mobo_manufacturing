import 'package:flutter/material.dart';

import '../../core/colors/app_colors.dart';
import '../../core/navigation/global_keys.dart';
import '../utils/odoo_error.dart';

/// Defines supported snackbar visual categories.
/// Used to decide icon, color and semantic meaning.
enum SnackbarType { info, success, warning, error }

/// Custom snackbar utility with consistent styling, icons, and colors.
///
/// Features:
///   - Four types: info, success, warning, error
///   - Floating style with rounded corners
///   - Icon + title + message layout
///   - Dark/light mode aware colors
///   - Safe to call from anywhere (uses global ScaffoldMessenger key)
///   - Convenience methods: showSuccess, showError, showInfo, showWarning
///
/// Usage:
/// ```dart
/// CustomSnackbar.showSuccess(context, 'Profile updated!');
/// CustomSnackbar.showError(context, 'Failed to connect to server');
/// ```
class CustomSnackbar {
  /// Shows a custom snackbar with title, message, type, and optional duration.
  ///
  /// Uses global `scaffoldMessengerKey` to display even from non-widget contexts.
  /// Safe: checks mounted state and wraps in post-frame callback.
  static void show({
    required BuildContext context,
    required String title,
    required String message,
    SnackbarType type = SnackbarType.info,
    Duration duration = const Duration(seconds: 3),
  }) {
    // An error toast only ever shows readable text. Callers build messages
    // from exceptions in many places, and a raw one — a JSON payload, a
    // traceback, a stray `}]` — must never reach the screen.
    if (type == SnackbarType.error) {
      message = readableErrorText(message);
      duration = _timeToRead(message, duration);
    }

    try {
      // Prevent crashes if context is already unmounted
      if (!context.mounted) {
        return;
      }
      Theme.of(context);
    } catch (e) {
      return;
    }

    void tryShow() {
      try {
        final ScaffoldMessengerState? messenger =
            scaffoldMessengerKey.currentState;
        if (messenger == null || !messenger.mounted) {
          return;
        }

        BuildContext? themeCtx;
        try {
          themeCtx = navigatorKey.currentContext;
          if (themeCtx != null && themeCtx.mounted) {
            Theme.of(themeCtx);
          } else {
            themeCtx = null;
          }
        } catch (e) {
          themeCtx = null;
        }

        _showWithMessenger(messenger, themeCtx, title, message, type, duration);
      } catch (e) {
        // The app is closing: there is nowhere left to show it.
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => tryShow());
  }

  /// An error is read once and then acted on, so it stays up long enough to
  /// read: [minimum], or about 2.5s plus 45ms a character if that is longer,
  /// never more than 10s. A sentence from Odoo can run to a few lines, and the
  /// default 3s was gone before it was read.
  static Duration _timeToRead(String message, Duration minimum) {
    final reading = Duration(milliseconds: 2500 + message.length * 45);
    const longest = Duration(seconds: 10);
    final capped = reading > longest ? longest : reading;
    return capped > minimum ? capped : minimum;
  }

  static void _showWithMessenger(
    ScaffoldMessengerState messenger,
    BuildContext? themeContext,
    String title,
    String message,
    SnackbarType type,
    Duration duration,
  ) {
    try {
      if (!messenger.mounted) {
        return;
      }

      bool isDark = false;
      if (themeContext != null && themeContext.mounted) {
        try {
          isDark = Theme.of(themeContext).brightness == Brightness.dark;
        } catch (e) {
          isDark = false;
        }
      }
      final colors = _getColorsForType(type, isDark);

      if (!messenger.mounted) {
        return;
      }

      try {
        messenger.hideCurrentSnackBar();
      } catch (_) {
        // None was showing.
      }

      try {
        messenger.showSnackBar(
          SnackBar(
            content: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: colors.iconBackgroundColor,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(colors.icon, size: 16, color: colors.iconColor),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 14,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        message,
                        style: TextStyle(
                          fontSize: 12,
                          color: isDark ? Colors.grey[300] : Colors.grey[100],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            backgroundColor: colors.backgroundColor,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            duration: duration,
            elevation: 8,
          ),
        );
      } catch (_) {
        // No Scaffold on screen to show it in.
      }
    } catch (_) {
      // The messenger was disposed meanwhile.
    }
  }

  /// Internal helper: returns icon + colors for each snackbar type
  static _SnackbarColors _getColorsForType(SnackbarType type, bool isDark) {
    switch (type) {
      case SnackbarType.info:
        return _SnackbarColors(
          icon: Icons.info_outline,
          iconColor: Colors.blue[300]!,
          iconBackgroundColor: Colors.blue.withValues(alpha: 0.2),
          backgroundColor: isDark
              ? AppColors.infoBackgroundDark
              : AppColors.infoBackgroundLight,
        );
      case SnackbarType.success:
        return _SnackbarColors(
          icon: Icons.check_circle_outline,
          iconColor: Colors.green[300]!,
          iconBackgroundColor: Colors.green.withValues(alpha: 0.2),
          backgroundColor: isDark
              ? AppColors.successBackgroundDark
              : AppColors.successBackgroundLight,
        );
      case SnackbarType.warning:
        return _SnackbarColors(
          icon: Icons.warning_outlined,
          iconColor: Colors.orange[300]!,
          iconBackgroundColor: Colors.orange.withValues(alpha: 0.2),
          backgroundColor: isDark
              ? AppColors.warningBackgroundDark
              : AppColors.warningBackgroundLight,
        );
      case SnackbarType.error:
        return _SnackbarColors(
          icon: Icons.error_outline,
          iconColor: Colors.red[300]!,
          iconBackgroundColor: Colors.red.withValues(alpha: 0.2),
          backgroundColor: isDark
              ? AppColors.errorBackgroundDark
              : AppColors.errorBackgroundLight,
        );
    }
  }

  // ────────────────────────────────────────────────
  // Convenience methods (most common usage)
  // ────────────────────────────────────────────────
  static void showSuccess(BuildContext context, String message) {
    show(
      context: context,
      title: 'Success',
      message: message,
      type: SnackbarType.success,
    );
  }

  static void showError(BuildContext context, String message) {
    show(
      context: context,
      title: 'Error',
      message: message,
      type: SnackbarType.error,
    );
  }

  static void showInfo(BuildContext context, String message) {
    show(
      context: context,
      title: 'Info',
      message: message,
      type: SnackbarType.info,
    );
  }

  static void showWarning(BuildContext context, String message) {
    show(
      context: context,
      title: 'Warning',
      message: message,
      type: SnackbarType.warning,
    );
  }
}

/// Internal color/icon bundle for each snackbar type
class _SnackbarColors {
  final IconData icon;
  final Color iconColor;
  final Color iconBackgroundColor;
  final Color backgroundColor;

  _SnackbarColors({
    required this.icon,
    required this.iconColor,
    required this.iconBackgroundColor,
    required this.backgroundColor,
  });
}
