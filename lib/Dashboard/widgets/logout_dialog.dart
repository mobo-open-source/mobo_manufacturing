import 'package:flutter/material.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import '../../globals.dart';
import '../../shared/widgets/mobo/mobo_loader.dart';
import '../../LoginPage/services/storage_service.dart';
import '../../core/session/account_switcher.dart';
import '../../shared/widgets/snackbar.dart';
import '../../shared/widgets/dialog_heading.dart';
import '../services/app_bootstrapper.dart';
import '../../shared/widgets/mobo/mobo_theme.dart';

/// Logout confirmation dialog.
///
/// Features:
/// • Confirms user logout action
/// • Shows the wait in its own Log Out button (no separate loading card)
/// • Clears SharedPreferences session data (preserving onboarding flags)
/// • Stops background services
/// • Clears offline Hive database data
/// • Navigates user back to login screen
class LogoutDialog extends StatefulWidget {
  /// Storage service used for managing session/local storage.
  final StorageService storageService;

  const LogoutDialog({super.key, required this.storageService});

  @override
  State<LogoutDialog> createState() => _LogoutDialogState();
}

class _LogoutDialogState extends State<LogoutDialog> {
  /// True once Log Out is confirmed: the Log Out button then shows its loader,
  /// Cancel is off, and the dialog can no longer be dismissed.
  bool isLogoutLoading = false;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    /// One dialog: its Log Out button carries the wait. Back and a tap on the
    /// scrim are ignored while logging out: popping this dialog would dispose
    /// it with the logout still running (see [_performLogout]).
    return PopScope(
      canPop: !isLogoutLoading,
      child: _buildConfirmation(context, isDark),
    );
  }

  /// The "Confirm Logout" question with its Cancel and Log Out buttons.
  Widget _buildConfirmation(BuildContext context, bool isDark) {
    return AlertDialog(
      backgroundColor: MoboTheme.surface(isDark),
      titlePadding: EdgeInsets.zero,
      title: DialogHeading(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              "Confirm Logout",
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: isDark ? Colors.white : Colors.black,
                fontSize: 18,
              ),
            ),
          ],
        ),
      ),

      /// Confirmation message content.
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(height: 15),
          Text(
            'Are you sure you want to log out? Your session will be ended.',
            style: TextStyle(fontWeight: FontWeight.normal, fontSize: 18),
          ),
        ],
      ),

      /// Dialog action buttons.
      actions: [
        Row(
          children: [
            /// Cancel button — closes dialog.
            Expanded(
              child: ElevatedButton(
                onPressed: isLogoutLoading
                    ? null
                    : () {
                        Navigator.pop(context);
                      },
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppStyle.primaryColor,
                  backgroundColor: Colors.transparent,
                  // This is really an ElevatedButton styled to look outlined,
                  // so its default elevated-button shadow has to be zeroed
                  // out explicitly — OutlinedButton.styleFrom() alone doesn't
                  // touch it.
                  elevation: 0,
                  side: BorderSide(color: AppStyle.primaryColor),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8.0),
                  ),
                ),
                child: Text(
                  "Cancel",
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: AppStyle.primaryColor,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),

            /// Logout button — triggers logout process.
            Expanded(
              child: ElevatedButton(
                /// This dialog is deliberately *not* popped here. Popping it
                /// first disposes this State while the logout is still running,
                /// after which its context is dead: the trailing `setState`
                /// threw, and every `context.mounted` guard inside
                /// [_performLogout] silently skipped its block — so the app
                /// state was never reset. The button shows the loader instead,
                /// and the final `pushNamedAndRemoveUntil`
                /// clears it along with everything else.
                onPressed: isLogoutLoading
                    ? null
                    : () => _performLogout(context),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppStyle.primaryColor,
                  foregroundColor: Colors.white,
                  // Brand with the white loader while logging out, not the
                  // grey of a disabled button.
                  disabledBackgroundColor: AppStyle.primaryColor,
                  disabledForegroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 12,
                  ),
                  elevation: 0,
                ),
                child: isLogoutLoading
                    ? const ButtonLoading(
                        label: 'Logging out...',
                        fontSize: 14,
                        loaderSize: 20,
                      )
                    : const Text(
                        'Log Out',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// Performs complete logout flow.
  ///
  /// Steps:
  /// 1. Puts the Log Out button into its loading state
  /// 2. Clears the loaded blocs/providers, which outlive the navigation below
  /// 3. Stops background services
  /// 4. Clears the session, account preferences and Hive offline data
  /// 5. Navigates to login screen
  Future<void> _performLogout(BuildContext context) async {
    setState(() => isLogoutLoading = true);

    await Future.delayed(const Duration(seconds: 2));

    if (!context.mounted) return;

    /// Clear the widget tree's state first. Every list bloc and provider is
    /// registered above the navigator, so the navigation below does not dispose
    /// them — leaving this out means whoever logs in next is briefly shown this
    /// user's manufacturing orders, work orders and scrap.
    AppBootstrapper.resetAppState(context);

    /// Stop the background sync before the session it relies on disappears.
    await stopBackgroundService();

    /// Ends the session and clears the account's preferences, cached Odoo
    /// client, in-memory timers and offline Hive boxes in one place. Device
    /// preferences (theme, motion, onboarding, server history) are preserved.
    await AccountSwitcher.signOut();

    if (!context.mounted) return;

    /// Clears the whole stack — this dialog included — and lands on the login
    /// screen. No `setState` follows:
    /// this widget is gone by the time the frame is built.
    Navigator.pushNamedAndRemoveUntil(context, '/login', (route) => false);
    CustomSnackbar.showSuccess(context, 'Logged out successfully');
  }

  /// Stops Flutter background service if running.
  Future<void> stopBackgroundService() async {
    final service = FlutterBackgroundService();
    final isRunning = await service.isRunning();

    if (isRunning) {
      service.invoke('stopService');
      await Future.delayed(const Duration(seconds: 1));
    } else {}
  }
}
