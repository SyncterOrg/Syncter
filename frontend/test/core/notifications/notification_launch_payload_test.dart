import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/notifications/local_notification_service.dart';

/// A notification tapped while the app was not running must
/// still open the pair page it names. The plugin reports that tap through
/// the launch details, which arrive before the stop watcher registers its
/// handler, so the service holds the payload until one exists.
void main() {
  test('a tap held before a handler is delivered when one is set', () {
    final service = LocalNotificationService();
    final received = <String?>[];

    service.holdTapPayload('folder-sync:pair-1');
    expect(received, isEmpty);

    service.onNotificationTap = received.add;
    expect(received, ['folder-sync:pair-1']);
    // Delivered once: the next handler registration gets nothing stale.
    service.onNotificationTap = (payload) => received.add('again:$payload');
    expect(received, ['folder-sync:pair-1']);
  });

  test('a tap with a handler already set goes straight through', () {
    final service = LocalNotificationService();
    final received = <String?>[];
    service.onNotificationTap = received.add;

    service.holdTapPayload('folder-sync:pair-2');
    expect(received, ['folder-sync:pair-2']);
  });

  test('only the first held tap survives', () {
    final service = LocalNotificationService();
    final received = <String?>[];

    service.holdTapPayload('folder-sync:first');
    service.holdTapPayload('folder-sync:second');
    service.onNotificationTap = received.add;

    expect(received, ['folder-sync:first']);
  });

  test('a tap on a backup waits for the handler that opens backups', () {
    final service = LocalNotificationService();
    final others = <String?>[];
    final backups = <String>[];

    service.holdTapPayload(backupNotificationPayload('repo-1'));
    // The handler of the stopped syncs comes first on a phone.
    service.onNotificationTap = others.add;
    expect(others, isEmpty);
    service.onBackupTap = backups.add;
    expect(backups, ['repo-1']);

    service.holdTapPayload(backupNotificationPayload('repo-2'));
    service.holdTapPayload('folder-sync:pair-1');
    expect(backups, ['repo-1', 'repo-2']);
    expect(others, ['folder-sync:pair-1']);
  });

  test('clearing the handler keeps the held tap for the next one', () {
    final service = LocalNotificationService();
    final received = <String?>[];

    service.holdTapPayload('folder-sync:pair-3');
    service.onNotificationTap = null;
    service.onNotificationTap = received.add;

    expect(received, ['folder-sync:pair-3']);
  });
}
