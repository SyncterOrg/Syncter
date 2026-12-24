import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../../core/database/app_database.dart';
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

  /// Turns the lock on with a PIN or app password, which is kept as a salted
  /// hash. When it fails, the lock from before stays as it was.
  Future<void> writeSecret(AppLockMode mode, String secret);

  /// True when [secret] matches the saved hash.
  Future<bool> matchesSecret(String secret);

  /// The wrong tries so far. They are kept, so a restart gives no new ones.
  Future<AppLockTries> readTries();
  Future<void> writeTries(AppLockTries tries);

  /// Whether a lock was on when the settings were last read or written. It is
  /// kept outside the secure storage, for when that one cannot be read.
  Future<bool> wasOn();
}

/// Wrong PINs or app passwords in a row, and when the next try is allowed.
class AppLockTries {
  const AppLockTries({this.failed = 0, this.waitUntil});

  static const longestWait = Duration(minutes: 15);

  final int failed;
  final DateTime? waitUntil;

  /// This try and one more wrong one at [now]. From the fifth on, each wrong
  /// try makes the wait longer.
  AppLockTries wrong(DateTime now) {
    final count = failed + 1;
    final wait = switch (count) {
      < 5 => null,
      5 => const Duration(seconds: 30),
      6 => const Duration(minutes: 1),
      7 => const Duration(minutes: 5),
      _ => longestWait,
    };
    return AppLockTries(
      failed: count,
      waitUntil: wait == null ? null : now.add(wait),
    );
  }

  /// The rest of the wait at [now], or null when a try is allowed. Never
  /// longer than the longest wait, also when the clock was set back.
  Duration? waitAt(DateTime now) {
    final until = waitUntil;
    if (until == null || !until.isAfter(now)) return null;
    final left = until.difference(now);
    return left > longestWait ? longestWait : left;
  }
}

/// The lock store in the platform's secure storage.
class SecureAppLockStore implements AppLockStore {
  SecureAppLockStore({
    FlutterSecureStorage? storage,
    int? iterations,
    AppDatabase? database,
  }) : _storage = storage ?? createSecureStorage(),
       _iterations = iterations ?? 100000,
       _database = database;

  static const _modeKey = 'syncter.app-lock.mode';
  static const _autoLockKey = 'syncter.app-lock.auto-lock';
  static const _secretKey = 'syncter.app-lock.secret';
  static const _triesKey = 'syncter.app-lock.tries';
  static const _wasOnKey = 'app_lock_on';

  final FlutterSecureStorage _storage;
  final int _iterations;
  final AppDatabase? _database;

  @override
  Future<AppLockMode> readMode() async {
    final raw = await _storage.read(key: _modeKey);
    final mode = AppLockMode.values.firstWhere(
      (mode) => mode.name == raw,
      orElse: () => AppLockMode.off,
    );
    // The start of the app does not wait for the marker.
    unawaited(_remember(mode));
    return mode;
  }

  @override
  Future<void> writeMode(AppLockMode mode) async {
    await _storage.write(key: _modeKey, value: mode.name);
    await _remember(mode);
  }

  @override
  Future<bool> wasOn() async {
    final database = _database;
    if (database == null) return false;
    try {
      final row = await (database.select(
        database.appPreferences,
      )..where((table) => table.key.equals(_wasOnKey))).getSingleOrNull();
      return row?.value == '1';
    } on Object catch (error) {
      debugPrint('[AppLockStore] marker unreadable: ${error.runtimeType}');
      return false;
    }
  }

  Future<void> _remember(AppLockMode mode) async {
    final database = _database;
    if (database == null) return;
    try {
      await database
          .into(database.appPreferences)
          .insertOnConflictUpdate(
            AppPreferencesCompanion.insert(
              key: _wasOnKey,
              value: mode == AppLockMode.off ? '0' : '1',
            ),
          );
    } on Object catch (error) {
      debugPrint('[AppLockStore] marker not saved: ${error.runtimeType}');
    }
  }

  @override
  Future<AppLockTries> readTries() async {
    final parts = (await _storage.read(key: _triesKey) ?? '').split('|');
    final saved = parts.length < 2 ? null : int.tryParse(parts[1]);
    var until = saved == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(saved);
    // After the clock was set back, the wait runs from now. Otherwise it would
    // last until the old time comes round again.
    final latest = DateTime.now().add(AppLockTries.longestWait);
    if (until != null && until.isAfter(latest)) until = latest;
    return AppLockTries(
      failed: int.tryParse(parts.first) ?? 0,
      waitUntil: until,
    );
  }

  @override
  Future<void> writeTries(AppLockTries tries) => _storage.write(
    key: _triesKey,
    value: '${tries.failed}|${tries.waitUntil?.millisecondsSinceEpoch ?? ''}',
  );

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
    final before = await _storage.read(key: _secretKey);
    try {
      await _storage.write(
        key: _secretKey,
        value: jsonEncode({
          'kind': mode.name,
          'salt': base64Encode(salt),
          'hash': base64Encode(hash),
        }),
      );
      await writeMode(mode);
    } on Object {
      // The new password under the old mode would open for nobody.
      await _storage.write(key: _secretKey, value: before);
      rethrow;
    }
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
