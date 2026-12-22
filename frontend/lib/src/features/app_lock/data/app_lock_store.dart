import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../../core/vault/secure_storage.dart';

/// How the app's screens lock on this device. Off is the default.
enum AppLockMode { off, biometric, pin, password }

/// How long the app may be in the background before the screens lock again.
enum AppLockAutoLock {
  immediately(0),
  oneMinute(60),
  fiveMinutes(300),
  fifteenMinutes(900);

  const AppLockAutoLock(this.seconds);

  final int seconds;

  static AppLockAutoLock fromSeconds(int? seconds) {
    return switch (seconds) {
      0 => immediately,
      300 => fiveMinutes,
      900 => fifteenMinutes,
      _ => oneMinute,
    };
  }
}

/// What the lock keeps on this device. It never holds the account password:
/// a PIN or app password is kept only as a salted hash.
abstract class AppLockStore {
  Future<AppLockMode> readMode();
  Future<void> writeMode(AppLockMode mode);
  Future<AppLockAutoLock> readAutoLock();
  Future<void> writeAutoLock(AppLockAutoLock value);

  /// Saves a PIN or app password as a salted hash, with the mode it unlocks.
  Future<void> writeSecret(AppLockMode mode, String secret);

  /// True when [secret] matches the saved hash.
  Future<bool> matchesSecret(String secret);
}

/// The lock store in the platform's secure storage.
class SecureAppLockStore implements AppLockStore {
  SecureAppLockStore({FlutterSecureStorage? storage, int? iterations})
    : _storage = storage ?? createSecureStorage(),
      _iterations = iterations ?? 100000;

  static const _modeKey = 'syncter.app-lock.mode';
  static const _autoLockKey = 'syncter.app-lock.auto-lock';
  static const _secretKey = 'syncter.app-lock.secret';

  final FlutterSecureStorage _storage;
  final int _iterations;

  @override
  Future<AppLockMode> readMode() async {
    final raw = await _storage.read(key: _modeKey);
    return AppLockMode.values.firstWhere(
      (mode) => mode.name == raw,
      orElse: () => AppLockMode.off,
    );
  }

  @override
  Future<void> writeMode(AppLockMode mode) async {
    await _storage.write(key: _modeKey, value: mode.name);
  }

  @override
  Future<AppLockAutoLock> readAutoLock() async {
    final raw = await _storage.read(key: _autoLockKey);
    return AppLockAutoLock.fromSeconds(int.tryParse(raw ?? ''));
  }

  @override
  Future<void> writeAutoLock(AppLockAutoLock value) async {
    await _storage.write(key: _autoLockKey, value: '${value.seconds}');
  }

  @override
  Future<void> writeSecret(AppLockMode mode, String secret) async {
    final salt = List<int>.generate(16, (_) => _random.nextInt(256));
    final hash = await _hash(secret, salt);
    await _storage.write(
      key: _secretKey,
      value: jsonEncode({
        'kind': mode.name,
        'salt': base64Encode(salt),
        'hash': base64Encode(hash),
      }),
    );
  }

  @override
  Future<bool> matchesSecret(String secret) async {
    final raw = await _storage.read(key: _secretKey);
    if (raw == null) return false;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      final salt = base64Decode(json['salt'] as String);
      final expected = base64Decode(json['hash'] as String);
      final actual = await _hash(secret, salt);
      return _sameBytes(actual, expected);
    } on FormatException {
      debugPrint('[AppLockStore] saved secret is unreadable');
      return false;
    }
  }

  Future<List<int>> _hash(String secret, List<int> salt) async {
    final key = await Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: _iterations,
      bits: 256,
    ).deriveKey(secretKey: SecretKey(utf8.encode(secret)), nonce: salt);
    return key.extractBytes();
  }

  static final _random = Random.secure();

  static bool _sameBytes(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}
