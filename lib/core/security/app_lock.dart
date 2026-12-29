import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../LoginPage/models/auth_model.dart';
import '../navigation/unfocus.dart';
import 'biometric_service.dart';

/// The App Lock while the app is running: leaving the app locks it, and coming
/// back asks for the biometrics or the device password again.
///
/// The cold start has its own prompt, before anything is loaded
/// (`AuthController.handleAuthentication`). Here a screen is already open, so
/// it is covered ([AppLockGate]) rather than closed: whatever was typed is
/// still there once the lock is passed.
class AppLock extends ChangeNotifier with WidgetsBindingObserver {
  AppLock({BiometricService? biometrics, this.onReturned, this.now = _clock})
    : _biometrics = biometrics ?? BiometricService();

  static DateTime _clock() => DateTime.now();

  /// How long the camera or a file picker the app opened may take before the
  /// app locks behind it after all.
  static const Duration errandLimit = Duration(minutes: 2);

  static int _errands = 0;

  final BiometricService _biometrics;

  /// Called each time the user is back in the app — after the lock, if any.
  final VoidCallback? onReturned;

  final DateTime Function() now;

  DateTime? _leftAt;
  bool _onErrand = false;
  bool _locked = false;
  bool _failed = false;
  Future<void> _locking = Future<void>.value();

  /// Whether the app is covered until the user has authenticated.
  bool get isLocked => _locked;

  /// Whether the last prompt was failed, dismissed or could not be shown.
  bool get hasFailed => _failed;

  /// Runs [action], which opens the camera, a file picker or a save dialog.
  /// The user is still using this app then, so coming back does not lock it.
  static Future<T> errand<T>(Future<T> Function() action) async {
    _errands++;
    try {
      return await action();
    } finally {
      _errands--;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      // The device password screen is another activity on older phones, and
      // leaving for it is not leaving the app.
      if (BiometricService.isPrompting) return;
      _leftAt ??= now();
      _onErrand = _errands > 0;
      if (!_onErrand) _locking = _lock();
    } else if (state == AppLifecycleState.resumed) {
      _comeBack();
    }
  }

  Future<void> _comeBack() async {
    final leftAt = _leftAt;
    if (leftAt == null) return;
    _leftAt = null;
    if (_onErrand && now().difference(leftAt) > errandLimit) {
      _locking = _lock();
    }
    await _locking;
    if (_locked) {
      await unlock();
    } else {
      onReturned?.call();
    }
  }

  /// Covers the app if the user has App Lock on and is signed in.
  Future<void> _lock() async {
    if (_locked) return;
    final prefs = await SharedPreferences.getInstance();
    if (!(prefs.getBool('isLoggedIn') ?? false)) return;
    if (!await _biometrics.isEnabled()) return;
    _locked = true;
    _failed = false;
    unfocusCurrentField();
    // Back is answered by Android itself while locked (it leaves the app),
    // so it cannot close the screen underneath.
    SystemNavigator.setFrameworkHandlesBack(false);
    notifyListeners();
  }

  /// Asks the user to authenticate, and uncovers the app when they do.
  Future<void> unlock() async {
    final result = await _biometrics.unlock();
    if (!_locked) return;
    // `unavailable`: the phone has no screen lock any more, so there is nothing
    // to ask for and the lock has been switched off (see BiometricService).
    _failed =
        result != AuthenticationResult.success &&
        result != AuthenticationResult.unavailable;
    if (!_failed) {
      _locked = false;
      SystemNavigator.setFrameworkHandlesBack(true);
    }
    notifyListeners();
    if (!_failed) onReturned?.call();
  }

  /// Where Android still sends Back to the app, it does nothing while locked.
  @override
  Future<bool> didPopRoute() async => _locked;
}

/// Covers [child] — every screen and dialog of the app — while [lock] is on.
class AppLockGate extends StatelessWidget {
  const AppLockGate({super.key, required this.lock, required this.child});

  final AppLock lock;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: lock,
      child: child,
      builder: (context, child) => Stack(
        fit: StackFit.expand,
        children: [
          ExcludeFocus(
            excluding: lock.isLocked,
            child: ExcludeSemantics(excluding: lock.isLocked, child: child),
          ),
          if (lock.isLocked) _LockCover(lock: lock),
        ],
      ),
    );
  }
}

class _LockCover extends StatelessWidget {
  const _LockCover({required this.lock});

  final AppLock lock;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.scaffoldBackgroundColor,
      child: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.lock_outline,
                  size: 48,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(height: 16),
                Text('App locked', style: theme.textTheme.titleLarge),
                const SizedBox(height: 8),
                Text(
                  lock.hasFailed
                      ? 'You were not recognised. Try again to continue.'
                      : 'Authenticate to continue.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: lock.unlock,
                  child: const Text('Unlock'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
