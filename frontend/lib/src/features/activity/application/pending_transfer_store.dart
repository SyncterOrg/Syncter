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

/// A stored transfer, with the earlier runs of it that never came to an end.
typedef _Entry = ({TransferRequest request, int cutOffRuns, bool running});

/// Remembers unfinished restores and downloads in app_preferences. The password
/// is never stored: resume reads the vault key again.
class PendingTransferStore {
  static const _key = 'pending_transfers_v1';
  static const _cutOffRuns = 'cut_off_runs';
  static const _running = 'running';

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

  Future<List<TransferRequest>> load() async => [
    for (final entry in await _read()) entry.request,
  ];

  Future<List<_Entry>> _read() async {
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
    final entries = <_Entry>[];
    for (final value in saved) {
      try {
        final json = Map<String, dynamic>.from(value as Map);
        final request = TransferRequest.fromJson(json);
        if (!request.persistable) continue;
        entries.add((
          request: request,
          cutOffRuns: (json[_cutOffRuns] as num?)?.toInt() ?? 0,
          running: json[_running] == true,
        ));
      } on Object catch (error) {
        // The others can still go on.
        debugPrint('[PendingTransferStore] unreadable entry dropped: $error');
      }
    }
    return entries;
  }

  /// Keeps a transfer that paused or stopped with an error.
  Future<void> put(TransferRequest request) => _put(request, running: false);

  /// Keeps a transfer that starts now. The run counts as cut off until [put] or
  /// [remove] says how it ended, so it counts when the app is killed.
  Future<void> putRunning(TransferRequest request) =>
      _put(request, running: true);

  /// How many runs of [id] ended with the app. Only [remove] forgets them: what
  /// such a run left behind stays until the transfer is done.
  Future<int> cutOffRuns(String id) async {
    final entry = (await _read()).where((e) => e.request.id == id).firstOrNull;
    if (entry == null) return 0;
    return entry.cutOffRuns + (entry.running ? 1 : 0);
  }

  Future<void> _put(TransferRequest request, {required bool running}) async {
    if (!request.persistable) {
      // Never write a browser handle grant or browser-folder restore to disk.
      await remove(request.id);
      return;
    }
    await _database.writeTransaction(() async {
      final all = [...await _read()];
      final before = all.where((e) => e.request.id == request.id).firstOrNull;
      // A run that starts over another one: that one never came to an end.
      final cutOff = running && (before?.running ?? false) ? 1 : 0;
      all.removeWhere((e) => e.request.id == request.id);
      await _save([
        ...all,
        (
          request: request,
          cutOffRuns: (before?.cutOffRuns ?? 0) + cutOff,
          running: running,
        ),
      ]);
    });
  }

  Future<void> remove(String id) async {
    await _deleteResumeFile(id);
    await _database.writeTransaction(() async {
      final all = await _read();
      if (all.every((e) => e.request.id != id)) return;
      await _save(all.where((e) => e.request.id != id).toList());
    });
  }

  Future<void> _save(List<_Entry> all) async {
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
            value: jsonEncode([
              for (final entry in all)
                {
                  ...entry.request.toJson(),
                  _cutOffRuns: entry.cutOffRuns,
                  _running: entry.running,
                },
            ]),
          ),
        );
  }
}
