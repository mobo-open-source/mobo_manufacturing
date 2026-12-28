import 'package:flutter/material.dart';

import 'mobo/mobo_theme.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hugeicons/hugeicons.dart';

import '../../globals.dart';
import 'dialog_heading.dart';
import '../utils/access_errors.dart';

export '../utils/access_errors.dart';

/// Displays a blocking "Access Denied" dialog.
///
/// Used whenever the server confirms the account cannot use the Manufacturing
/// app — either because the required `mrp` groups are missing or because the
/// account is a portal user. Set [isPortalUser] to show the portal-specific
/// explanation.
///
/// The button is [actionLabel] ("Back to Login" unless told otherwise). Flows
/// reached from inside the app — adding a second account from Configuration —
/// have no login screen to go back to, so they name where the button really
/// leads and pass [onClose], which runs after the dialog has been popped and
/// is where that navigation happens.
///
/// The dialog is blocking: the system back gesture does not dismiss it, so
/// [onClose] cannot be skipped and the user is never left on the form of an
/// account the app has just refused.
Future<void> showAccessDeniedDialog(
  BuildContext context, {
  bool isPortalUser = false,
  String actionLabel = 'Back to Login',
  VoidCallback? onClose,
}) {
  return showDialog(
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
              Expanded(
                child: Text(
                  isPortalUser
                      ? 'Access Denied — Portal User'
                      : 'Access Denied',
                  style: GoogleFonts.manrope(
                    fontWeight: FontWeight.bold,
                    fontSize: 20,
                    color: MoboTheme.textPrimaryOn(_isDark(dialogContext)),
                  ),
                ),
              ),
            ],
          ),
        ),
        content: Text(
          isPortalUser
              ? kPortalUserAccessDeniedMessage
              : kManufacturingAccessDeniedMessage,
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
