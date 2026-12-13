import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/ffi/repository.dart';

/// A manual backup that had not finished when the app last ran.
@immutable
class PendingBackup {
  final String id;
  final String repositoryId;

  /// The request without its password; the repository supplies it again.
  final BackupRequest request;

  /// App launches that already tried to resume it.
  final int launches;

  const PendingBackup({
    required this.id,
    required this.repositoryId,
    required this.request,
    this.launches = 0,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'repository_id': repositoryId,
    'request': request.toMap()..remove('password'),
    'launches': launches,
  };

  factory PendingBackup.fromJson(Map<String, dynamic> json) => PendingBackup(
    id: json['id'] as String,
    repositoryId: json['repository_id'] as String,
    request: BackupRequest.fromMap(
      Map<String, dynamic>.from(json['request'] as Map),
    ),
    launches: (json['launches'] as num?)?.toInt() ?? 0,
  );
}

final pendingBackupStoreProvider = Provider<PendingBackupStore>(
  (ref) => PendingBackupStore(ref.watch(appDatabaseProvider)),
);

/// Remembers unfinished manual backups in app_preferences, so a backup cut
/// short by quitting, a crash or a reboot resumes on the next launch.
class PendingBackupStore {
  static const _key = 'backup_queue_pending_v1';

  final AppDatabase _database;

  PendingBackupStore(this._database);

  Future<List<PendingBackup>> load() async {
    final row = await (_database.select(
      _database.appPreferences,
    )..where((t) => t.key.equals(_key))).getSingleOrNull();
    if (row == null) return const [];
    try {
      return (jsonDecode(row.value) as List)
          .map((e) => PendingBackup.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } on Object catch (error) {
      debugPrint('[PendingBackupStore] unreadable entry dropped: $error');
      return const [];
    }
  }

  Future<void> put(PendingBackup backup) async {
    final all = [...await load()]..removeWhere((e) => e.id == backup.id);
    await _save([...all, backup]);
  }

  Future<void> remove(String id) async {
    final all = await load();
    if (all.every((e) => e.id != id)) return;
    await _save(all.where((e) => e.id != id).toList());
  }

  Future<void> _save(List<PendingBackup> all) async {
    if (all.isEmpty) {
      await (_database.delete(
        _database.appPreferences,
      )..where((t) => t.key.equals(_key))).go();
      return;
    }
    await _database
        .into(_database.appPreferences)
        .insertOnConflictUpdate(
          AppPreferencesCompanion.insert(
            key: _key,
            value: jsonEncode(all.map((e) => e.toJson()).toList()),
          ),
        );
  }
}
