import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../database/app_database.dart';

/// The computer switches for background running, stored with the other app
/// preferences.
@immutable
class DesktopPreferences {
  const DesktopPreferences({
    this.keepRunning = true,
    this.startAtLogin = true,
    this.closeNoticeShown = false,
    this.loginItemRegistered = false,
  });

  factory DesktopPreferences.fromJson(Map<String, dynamic> json) {
    return DesktopPreferences(
      keepRunning: json['keepRunning'] is bool
          ? json['keepRunning'] as bool
          : true,
      startAtLogin: json['startAtLogin'] is bool
          ? json['startAtLogin'] as bool
          : true,
      closeNoticeShown: json['closeNoticeShown'] == true,
      loginItemRegistered: json['loginItemRegistered'] == true,
    );
  }

  /// Closing the window hides it and keeps the scheduler running. On by
  /// default.
  final bool keepRunning;

  /// Starts Syncter hidden at login. On by default.
  final bool startAtLogin;

  /// The first-close notice shows once per install.
  final bool closeNoticeShown;

  /// Syncter has added its login item once. From then on, one that is off in
  /// the system was switched off by the person.
  final bool loginItemRegistered;

  /// Start at login takes effect only while Keep running is on.
  bool get loginItemWanted => keepRunning && startAtLogin;

  DesktopPreferences copyWith({
    bool? keepRunning,
    bool? startAtLogin,
    bool? closeNoticeShown,
    bool? loginItemRegistered,
  }) {
    return DesktopPreferences(
      keepRunning: keepRunning ?? this.keepRunning,
      startAtLogin: startAtLogin ?? this.startAtLogin,
      closeNoticeShown: closeNoticeShown ?? this.closeNoticeShown,
      loginItemRegistered: loginItemRegistered ?? this.loginItemRegistered,
    );
  }

  Map<String, dynamic> toJson() => {
    'keepRunning': keepRunning,
    'startAtLogin': startAtLogin,
    'closeNoticeShown': closeNoticeShown,
    'loginItemRegistered': loginItemRegistered,
  };

  @override
  bool operator ==(Object other) =>
      other is DesktopPreferences &&
      other.keepRunning == keepRunning &&
      other.startAtLogin == startAtLogin &&
      other.closeNoticeShown == closeNoticeShown &&
      other.loginItemRegistered == loginItemRegistered;

  @override
  int get hashCode => Object.hash(
    keepRunning,
    startAtLogin,
    closeNoticeShown,
    loginItemRegistered,
  );
}

/// Reads and writes [DesktopPreferences] in the app preferences table.
class DesktopPreferencesStore {
  static const _key = 'desktop_preferences';

  DesktopPreferencesStore(this._database);

  final AppDatabase _database;

  Future<DesktopPreferences> read() async {
    final row = await (_database.select(
      _database.appPreferences,
    )..where((table) => table.key.equals(_key))).getSingleOrNull();
    final raw = row?.value;
    if (raw == null || raw.trim().isEmpty) {
      return const DesktopPreferences();
    }
    try {
      return DesktopPreferences.fromJson(
        Map<String, dynamic>.from(jsonDecode(raw) as Map),
      );
    } on Object {
      return const DesktopPreferences();
    }
  }

  Future<void> write(DesktopPreferences preferences) {
    return _database
        .into(_database.appPreferences)
        .insertOnConflictUpdate(
          AppPreferencesCompanion.insert(
            key: _key,
            value: jsonEncode(preferences.toJson()),
          ),
        );
  }
}
