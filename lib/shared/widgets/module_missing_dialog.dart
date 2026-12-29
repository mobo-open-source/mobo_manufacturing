import 'package:flutter/material.dart';

import 'mobo/mobo_theme.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hugeicons/hugeicons.dart';

import 'dialog_heading.dart';
import '../../globals.dart';

/// Displays a blocking dialog for a server that doesn't have the required
/// "Manufacturing" module installed.
///
/// The button is [actionLabel] ("Back to Login" unless told otherwise).
/// [onClose] runs after the dialog has been popped — flows reached from inside
/// the app (adding a second account from Configuration) use it to return to
/// where the flow started instead of leaving the user on a form for a server
/// they cannot use. It has the same shape as `showAccessDeniedDialog`, so both
/// blocking dialogs of the login flow close the same way.
///
/// The system back gesture does not dismiss the dialog, so [onClose] cannot be
/// skipped.
Future<void> showModuleMissingDialog(
  BuildContext context, {
  String actionLabel = 'Back to Login',
  VoidCallback? onClose,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => PopScope(
      canPop: false,
      child: AlertDialog(
        backgroundColor: MoboTheme.surface(_isDark(dialogContext)),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        titlePadding: EdgeInsets.zero,
        contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
        actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
        title: DialogHeading(
          padding: const EdgeInsets.fromLTRB(24, 32, 24, 0),
          child: Row(
            children: [
              const HugeIcon(
                icon: HugeIcons.strokeRoundedAlertCircle,
                color: AppStyle.primaryColor,
                size: 24,
              ),
              const SizedBox(width: 12),
              Text(
                'Module Missing',
                style: GoogleFonts.manrope(
                  fontWeight: FontWeight.bold,
                  fontSize: 20,
                  color: MoboTheme.textPrimaryOn(_isDark(dialogContext)),
                ),
              ),
            ],
          ),
        ),
        content: Text(
          'The required "Manufacturing" module is not installed. Please '
          'contact your administrator to enable it.',
          style: GoogleFonts.manrope(
            fontSize: 15,
            color: MoboTheme.textSecondaryOn(_isDark(dialogContext)),
            height: 1.5,
          ),
        ),
        actions: [
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppStyle.primaryColor,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                padding: const EdgeInsets.symmetric(vertical: 14),
                elevation: 0,
              ),
              onPressed: () {
                Navigator.of(dialogContext).pop();
                onClose?.call();
              },
              child: Text(
                actionLabel,
                style: GoogleFonts.manrope(
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

bool _isDark(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark;
