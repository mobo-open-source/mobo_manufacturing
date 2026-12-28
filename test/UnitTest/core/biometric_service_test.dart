import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:local_auth/error_codes.dart' as auth_error;
import 'package:local_auth/local_auth.dart';
import 'package:mobo_manufacturing_app/LoginPage/models/auth_model.dart';
import 'package:mobo_manufacturing_app/core/security/biometric_service.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockLocalAuth extends Mock implements LocalAuthentication {}

/// The App Lock asks the device, not the user's fingerprint alone: the prompt
/// must also take the device PIN / pattern / password, so someone whose
/// fingerprint is not read — or who has none enrolled — can still get in.
void main() {
  late _MockLocalAuth auth;
  late BiometricService service;

  setUpAll(() {
    registerFallbackValue(const AuthenticationOptions());
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    auth = _MockLocalAuth();
    service = BiometricService(auth: auth);
    when(() => auth.isDeviceSupported()).thenAnswer((_) async => true);
    when(() => auth.getAvailableBiometrics()).thenAnswer(
      (_) async => [BiometricType.fingerprint, BiometricType.strong],
    );
  });

  void authenticateReturns(bool value) => when(
    () => auth.authenticate(
      localizedReason: any(named: 'localizedReason'),
      options: any(named: 'options'),
    ),
  ).thenAnswer((_) async => value);

  /// The options the last prompt was shown with.
  AuthenticationOptions promptOptions() =>
      verify(
            () => auth.authenticate(
              localizedReason: any(named: 'localizedReason'),
              options: captureAny(named: 'options'),
            ),
          ).captured.single
          as AuthenticationOptions;

  group('unlock', () {
    test('lets the device password in, next to the fingerprint', () async {
      authenticateReturns(true);

      expect(await service.unlock(), AuthenticationResult.success);
      expect(promptOptions().biometricOnly, isFalse);
    });

    test('a failed or dismissed prompt is a failure', () async {
      authenticateReturns(false);

      expect(await service.unlock(), AuthenticationResult.failure);
    });

    test(
      'a device with no fingerprint and no screen lock is unavailable',
      () async {
        when(() => auth.isDeviceSupported()).thenAnswer((_) async => false);

        expect(await service.unlock(), AuthenticationResult.unavailable);
        verifyNever(
          () => auth.authenticate(
            localizedReason: any(named: 'localizedReason'),
            options: any(named: 'options'),
          ),
        );
      },
    );

    test('a phone whose lock was removed switches App Lock off instead of '
        'locking the user out', () async {
      SharedPreferences.setMockInitialValues({BiometricService.prefsKey: true});
      when(() => auth.isDeviceSupported()).thenAnswer((_) async => false);

      expect(await service.unlock(), AuthenticationResult.unavailable);
      expect(await service.isEnabled(), isFalse);
    });

    for (final code in [auth_error.passcodeNotSet, auth_error.notAvailable]) {
      test('the prompt reporting $code also switches App Lock off', () async {
        SharedPreferences.setMockInitialValues({
          BiometricService.prefsKey: true,
        });
        when(
          () => auth.authenticate(
            localizedReason: any(named: 'localizedReason'),
            options: any(named: 'options'),
          ),
        ).thenThrow(PlatformException(code: code));

        expect(await service.unlock(), AuthenticationResult.unavailable);
        expect(await service.isEnabled(), isFalse);
      });
    }

    test('a failed prompt keeps App Lock on', () async {
      SharedPreferences.setMockInitialValues({BiometricService.prefsKey: true});
      authenticateReturns(false);

      expect(await service.unlock(), AuthenticationResult.failure);
      expect(await service.isEnabled(), isTrue);
    });

    test('a locked-out prompt keeps App Lock on', () async {
      SharedPreferences.setMockInitialValues({BiometricService.prefsKey: true});
      when(
        () => auth.authenticate(
          localizedReason: any(named: 'localizedReason'),
          options: any(named: 'options'),
        ),
      ).thenThrow(PlatformException(code: auth_error.lockedOut));

      expect(await service.unlock(), AuthenticationResult.error);
      expect(await service.isEnabled(), isTrue);
    });

    test('a platform error is reported, not thrown', () async {
      when(
        () => auth.authenticate(
          localizedReason: any(named: 'localizedReason'),
          options: any(named: 'options'),
        ),
      ).thenThrow(Exception('platform'));

      expect(await service.unlock(), AuthenticationResult.error);
    });
  });

  group('enable', () {
    test(
      'turns the lock on after the prompt, with the password allowed',
      () async {
        authenticateReturns(true);

        expect(await service.enable(), BiometricEnableResult.enabled);
        expect(promptOptions().biometricOnly, isFalse);
        expect(await service.isEnabled(), isTrue);
      },
    );

    test('works with only a screen lock and no fingerprint enrolled', () async {
      when(
        () => auth.getAvailableBiometrics(),
      ).thenAnswer((_) async => <BiometricType>[]);
      authenticateReturns(true);

      expect(await service.enable(), BiometricEnableResult.enabled);
    });

    test('stays off when the prompt is not passed', () async {
      authenticateReturns(false);

      expect(await service.enable(), BiometricEnableResult.failed);
      expect(await service.isEnabled(), isFalse);
    });

    test('is unsupported on a device with no screen lock at all', () async {
      when(() => auth.isDeviceSupported()).thenAnswer((_) async => false);
      when(
        () => auth.getAvailableBiometrics(),
      ).thenAnswer((_) async => <BiometricType>[]);

      expect(await service.enable(), BiometricEnableResult.unsupported);
      expect(await service.isEnabled(), isFalse);
    });

    test('a device with only weak biometrics is still refused', () async {
      when(
        () => auth.getAvailableBiometrics(),
      ).thenAnswer((_) async => [BiometricType.weak]);

      expect(await service.enable(), BiometricEnableResult.weakOnly);
    });
  });

  test('disable turns the lock off', () async {
    authenticateReturns(true);
    await service.enable();

    await service.disable();

    expect(await service.isEnabled(), isFalse);
  });
}
