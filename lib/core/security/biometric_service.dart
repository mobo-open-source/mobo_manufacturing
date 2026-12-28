import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:local_auth/error_codes.dart' as auth_error;
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../LoginPage/models/auth_model.dart';

/// How an attempt to switch the App Lock on ended.
enum BiometricEnableResult {
  /// Authenticated; the lock is now on.
  enabled,

  /// No biometric hardware, or nothing enrolled on it.
  unsupported,

  /// Only weak biometrics (e.g. camera face unlock) are available, which are
  /// not accepted for a lock.
  weakOnly,

  /// The user cancelled or failed the prompt.
  failed,

  /// The platform call threw.
  error,
}

/// The App Lock: a device-credential gate shown when the app opens, and when
/// the user comes back to it (`AppLock`).
///
/// On iOS, Face ID is offered only because `ios/Runner/Info.plist` carries
/// `NSFaceIDUsageDescription`. Without that key iOS never asks for Face ID
/// permission and the same prompt silently falls back to the device passcode —
/// which is why the lock used to ask only for the PIN.
///
/// The prompt takes the device's biometrics (fingerprint / face) *or* its
/// screen-lock credential (PIN, pattern or password), so a user whose
/// fingerprint is not recognised — or who has none enrolled — can still get in
/// with the password. Both prompts therefore pass `biometricOnly: false`.
///
/// The on/off choice lives in `SharedPreferences` under [prefsKey]. It survives
/// an account switch, but not a sign-out: logging out turns the lock off, so
/// the next person to sign in starts without it.
class BiometricService {
  BiometricService({LocalAuthentication? auth})
    : _auth = auth ?? LocalAuthentication();

  /// Preference key holding whether the App Lock is on.
  static const String prefsKey = 'biometricEnabled';

  final LocalAuthentication _auth;

  static int _prompts = 0;
  static Future<AuthenticationResult>? _unlocking;

  /// Whether a prompt is on screen. The device password one can send the app to
  /// the background, which is not the user leaving it.
  static bool get isPrompting => _prompts > 0;

  Future<bool> _prompt(String reason) async {
    _prompts++;
    try {
      return await _auth.authenticate(
        localizedReason: reason,
        options: const AuthenticationOptions(
          biometricOnly: false,
          stickyAuth: true,
        ),
      );
    } finally {
      _prompts--;
    }
  }

  /// Whether the user has switched the App Lock on.
  Future<bool> isEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(prefsKey) ?? false;
  }

  /// Switches the App Lock off.
  Future<void> disable() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(prefsKey, false);
  }

  /// Whether the device can lock the app at all: it has a biometric enrolled
  /// or a screen lock (PIN, pattern, password) set.
  Future<bool> isSupported() => _auth.isDeviceSupported();

  /// Whether the device offers only weak biometrics (e.g. face unlock without
  /// strong hardware security).
  Future<bool> isWeakOnly() async {
    try {
      final available = await _auth.getAvailableBiometrics();
      return available.contains(BiometricType.weak) &&
          !available.contains(BiometricType.strong);
    } catch (_) {
      return false;
    }
  }

  /// What the lock is opened with on this device, for the Settings text:
  /// "Face ID", "Touch ID", "your fingerprint"… — or null when no biometric is
  /// enrolled and only the device passcode can open it.
  Future<String?> biometricLabel() async {
    try {
      return describeBiometrics(
        await _auth.getAvailableBiometrics(),
        apple:
            defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.macOS,
      );
    } catch (_) {
      return null;
    }
  }

  /// The name of the biometric in [types] the prompt will ask for.
  static String? describeBiometrics(
    List<BiometricType> types, {
    required bool apple,
  }) {
    if (types.contains(BiometricType.face)) {
      return apple ? 'Face ID' : 'face unlock';
    }
    if (types.contains(BiometricType.fingerprint)) {
      return apple ? 'Touch ID' : 'your fingerprint';
    }
    if (types.contains(BiometricType.iris)) return 'iris unlock';
    // Android reports a class rather than a kind on some devices.
    if (types.contains(BiometricType.strong)) return 'your fingerprint';
    return null;
  }

  /// Checks the device can lock the app, asks the user to authenticate (with a
  /// biometric or the device password), and only then turns the lock on.
  Future<BiometricEnableResult> enable() async {
    try {
      if (!await isSupported()) return BiometricEnableResult.unsupported;
      if (await isWeakOnly()) return BiometricEnableResult.weakOnly;

      final authenticated = await _prompt('Authenticate to turn on App Lock');
      if (!authenticated) return BiometricEnableResult.failed;

      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(prefsKey, true);
      return BiometricEnableResult.enabled;
    } catch (_) {
      return BiometricEnableResult.error;
    }
  }

  /// Prompts the user to unlock the app, with a biometric or — through the
  /// prompt's own "use password" option — the device PIN, pattern or password.
  ///
  /// Returns:
  /// • [AuthenticationResult.success] → unlocked
  /// • [AuthenticationResult.failure] → the prompt was failed or dismissed
  /// • [AuthenticationResult.unavailable] → the device has neither a biometric
  ///   nor a screen lock to ask for, so the lock has been switched off
  /// • [AuthenticationResult.error] → the platform call threw
  ///
  /// A lock turned on while the phone had a screen lock outlives that screen
  /// lock: remove the phone's PIN or fingerprint and there is nothing left to
  /// ask for, so every unlock would fail and the user could never get in.
  /// The lock is switched off instead (Settings shows it off), as if the user
  /// had turned it off with the phone's.
  ///
  /// Asking again while the prompt is open waits for that prompt: the platform
  /// refuses a second one.
  Future<AuthenticationResult> unlock() {
    final open = _unlocking;
    if (open != null) return open;

    late final Future<AuthenticationResult> attempt;
    attempt = _unlock().whenComplete(() {
      if (identical(_unlocking, attempt)) _unlocking = null;
    });
    return _unlocking = attempt;
  }

  Future<AuthenticationResult> _unlock() async {
    try {
      if (!await _auth.isDeviceSupported()) return _noDeviceLock();

      final ok = await _prompt('Authenticate to unlock the app');
      return ok ? AuthenticationResult.success : AuthenticationResult.failure;
    } on PlatformException catch (e) {
      // Some phones only say there is no screen lock once the prompt is asked
      // for.
      if (e.code == auth_error.passcodeNotSet ||
          e.code == auth_error.notAvailable) {
        return _noDeviceLock();
      }
      return AuthenticationResult.error;
    } catch (_) {
      return AuthenticationResult.error;
    }
  }

  /// Switches the lock off on a device that no longer has anything to unlock
  /// it with — see [unlock].
  Future<AuthenticationResult> _noDeviceLock() async {
    await disable();
    return AuthenticationResult.unavailable;
  }
}
