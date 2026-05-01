import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';

final pendingOAuthSessionServiceProvider = Provider<PendingOAuthSessionService>(
  (ref) => PendingOAuthSessionService(ref.watch(appDatabaseProvider)),
);

class PendingOAuthSession {
  final String provider;
  final String password;
  final String path;
  final String? reconnectRepositoryId;
  final bool useCustomProviderCredentials;
  final String? clientIdHint;

  const PendingOAuthSession({
    required this.provider,
    required this.password,
    required this.path,
    this.reconnectRepositoryId,
    required this.useCustomProviderCredentials,
    this.clientIdHint,
  });

  Map<String, dynamic> toJson() {
    return {
      'provider': provider,
      'password': password,
      'path': path,
      'reconnectRepositoryId': reconnectRepositoryId,
      'useCustomProviderCredentials': useCustomProviderCredentials,
      'clientIdHint': clientIdHint,
    };
  }

  factory PendingOAuthSession.fromJson(Map<String, dynamic> json) {
    return PendingOAuthSession(
      provider: (json['provider'] as String?)?.trim() ?? '',
      password: (json['password'] as String?) ?? '',
      path: (json['path'] as String?)?.trim() ?? '',
      reconnectRepositoryId: (json['reconnectRepositoryId'] as String?)?.trim(),
      useCustomProviderCredentials:
          json['useCustomProviderCredentials'] == true,
      clientIdHint: (json['clientIdHint'] as String?)?.trim(),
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
