import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/database/app_database.dart';
import '../../../core/ffi/transfer_journal.dart';

final pendingTransferStoreProvider = Provider<PendingTransferStore>(
  (ref) => PendingTransferStore(ref.watch(appDatabaseProvider)),
);

/// Remembers paused restores and downloads in app_preferences. The password
/// is never stored: resume reads the vault key again.
class PendingTransferStore {
  static const _key = 'pending_transfers_v1';

  final AppDatabase _database;
  final Future<Directory> Function() _supportDirectory;

  PendingTransferStore(
    this._database, {
    Future<Directory> Function() supportDirectory =
        getApplicationSupportDirectory,
  }) : _supportDirectory = supportDirectory;

  /// Where the engine notes which files restore [id] is writing. A resumed
  /// restore needs it to tell its own partial files from the user's when the
  /// overwrite policy keeps existing files. Empty when there is no place for
  /// it: the restore still runs, and resuming leaves existing files alone.
  Future<String> resumeFile(String id) async {
    if (kIsWeb) return '';
    try {
      final support = await _supportDirectory();
      return p.join(support.path, 'restores', '$id.json');
    } on Object catch (error) {
      debugPrint('[PendingTransferStore] no resume file: $error');
      return '';
    }
  }

  Future<void> _deleteResumeFile(String id) async {
    final path = await resumeFile(id);
    if (path.isEmpty) return;
    try {
      final file = File(path);
      if (file.existsSync()) file.deleteSync();
    } on FileSystemException catch (error) {
      debugPrint('[PendingTransferStore] resume file kept: $error');
    }
  }

  Future<List<TransferRequest>> load() async {
    final row = await (_database.select(
      _database.appPreferences,
    )..where((t) => t.key.equals(_key))).getSingleOrNull();
    if (row == null) return const [];
    final List<dynamic> saved;
    try {
      saved = jsonDecode(row.value) as List;
    } on Object catch (error) {
      debugPrint('[PendingTransferStore] unreadable list dropped: $error');
      return const [];
    }
    final entries = <TransferRequest>[];
    for (final value in saved) {
      try {
        final entry = TransferRequest.fromJson(
          Map<String, dynamic>.from(value as Map),
        );
        if (entry.persistable) entries.add(entry);
      } on Object catch (error) {
        // The others can still go on.
        debugPrint('[PendingTransferStore] unreadable entry dropped: $error');
      }
    }
    return entries;
  }

  Future<void> put(TransferRequest request) async {
    if (!request.persistable) {
      // Never write a browser handle grant or browser-folder restore to disk.
      await remove(request.id);
      return;
    }
    await _database.writeTransaction(() async {
      final all = [...await load()]..removeWhere((e) => e.id == request.id);
      await _save([...all, request]);
    });
  }

  Future<void> remove(String id) async {
    await _deleteResumeFile(id);
    await _database.writeTransaction(() async {
      final all = await load();
      if (all.every((e) => e.id != id)) return;
      await _save(all.where((e) => e.id != id).toList());
    });
  }

  Future<void> _save(List<TransferRequest> all) async {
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
