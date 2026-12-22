import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/drive/domain/drive_desktop.dart';
import 'package:syncter/src/features/drive/domain/drive_models.dart';

void main() {
  group('driveDesktopFor', () {
    test('maps macOS and Windows directly', () {
      expect(driveDesktopFor(TargetPlatform.macOS), DriveDesktop.macos);
      expect(driveDesktopFor(TargetPlatform.windows), DriveDesktop.windows);
    });

    test('reads GNOME and KDE from XDG_CURRENT_DESKTOP', () {
      expect(
        driveDesktopFor(TargetPlatform.linux, desktopEnvironment: 'GNOME'),
        DriveDesktop.gnome,
      );
      expect(
        driveDesktopFor(
          TargetPlatform.linux,
          desktopEnvironment: 'ubuntu:GNOME',
        ),
        DriveDesktop.gnome,
      );
      expect(
        driveDesktopFor(TargetPlatform.linux, desktopEnvironment: 'KDE'),
        DriveDesktop.kde,
      );
      // Matches the engine's mount rule: GNOME Flashback uses GNOME Files.
      expect(
        driveDesktopFor(
          TargetPlatform.linux,
          desktopEnvironment: 'GNOME-Flashback:GNOME',
        ),
        DriveDesktop.gnome,
      );
      expect(
        driveDesktopFor(
          TargetPlatform.linux,
          desktopEnvironment: 'GNOME-Flashback',
        ),
        DriveDesktop.gnome,
      );
    });

    test('other Linux desktops, and an unset variable, get linuxOther', () {
      expect(
        driveDesktopFor(TargetPlatform.linux, desktopEnvironment: 'XFCE'),
        DriveDesktop.linuxOther,
      );
      expect(driveDesktopFor(TargetPlatform.linux), DriveDesktop.linuxOther);
    });

    test('phones and web-like platforms get none', () {
      expect(driveDesktopFor(TargetPlatform.android), DriveDesktop.none);
      expect(driveDesktopFor(TargetPlatform.iOS), DriveDesktop.none);
    });
  });

  group('DriveStatus.fromJson', () {
    test('reads the engine status shape without a secret field', () {
      final status = DriveStatus.fromJson({
        'enabled': true,
        'serving': true,
        'address': 'http://127.0.0.1:52817/',
        'port': 52817,
        'port_changed': true,
        'waiting': false,
        'last_error': 'busy',
        'unreadable_count': 2,
      });

      expect(status.enabled, isTrue);
      expect(status.serving, isTrue);
      expect(status.address, 'http://127.0.0.1:52817/');
      expect(status.port, 52817);
      expect(status.portChanged, isTrue);
      expect(status.waiting, isFalse);
      expect(status.lastError, 'busy');
      expect(status.unreadableCount, 2);
    });

    test('missing fields default to off', () {
      final status = DriveStatus.fromJson(const {});

      expect(status.enabled, isFalse);
      expect(status.address, isNull);
      expect(status.port, 0);
    });
  });

  group('DriveFixResult.parse', () {
    test('reads done and cancelled, anything else is failed', () {
      expect(DriveFixResult.parse('done'), DriveFixResult.done);
      expect(DriveFixResult.parse('cancelled'), DriveFixResult.cancelled);
      expect(DriveFixResult.parse('failed'), DriveFixResult.failed);
      expect(DriveFixResult.parse(null), DriveFixResult.failed);
    });
  });

  group('driveErrorMessage', () {
    const codes = [
      'DRIVE_OFF',
      'DRIVE_NOT_SERVING',
      'SECRET_UNAVAILABLE',
      'PORT_UNAVAILABLE',
      'MOUNT_FAILED',
      'MOUNT_UNSUPPORTED',
      'STORE_ERROR',
      'TRASH_FAILED',
    ];

    test('every engine code has its own message', () {
      final messages = {for (final code in codes) driveErrorMessage(code)};
      expect(messages.length, codes.length);
      expect(messages, isNot(contains(driveErrorMessage(''))));
    });

    test('unknown codes get the generic message', () {
      expect(
        driveErrorMessage('SOMETHING_NEW'),
        "Couldn't update the drive. Try again.",
      );
    });
  });
}
