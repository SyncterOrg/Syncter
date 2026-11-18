import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';

class ActivityLedgerEntry {
  const ActivityLedgerEntry({
    required this.id,
    required this.repositoryId,
    required this.kind,
    required this.status,
    required this.title,
    required this.detail,
    required this.occurredAt,
  });

  final String id;
  final String repositoryId;
  final String kind;
  final String status;
  final String title;
  final String detail;
  final DateTime occurredAt;

  Map<String, Object?> toJson() => {
    'id': id,
    'repositoryId': repositoryId,
    'kind': kind,
    'status': status,
    'title': title,
    'detail': detail,
    'occurredAt': occurredAt.toIso8601String(),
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
      );
}

class ActivityLedgerService {
  ActivityLedgerService(this._database);

  final AppDatabase _database;
  static const _preferenceKey = 'activity_ledger_v1';
  static const _maxEntries = 200;

  Future<List<ActivityLedgerEntry>> recent(String repositoryId) async {
    final rows = await (_database.select(
      _database.appPreferences,
    )..where((table) => table.key.equals(_preferenceKey))).get();
    if (rows.isEmpty) return const [];
    try {
      final raw = jsonDecode(rows.first.value);
      if (raw is! List) return const [];
      return raw
          .whereType<Map>()
          .map(
            (item) => ActivityLedgerEntry.fromJson(
              item.map((key, value) => MapEntry(key.toString(), value)),
            ),
          )
          .where((entry) => entry.repositoryId == repositoryId)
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
  }) async {
    final rows = await (_database.select(
      _database.appPreferences,
    )..where((table) => table.key.equals(_preferenceKey))).get();
    final entries = <Map<String, Object?>>[];
    if (rows.isNotEmpty) {
      try {
        final raw = jsonDecode(rows.first.value);
        if (raw is List) {
          entries.addAll(
            raw.whereType<Map>().map(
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
  }
}

final activityLedgerServiceProvider = Provider<ActivityLedgerService>((ref) {
  return ActivityLedgerService(ref.watch(appDatabaseProvider));
});
