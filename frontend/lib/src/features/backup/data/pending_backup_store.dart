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
    // Neither the backup password nor a live browser upload session belongs
    // on disk; both are obtained again when the backup resumes.
    'request': request.toMap()
      ..remove('password')
      ..remove('browser_upload_session_id'),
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

  /// Each write reads the whole list and saves it back, so writes must not
  /// interleave: one turn runs after the other, across every store instance.
  static Future<void> _writes = Future<void>.value();

  final AppDatabase _database;

  PendingBackupStore(this._database);

  /// Reads the entries. An unreadable entry is dropped and the list is saved
  /// without it, so one that can never be read does not stay on disk.
  Future<List<PendingBackup>> load() => _serial(_read);

  Future<T> _serial<T>(Future<T> Function() body) {
    final run = _writes.then((_) => body());
    _writes = run.then<void>((_) {}, onError: (_) {});
    return run;
  }

  Future<List<PendingBackup>> _read() async {
    final row = await (_database.select(
      _database.appPreferences,
    )..where((t) => t.key.equals(_key))).getSingleOrNull();
    if (row == null) return const [];
    final entries = <PendingBackup>[];
    var dropped = false;
    try {
      final decoded = jsonDecode(row.value);
      if (decoded is! List) throw const FormatException('not a list');
      for (final item in decoded) {
        try {
          entries.add(
            PendingBackup.fromJson(Map<String, dynamic>.from(item as Map)),
          );
        } on Object catch (error) {
          dropped = true;
          debugPrint('[PendingBackupStore] unreadable entry dropped: $error');
        }
      }
    } on Object catch (error) {
      dropped = true;
      debugPrint('[PendingBackupStore] unreadable list dropped: $error');
    }
    if (dropped) await _save(entries);
    return entries;
  }

  Future<void> put(PendingBackup backup) => _serial(() async {
    final all = [...await _read()]..removeWhere((e) => e.id == backup.id);
    await _save([...all, backup]);
  });

  Future<void> remove(String id) => _serial(() async {
    final all = await _read();
    if (all.every((e) => e.id != id)) return;
    await _save(all.where((e) => e.id != id).toList());
  });

  /// An explicit pause is not a crash: forget how many launches tried to
  /// resume this backup so the crash-loop guard starts over.
  Future<void> resetLaunches(String id) => _serial(() async {
    final all = await _read();
    final index = all.indexWhere((e) => e.id == id);
    if (index < 0 || all[index].launches == 0) return;
    final entry = all[index];
    final updated = [...all];
    updated[index] = PendingBackup(
      id: entry.id,
      repositoryId: entry.repositoryId,
      request: entry.request,
      launches: 0,
    );
    await _save(updated);
  });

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
