import 'package:drift/drift.dart' show StringExpressionOperators;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/notifications/local_notification_service.dart';
import 'package:syncter/src/features/folder_sync/application/folder_sync_stop_watcher.dart';
import 'package:syncter/src/features/folder_sync/data/sync_pair_service.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_endpoint.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_enums.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_pair.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_run.dart';

class _FakeNotifications extends LocalNotificationService {
  bool allowed = true;
  final List<({int id, String title, String body, bool success})> shown = [];

  @override
  Future<bool> canPostNotifications() async => allowed;

  @override
  Future<void> showResult({
    required int notificationId,
    required String title,
    required String body,
    required bool success,
    String? payload,
  }) async {
    shown.add((id: notificationId, title: title, body: body, success: success));
  }
}

SyncPair _pair({String id = 'pair-1'}) => SyncPair(
  id: id,
  repositoryId: 'repo-1',
  name: 'Photo edits',
  sources: const [
    SyncEndpoint(
      kind: 'local',
      path: '/Users/me/Pictures/Edits',
      localPath: '~/Pictures/Edits',
    ),
  ],
  destinations: const [
    SyncEndpoint(
      kind: 'remote',
      connectionId: 'connection-1',
      remoteName: 'r2',
      path: 'workfiles/Backup',
    ),
  ],
  mode: SyncMode.twoWay,
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

Future<void> _waitUntil(bool Function() condition, {int tries = 200}) async {
  for (var i = 0; i < tries && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 400));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase database;
  late SyncPairService pairs;
  late _FakeNotifications notifications;
  late VoidCallback stopWatcher;

  Future<void> start() async {
    stopWatcher = startFolderSyncStopWatcher(
      database: database,
      pairs: pairs,
      notifications: notifications,
    );
    // Let the seed pass mark the rows that already exist.
    await _settle();
  }

  setUp(() {
    database = AppDatabase.test(NativeDatabase.memory());
    pairs = SyncPairService(database);
    notifications = _FakeNotifications();
  });

  tearDown(() async {
    stopWatcher();
    await database.close();
  });

  SyncRun _failedRun({
    String id = 'run-1',
    String trigger = 'scheduled',
    String message =
        'SOURCE_UNREADABLE: source folder cannot be read: '
        '/Users/me/Pictures/Edits (permission)',
    DateTime? startedAt,
    DateTime? finishedAt,
  }) => SyncRun(
    id: id,
    pairId: 'pair-1',
    triggerType: trigger,
    mode: SyncMode.twoWay,
    status: SyncRunStatus.failed,
    startedAt: startedAt ?? DateTime.now(),
    finishedAt: finishedAt ?? DateTime.now(),
    errorMessage: message,
  );

  test('a scheduled run stopped by folder access notifies once', () async {
    await pairs.save(_pair());
    await start();
    await pairs.saveRun(_failedRun());
    await _waitUntil(() => notifications.shown.isNotEmpty);
    expect(notifications.shown, hasLength(1));
    final note = notifications.shown.single;
    expect(note.title, 'Sync stopped');
    expect(
      note.body,
      "Syncter can't read “Edits”. Open Syncter to choose it again.",
    );
    expect(note.success, isFalse);
    expect(note.id, isNot(0));

    // A later poll of the same run never notifies twice.
    await pairs.saveRun(
      _failedRun().copyWith(errorMessage: 'SOURCE_UNREADABLE: again'),
    );
    await _settle();
    expect(notifications.shown, hasLength(1));
  });

  test('a phone hears of the first failure of a kind in a row', () async {
    await pairs.save(_pair());
    await start();
    final now = DateTime.now();
    for (final (i, message) in [
      // Offline: nothing for the person to do, so it tells nothing.
      'dial tcp: lookup example.com: no such host',
      'SOURCE_UNREADABLE: folder cannot be read',
      'SOURCE_UNREADABLE: folder cannot be read',
    ].indexed) {
      final at = now.add(Duration(seconds: i));
      await pairs.saveRun(
        _failedRun(
          id: 'run-$i',
          message: message,
          startedAt: at,
          finishedAt: at,
        ),
      );
      await _settle();
      expect(notifications.shown, hasLength(i == 0 ? 0 : 1));
    }
  });

  test('the write case names the destination folder', () async {
    await pairs.save(_pair());
    await start();
    await pairs.saveRun(
      _failedRun(
        message:
            'DEST_PERMISSION_DENIED: destination folder cannot be written: '
            'workfiles/Backup',
      ),
    );
    await _waitUntil(() => notifications.shown.isNotEmpty);
    expect(
      notifications.shown.single.body,
      "Syncter can't write to “Backup”. Open Syncter to choose another folder.",
    );
  });

  test('nothing is posted when notifications are not allowed', () async {
    await pairs.save(_pair());
    notifications.allowed = false;
    await start();
    await pairs.saveRun(_failedRun());
    await _settle();
    expect(notifications.shown, isEmpty);
  });

  test('a manual run never notifies', () async {
    await pairs.save(_pair());
    await start();
    await pairs.saveRun(_failedRun(trigger: 'manual'));
    await _settle();
    expect(notifications.shown, isEmpty);
  });

  test('an old failure stays history when it comes into view', () async {
    await pairs.save(_pair());
    final old = DateTime(2026);
    await pairs.saveRun(_failedRun(id: 'old', startedAt: old, finishedAt: old));
    for (var i = 1; i <= 50; i++) {
      final at = old.add(Duration(minutes: i));
      await pairs.saveRun(
        _failedRun(id: 'newer-$i', startedAt: at, finishedAt: at),
      );
    }
    await start();
    await _settle();
    // The rows before it are deleted, so the old one is read for the first
    // time.
    await (database.delete(
      database.syncRuns,
    )..where((table) => table.id.like('newer-%'))).go();
    await _settle();
    expect(notifications.shown, isEmpty);
  });

  test('a run that stopped before the watcher started is history', () async {
    await pairs.save(_pair());
    await pairs.saveRun(_failedRun(startedAt: DateTime.now()));
    await start();
    await _settle();
    expect(notifications.shown, isEmpty);
  });
}
