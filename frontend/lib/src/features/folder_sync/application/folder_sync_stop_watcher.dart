import 'dart:async';

import 'package:drift/drift.dart'
    show
        BooleanExpressionOperators,
        ComparableExpr,
        OrderingMode,
        OrderingTerm,
        TableUpdateQuery;
import 'package:flutter/foundation.dart';

import '../../../core/database/app_database.dart';
import '../../../core/notifications/local_notification_service.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../dashboard/domain/repository_config.dart';
import '../data/sync_pair_service.dart';
import '../domain/sync_empty_side.dart';
import '../domain/sync_pair.dart';
import 'folder_sync_runner.dart' show folderSyncErrorCode;

/// Triggers that count as background or scheduled. A manual
/// run from the pair page never notifies.
const _backgroundTriggers = {'scheduled', 'fileChange'};

/// Opens the pair page a notification named.
///
/// Registered once at app level (`main.dart`, where the app wires
/// notifications and owns the navigator) so this application layer never
/// imports the pair page. The background WorkManager
/// isolate never registers it and never navigates.
void Function(SyncPair pair, RepositoryConfig repository)?
openFolderSyncPairPage;

/// Payload of a notification that opens a folder-sync pair page when tapped
const _pairPayloadPrefix = 'folder-sync:';

/// Watches `sync_runs` and posts the "Sync stopped" notification when a
/// background or scheduled folder sync stops because a whole folder can't be
/// read or the other side can't be written, and only when
/// notifications are allowed.
///
/// The Go scheduler starts runs as often as the app does, so the watcher
/// reads the stored runs instead of listening to the runner. Every matching
/// run notifies once; the runs that already existed when the watcher started
/// are counted as seen, so an old failure never notifies late. Returns the
/// disposer.
VoidCallback startFolderSyncStopWatcher({
  required AppDatabase database,
  required SyncPairService pairs,
  required LocalNotificationService notifications,
}) {
  final seen = <String>{};
  final startedAtMs = DateTime.now().millisecondsSinceEpoch;
  var disposed = false;
  StreamSubscription<Object?>? subscription;

  Future<void> evaluate() async {
    if (disposed) return;
    await reportStoppedFolderSyncs(
      database: database,
      pairs: pairs,
      notifications: notifications,
      since: startedAtMs,
      seen: seen,
    );
  }

  // Tapping the notification opens the pair page it
  // names. Registered here because the watcher is what posts them; the route
  // itself comes from app level (see [openFolderSyncPairPage]).
  notifications.onNotificationTap = (payload) {
    final pairId = _pairIdOf(payload);
    if (pairId == null) return;
    unawaited(_openPairPage(database, pairs, pairId));
  };

  subscription = database
      .tableUpdates(TableUpdateQuery.onTable(database.syncRuns))
      .listen((_) => unawaited(evaluate()));

  unawaited(evaluate());

  return () {
    disposed = true;
    unawaited(subscription?.cancel());
  };
}

/// Names the background folder syncs that stopped after [since] and are not in
/// [seen]. With [firstOnly], a sync that keeps failing is named at its first
/// failure: a phone's worker starts from nothing many times a day.
Future<void> reportStoppedFolderSyncs({
  required AppDatabase database,
  required SyncPairService pairs,
  required LocalNotificationService notifications,
  required int since,
  required Set<String> seen,
  bool firstOnly = false,
}) async {
  final rows =
      await (database.select(database.syncRuns)
            ..where((table) => table.status.equals('failed'))
            ..orderBy([
              (table) => OrderingTerm(
                expression: table.startedAt,
                mode: OrderingMode.desc,
              ),
            ])
            ..limit(50))
          .get();
  for (final row in rows) {
    if (!_backgroundTriggers.contains(row.triggerType)) continue;
    final code = folderSyncErrorCode(row.errorMessage);
    final write = code == 'DEST_PERMISSION_DENIED';
    // An empty-side stop notifies with its own
    // wording; only a stop this code knows gets a notification at all.
    final emptySide = code == 'SOURCE_EMPTY'
        ? syncEmptySideReview(row.statsJson)
        : null;
    if (!write && code != 'SOURCE_UNREADABLE' && emptySide == null) {
      continue;
    }
    if (!seen.add(row.id)) continue;
    // A run that ended before this watcher exists is history: it was
    // reported (or deliberately not) then. The bound is inclusive because a
    // run and a watcher can share a millisecond.
    if ((row.finishedAt ?? row.startedAt) <= since) continue;
    if (firstOnly && await _failedBefore(database, row)) continue;
    try {
      await _notify(
        pairs: pairs,
        notifications: notifications,
        row: row,
        write: write,
        emptySide: emptySide,
      );
    } on Object catch (error) {
      debugPrint('[FolderSyncStopWatcher] notification failed: $error');
    }
  }
}

