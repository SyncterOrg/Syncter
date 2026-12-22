import 'dart:convert';

import '../domain/sync_run.dart';

/// The fraction of a folder-sync run the engine reports, or null when the run
/// has no byte or file totals yet.
///
/// The engine persists every poll in `sync_runs.stats_json` with `bytesDone`,
/// `totalBytes`, `filesDone` and `totalFiles` (Go `syncPollData`). Bytes win
/// when both are known; the file count is the fallback.
double? folderSyncRunFraction(SyncRun? run) {
  if (run == null) return null;
  Map<String, dynamic> stats;
  try {
    final decoded = jsonDecode(run.statsJson);
    if (decoded is! Map) return null;
    stats = Map<String, dynamic>.from(decoded);
  } on Object {
    return null;
  }
  final totalBytes = _number(stats['totalBytes'] ?? stats['total_bytes']);
  final bytesDone = _number(stats['bytesDone'] ?? stats['bytes_done']);
  if (totalBytes > 0) {
    return (bytesDone / totalBytes).clamp(0.0, 1.0).toDouble();
  }
  final totalFiles = _number(stats['totalFiles'] ?? stats['total_files']);
  final filesDone = _number(stats['filesDone'] ?? stats['files_done']);
  if (totalFiles > 0) {
    return (filesDone / totalFiles).clamp(0.0, 1.0).toDouble();
  }
  return null;
}

double _number(Object? value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value) ?? 0;
  return 0;
}
