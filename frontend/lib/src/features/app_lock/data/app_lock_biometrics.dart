import 'package:flutter/foundation.dart';
import 'package:local_auth/local_auth.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'app_lock_biometrics.g.dart';

/// Face, fingerprint or device-password check for the app lock. Only the
/// platform answers; Syncter never sees the biometric data.
abstract class AppLockBiometrics {
  /// True when this device can check biometrics.
  Future<bool> isAvailable();

  /// True when the person passed the check.
  Future<bool> authenticate(String reason);
}

class LocalAuthBiometrics implements AppLockBiometrics {
  LocalAuthBiometrics([LocalAuthentication? auth])
    : _auth = auth ?? LocalAuthentication();

  final LocalAuthentication _auth;

  @override
  Future<bool> isAvailable() async {
    try {
      return await _auth.canCheckBiometrics && await _auth.isDeviceSupported();
    } on Object catch (error) {
      debugPrint('[AppLockBiometrics] availability check failed: $error');
      return false;
    }
  }

  @override
  Future<bool> authenticate(String reason) async {
    try {
      return await _auth.authenticate(
        localizedReason: reason,
        biometricOnly: true,
        persistAcrossBackgrounding: true,
      );
    } on Object catch (error) {
      debugPrint('[AppLockBiometrics] check failed: $error');
      return false;
    }
  }
}

@Riverpod(keepAlive: true)
AppLockBiometrics appLockBiometrics(Ref ref) => LocalAuthBiometrics();