Future<bool> _failedBefore(AppDatabase database, SyncRunRecord row) async {
  final before =
      await (database.select(database.syncRuns)
            ..where(
              (table) =>
                  table.pairId.equals(row.pairId) &
                  table.startedAt.isSmallerThanValue(row.startedAt),
            )
            ..orderBy([(table) => OrderingTerm.desc(table.startedAt)])
            ..limit(1))
          .getSingleOrNull();
  return before?.status == 'failed';
}

Future<void> _notify({
  required SyncPairService pairs,
  required LocalNotificationService notifications,
  required SyncRunRecord row,
  required bool write,
  SyncEmptySideReview? emptySide,
}) async {
  final pair = await pairs.get(row.pairId);
  if (pair == null) return;
  final UiErrorCopy copy;
  final String folder;
  if (emptySide != null) {
    // The empty-side stop has its own title and
    // body, and names the side that became empty.
    folder = _emptySideFolder(pair, emptySide);
    copy = syncEmptySideNotificationCopy(
      copy: !emptySide.deletes,
      folder: folder,
      reason: emptySide.reason,
    );
  } else {
    final path = write
        ? (pair.destinations.isEmpty ? '' : pair.destinations.first.path)
        : (pair.sources.isEmpty
              ? ''
              : (pair.sources.first.localPath ?? pair.sources.first.path));
    folder = _baseName(path);
    copy = syncStoppedNotificationCopy(write: write, folder: folder);
  }
  if (folder.isEmpty) return;
  if (!await notifications.canPostNotifications()) return;
  await notifications.showResult(
    notificationId: _stableId(row.id),
    title: copy.title ?? 'Sync stopped',
    body: copy.message,
    success: false,
    payload: '$_pairPayloadPrefix${row.pairId}',
  );
}

/// The empty side's folder name: the review names it, else the pair's own
/// endpoint decides it (contract section 9).
String _emptySideFolder(SyncPair pair, SyncEmptySideReview review) {
  if (review.name.isNotEmpty) return review.name;
  final endpoints = review.side == 'destination'
      ? pair.destinations
      : pair.sources;
  if (endpoints.isEmpty) return '';
  final endpoint = endpoints.first;
  return _baseName(endpoint.localPath ?? endpoint.path);
}

String? _pairIdOf(String? payload) {
  if (payload == null || !payload.startsWith(_pairPayloadPrefix)) return null;
  final pairId = payload.substring(_pairPayloadPrefix.length).trim();
  return pairId.isEmpty ? null : pairId;
}

/// The notification's action opens the pair page. The
/// repository comes from the same table the app reads it from, so a tapped
/// notification needs no providers; with no app-level route registered
/// (the background isolate) nothing navigates.
Future<void> _openPairPage(
  AppDatabase database,
  SyncPairService pairs,
  String pairId,
) async {
  final open = openFolderSyncPairPage;
  if (open == null) return;
  try {
    final pair = await pairs.get(pairId);
    if (pair == null) return;
    final repositoryRow = await (database.select(
      database.repositories,
    )..where((table) => table.id.equals(pair.repositoryId))).getSingleOrNull();
    if (repositoryRow == null) return;
    final repository = RepositoryConfig(
      id: repositoryRow.id,
      name: repositoryRow.name,
      path: repositoryRow.path,
      rcloneConfig: repositoryRow.rcloneConfig,
      type: repositoryRow.type,
      remoteName: repositoryRow.remoteName,
      defaultCompression: repositoryRow.defaultCompression,
      connectionId: repositoryRow.connectionId,
    );
    open(pair, repository);
  } on Object catch (error) {
    debugPrint('[FolderSyncStopWatcher] open pair failed: $error');
  }
}

String _baseName(String path) {
  final cleaned = path.trim().replaceAll(RegExp(r'[/\\]+$'), '');
  if (cleaned.isEmpty) return '';
  return cleaned.split(RegExp(r'[/\\]')).last;
}

/// A stable notification id for a run id: Dart's String hashCode is not
/// stable across launches, and the OS keeps the id for its own bookkeeping.
int _stableId(String value) {
  var hash = 0x811c9dc5;
  for (final code in value.codeUnits) {
    hash ^= code;
    hash = (hash * 0x01000193) & 0x7fffffff;
  }
  return hash;
}
