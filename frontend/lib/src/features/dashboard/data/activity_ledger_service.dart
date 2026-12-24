import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/ffi/repository.dart';
import '../../../core/ignore/ignore_problem.dart';

/// One finished run in the activity ledger. Backups record their skipped
/// files and ignore-file problems here, so the amber line and the skipped
/// card survive an app restart.
class ActivityLedgerEntry {
  const ActivityLedgerEntry({
    required this.id,
    required this.repositoryId,
    required this.kind,
    required this.status,
    required this.title,
    required this.detail,
    required this.occurredAt,
    this.runComplete = false,
    this.ignoreProblems = const [],
    this.ignoreProblemsCount,
    this.skippedCount = 0,
    this.skipped = const [],
    this.emptySources = const [],
  });

  final String id;
  final String repositoryId;
  final String kind;
  final String status;
  final String title;
  final String detail;
  final DateTime occurredAt;

  /// True only for an entry that reports a finished backup run. Pause, cancel
  /// and interruption notices are activity entries too, but they are not a run
  /// that found no problem.
  final bool runComplete;
  final List<IgnoreProblem> ignoreProblems;

  /// Exact total of [ignoreProblems] when the engine capped the list
  /// (ledger key `ignoreProblemsCount`, contract section 5).
  final int? ignoreProblemsCount;
  final int skippedCount;
  final List<BackupPathIssue> skipped;
  final List<String> emptySources;

  Map<String, Object?> toJson() => {
    'id': id,
    'repositoryId': repositoryId,
    'kind': kind,
    'status': status,
    'title': title,
    'detail': detail,
    'occurredAt': occurredAt.toIso8601String(),
    if (runComplete) 'runComplete': true,
    if (ignoreProblems.isNotEmpty)
      'ignoreProblems': ignoreProblems
          .map(
            (problem) => {
              'file': problem.file,
              'kind': problem.kind.wireValue,
              if (problem.line > 0) 'line': problem.line,
              if (problem.include.isNotEmpty) 'include': problem.include,
            },
          )
          .toList(growable: false),
    if (ignoreProblemsCount != null) 'ignoreProblemsCount': ignoreProblemsCount,
    if (skippedCount > 0 || skipped.isNotEmpty || emptySources.isNotEmpty)
      'skippedCount': skippedCount,
    if (skipped.isNotEmpty)
      'skipped': skipped.map((entry) => entry.toJson()).toList(growable: false),
    if (emptySources.isNotEmpty) 'emptySources': emptySources,
  };

  factory ActivityLedgerEntry.fromJson(Map<String, Object?> json) =>
      ActivityLedgerEntry(
        id: json['id'] as String? ?? '',
        repositoryId: json['repositoryId'] as String? ?? '',
        kind: json['kind'] as String? ?? 'event',
        status: json['status'] as String? ?? 'info',
        title: json['title'] as String? ?? 'Event',
        detail: json['detail'] as String? ?? '',
        occurredAt:
            DateTime.tryParse(json['occurredAt'] as String? ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0),
        runComplete: json['runComplete'] == true,
        ignoreProblems: IgnoreProblem.listFromJson(json['ignoreProblems']),
        ignoreProblemsCount: json['ignoreProblemsCount'] is num
            ? (json['ignoreProblemsCount'] as num).toInt()
            : null,
        skippedCount: _count(json['skippedCount'], json['skipped']),
        skipped: _skipped(json['skipped']),
        emptySources: _strings(json['emptySources']),
      );

  static int _count(Object? raw, Object? skipped) {
    if (raw is num) return raw.toInt();
    final parsed = int.tryParse('${raw ?? ''}');
    return parsed ?? _skipped(skipped).length;
  }

  static List<BackupPathIssue> _skipped(Object? raw) {
    if (raw is! List) return const [];
    return raw.map(BackupPathIssue.fromMap).toList(growable: false);
  }

  static List<String> _strings(Object? raw) {
    if (raw is! List) return const [];
    return raw.map((entry) => entry.toString()).toList(growable: false);
  }
}

class ActivityLedgerService {
  ActivityLedgerService(this._database);

  final AppDatabase _database;
  static const _preferenceKey = 'activity_ledger_v1';
  static const _maxEntries = 200;

  Future<List<ActivityLedgerEntry>> recent(String repositoryId) async {
    final all = await allEntries();
    final entries =
        all
            .where((entry) => entry.repositoryId == repositoryId)
            .toList(growable: false)
          ..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    return entries;
  }

  /// Every ledger entry, newest first.
  Future<List<ActivityLedgerEntry>> allEntries() async {
    final rows = await (_database.select(
      _database.appPreferences,
    )..where((table) => table.key.equals(_preferenceKey))).get();
    if (rows.isEmpty) return const [];
    try {
      final raw = jsonDecode(rows.first.value);
      if (raw is! List) return const [];
      return raw
          .whereType<Map<Object?, Object?>>()
          .map(
            (item) => ActivityLedgerEntry.fromJson(
              item.map((key, value) => MapEntry(key.toString(), value)),
            ),
          )
          .toList(growable: false)
        ..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    } on Object {
      return const [];
    }
  }

  Future<void> record({
    required String repositoryId,
    required String kind,
    required String status,
    required String title,
    required String detail,
    bool runComplete = false,
    List<IgnoreProblem> ignoreProblems = const [],
    int? ignoreProblemsCount,
    int skippedCount = 0,
    List<BackupPathIssue> skipped = const [],
    List<String> emptySources = const [],
  }) async {
    // The engine writes to the same list during scheduled work.
    await _database.writeTransaction(() async {
      final rows = await (_database.select(
        _database.appPreferences,
      )..where((table) => table.key.equals(_preferenceKey))).get();
      final entries = <Map<String, Object?>>[];
      if (rows.isNotEmpty) {
        try {
          final raw = jsonDecode(rows.first.value);
          if (raw is List) {
            entries.addAll(
              raw.whereType<Map<Object?, Object?>>().map(
                (item) =>
                    item.map((key, value) => MapEntry(key.toString(), value)),
              ),
            );
          }
        } on Object {
          // A corrupt ledger is replaced by the next event.
        }
      }
      entries.insert(
        0,
        ActivityLedgerEntry(
          id: '${DateTime.now().microsecondsSinceEpoch}',
          repositoryId: repositoryId,
          kind: kind,
          status: status,
          title: title,
          detail: detail,
          occurredAt: DateTime.now(),
          runComplete: runComplete,
          ignoreProblems: ignoreProblems,
          ignoreProblemsCount: ignoreProblemsCount,
          skippedCount: skippedCount,
          skipped: skipped,
          emptySources: emptySources,
        ).toJson(),
      );
      final trimmed = entries.take(_maxEntries).toList(growable: false);
      await _database
          .into(_database.appPreferences)
          .insertOnConflictUpdate(
            AppPreferencesCompanion.insert(
              key: _preferenceKey,
              value: jsonEncode(trimmed),
            ),
          );
    });
  }
}

final activityLedgerServiceProvider = Provider<ActivityLedgerService>((ref) {
  return ActivityLedgerService(ref.watch(appDatabaseProvider));
});
