import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import 'oauth_service.dart';

final pendingOAuthSessionServiceProvider = Provider<PendingOAuthSessionService>(
  (ref) => PendingOAuthSessionService(ref.watch(appDatabaseProvider)),
);

/// A provider sign-in that left the web page, kept until the browser comes back.
class PendingOAuthSession {
  final String provider;

  /// The backup being signed in again; null when a new storage is connected.
  final String? reconnectRepositoryId;

  /// Set when the person's own app signs in. It holds no secret of that app.
  final OwnAppSignIn? own;

  const PendingOAuthSession({
    required this.provider,
    this.reconnectRepositoryId,
    this.own,
  });

  Map<String, dynamic> toJson() {
    return {
      'provider': provider,
      'reconnectRepositoryId': reconnectRepositoryId,
      'own': ?own?.toJson(),
    };
  }

  factory PendingOAuthSession.fromJson(Map<String, dynamic> json) {
    return PendingOAuthSession(
      provider: (json['provider'] as String?)?.trim() ?? '',
      reconnectRepositoryId: (json['reconnectRepositoryId'] as String?)?.trim(),
      own: OwnAppSignIn.fromJson(json['own']),
    );
  }
}

class PendingOAuthSessionService {
  static const _key = 'pending_oauth_session';

  final AppDatabase _database;

  PendingOAuthSessionService(this._database);

  Future<void> save(PendingOAuthSession session) {
    return _database
        .into(_database.appPreferences)
        .insertOnConflictUpdate(
          AppPreferencesCompanion.insert(
            key: _key,
            value: jsonEncode(session.toJson()),
          ),
        );
  }

  Future<PendingOAuthSession?> load() async {
    final row = await (_database.select(
      _database.appPreferences,
    )..where((table) => table.key.equals(_key))).getSingleOrNull();
    final raw = row?.value;
    if (raw == null || raw.trim().isEmpty) {
      return null;
    }

    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      return null;
    }
    return PendingOAuthSession.fromJson(decoded);
  }

  Future<void> clear() {
    return (_database.delete(
      _database.appPreferences,
    )..where((table) => table.key.equals(_key))).go();
  }
}
