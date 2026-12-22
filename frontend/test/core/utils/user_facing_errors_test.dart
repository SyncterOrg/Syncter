import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/utils/user_facing_errors.dart';
import 'package:syncter/src/features/auth/data/sync_client_service.dart';
import 'package:syncter/src/features/folder_sync/application/folder_sync_runner.dart';

void main() {
  group('engine code mapping', () {
    test('SOURCE_UNREADABLE uses design copy and keeps raw details', () {
      const error = FfiException(
        'some raw engine text',
        code: 'SOURCE_UNREADABLE',
        data: {
          'unreadable': [
            {'path': '/Work/HR', 'reason': 'no_permission'},
          ],
        },
      );
      final copy = uiErrorCopy(error);
      expect(copy.code, 'SOURCE_UNREADABLE');
      expect(copy.label, 'Backup stopped');
      expect(copy.title, "A folder can't be read");
      expect(copy.message, 'Nothing was saved, so your last version is safe.');
      expect(copy.actionLabel, 'Try again');
      expect(copy.secondaryActionLabel, 'Change folders');
      expect(copy.tone, UiErrorTone.error);
      expect(copy.details, error.toString());
      expect(uiErrorDetails(error), contains('some raw engine text'));
      expect(
        uiErrorMessage(error),
        "A folder can't be read. Nothing was saved, so your last version is safe.",
      );
    });

    test('SOURCE_EMPTY empty folder uses permission wording', () {
      const error = FfiException(
        'raw text unrelated to words',
        code: 'SOURCE_EMPTY',
        data: {
          'empty_sources': ['/Photos'],
        },
      );
      final copy = uiErrorCopy(error, subject: 'Photos');
      expect(copy.label, 'Nothing saved');
      expect(copy.title, 'This folder has no files');
      expect(copy.message, 'Photos. Choose a folder that contains files.');
      expect(copy.actionLabel, 'Choose folder');
      expect(copy.tone, UiErrorTone.warning);
    });

    test('SOURCE_EMPTY with allExcluded uses filters wording', () {
      const error = FfiException(
        'raw text unrelated to words',
        code: 'SOURCE_EMPTY',
        data: {'all_excluded': true},
      );
      final copy = uiErrorCopy(error, subject: 'Photos');
      expect(copy.label, 'Nothing saved');
      expect(copy.title, 'Your filters exclude every file');
      expect(copy.message, 'Photos. Change the filters to back up.');
      expect(copy.actionLabel, 'Edit filters');
    });

    test('SOURCE_EMPTY in folder sync says nothing was deleted', () {
      const error = FolderSyncException('SOURCE_EMPTY', 'raw rclone text');
      final copy = uiErrorCopy(
        error,
        context: UiErrorContext.folderSync,
        subject: 'Documents',
      );
      expect(copy.title, 'Sync stopped, nothing was deleted');
      expect(
        copy.message,
        '“Documents” is empty on this device. Check the folder, or review what '
        'a sync would delete.',
      );
      expect(copy.actionLabel, 'Review');
      expect(copy.details, 'raw rclone text');
    });

    test('permission denied codes use the write message', () {
      for (final code in [
        'DEST_PERMISSION_DENIED',
        'RESTORE_PERMISSION_DENIED',
        'EXPORT_PERMISSION_DENIED',
      ]) {
        final error = FfiException('arbitrary', code: code);
        final copy = uiErrorCopy(error, subject: 'Recovered');
        expect(copy.code, code);
        expect(copy.title, "Syncter can't write to this folder");
        expect(
          copy.message,
          'Your user account has no permission for “Recovered”. Choose '
          'another folder.',
        );
        expect(copy.actionLabel, 'Choose');
        expect(copy.tone, UiErrorTone.warning);
      }
    });

    test('UPLOAD_SESSION_EXPIRED asks for the files again', () {
      expect(
        uiErrorMessage(
          const FfiException('gone', code: 'UPLOAD_SESSION_EXPIRED'),
        ),
        contains('Choose them again, then start the backup.'),
      );
    });

    for (final (code, message) in [
      (
        'REPOSITORY_CHANGED',
        'Another backup is stored here now. Check the drive or server. To use '
            'the other backup, connect it again.',
      ),
      (
        'LOCK_DAMAGED',
        'A lock of this backup is damaged. If no other device uses this '
            'backup, open Unlock backup in its settings and remove all locks. '
            'Then try again.',
      ),
      (
        'BUSY',
        'This backup is in use on this device. Wait until the running job '
            'ends, then try again.',
      ),
      (
        'INVALID_POLICY',
        'Check the keep counts. Each count must be 0 or more.',
      ),
      (
        'PRUNE_NO_VERSIONS',
        'No versions are left. The space is freed after the next backup.',
      ),
    ]) {
      test('$code says what to do', () {
        expect(
          uiErrorMessage(FfiException('raw engine text', code: code)),
          message,
        );
      });
    }

    test('DISK_FULL maps by code without message text', () {
      const error = FfiException('arbitrary', code: 'DISK_FULL');
      final copy = uiErrorCopy(error);
      expect(copy.code, 'DISK_FULL');
      expect(
        uiErrorMessage(error),
        'There is not enough space on the destination. Free up space and try again.',
      );
      expect(copy.details, error.toString());
    });

    test('existing legacy messages keep working', () {
      expect(
        uiErrorMessage(const FfiException('bad', code: 'WRONG_PASSWORD')),
        'That password is incorrect for this repository.',
      );
      expect(
        uiErrorMessage(const FfiException('x', code: 'CANCELLED')),
        'Cancelled.',
      );
      expect(
        uiErrorMessage(Exception('permission denied')),
        'Access was denied. Check the credentials or permissions and try again.',
      );
      expect(
        uiErrorMessage(Exception('strange')),
        'Something went wrong. Please try again.',
      );
    });
  });

  group('permission messages', () {
    test('Mac folder messages use exact wording', () {
      final moved = folderMovedCopy('Work');
      expect(moved.title, 'The folder moved');
      expect(
        moved.message,
        'Syncter found “Work” in a new place and keeps backing it up.',
      );
      expect(moved.actionLabel, isNull);
      expect(moved.tone, UiErrorTone.info);

      final lost = folderLostCopy('Work');
      expect(lost.title, 'Choose the folder again');
      expect(
        lost.message,
        'Syncter lost access to “Work”. It may be deleted or on a drive that '
        'is not connected.',
      );
      expect(lost.actionLabel, 'Choose');

      final picker = folderUsePickerCopy();
      expect(picker.title, 'Use the folder button');
      expect(
        picker.message,
        'macOS gives access only to folders you choose, not to a typed path.',
      );
      expect(picker.actionLabel, 'Choose');
    });

    test('computer messages use exact wording', () {
      final unreadable = folderUnreadableNoticeCopy('HR');
      expect(unreadable.title, "Syncter can't read this folder");
      expect(
        unreadable.message,
        'Your user account has no permission for “HR”.',
      );
      expect(unreadable.actionLabel, 'Choose');

      final unwritable = folderUnwritableCopy('Recovered');
      expect(unwritable.title, "Syncter can't write to this folder");
      expect(
        unwritable.message,
        'Your user account has no permission for “Recovered”. Choose another folder.',
      );

      final windows = windowsProtectedFolderCopy();
      expect(windows.title, 'Windows protects this folder');
      expect(
        windows.message,
        'Allow Syncter in Windows Security under “Controlled folder access”, or choose another folder.',
      );

      final longPath = pathTooLongCopy();
      expect(longPath.title, 'This path is too long');
      expect(longPath.message, 'Choose a folder with a shorter path.');

      final tray = noTrayCopy();
      expect(tray.title, 'This desktop has no tray');
      expect(
        tray.message,
        'Syncter keeps running when you close the window. Open it again from the app menu.',
      );
      expect(tray.actionLabel, isNull);
    });

    test('a sync stop notification names its reason', () {
      expect(
        syncEmptySideNotificationCopy(copy: false, folder: 'Edits').message,
        '“Edits” is empty on this device. Check the folder, or review what a '
        'sync would delete.',
      );
      expect(
        syncEmptySideNotificationCopy(
          copy: false,
          folder: 'Edits',
          reason: 'many_deleted',
        ).message,
        'Many files were deleted from “Edits”. Check the folder, or review '
        'what a sync would delete.',
      );
      expect(
        syncEmptySideNotificationCopy(
          copy: true,
          folder: 'Edits',
          reason: 'all_changed',
        ).message,
        'Every file in “Edits” was changed. Check the folder, or review what '
        'a sync would copy.',
      );
    });

    test('sync and password messages use exact wording', () {
      final sync = syncSourceEmptyCopy('Documents');
      expect(sync.title, 'Sync stopped, nothing was deleted');
      expect(
        sync.message,
        '“Documents” is empty on this device. Check the folder, or review what a sync would delete.',
      );
      expect(sync.actionLabel, 'Review');

      final wait = passwordBackupsWaitCopy();
      expect(wait.title, 'Backups wait for your password');
      expect(
        wait.message,
        'The background key is off, so backups run only while Syncter is open.',
      );
      expect(wait.actionLabel, 'Turn on');
    });

    test('browser messages use exact wording', () {
      expect(popupBlockedCopy().title, 'The sign-in window was blocked');
      expect(popupBlockedCopy().actionLabel, 'Retry');
      expect(downloadBlockedCopy().title, 'The download was blocked');
      final storage = browserStorageBlockedCopy();
      expect(storage.title, "Syncter can't save in this browser");
      expect(
        storage.message,
        'The browser blocks storage or is full. Leave private mode or free some space.',
      );
      expect(storage.tone, UiErrorTone.error);
      final passkey = passkeysUnsupportedCopy();
      expect(passkey.title, "Passkeys don't work here");
      expect(
        passkey.message,
        'This browser or address does not support passkeys. Use your Syncter password.',
      );
      expect(passkey.actionLabel, isNull);
      final folder = browserRestoreFolderLostCopy();
      expect(folder.title, 'Choose the recovery folder again');
      expect(
        folder.message,
        'The browser forgot the folder after a reload. The recovery goes on from where it stopped.',
      );
      expect(folder.actionLabel, 'Choose');
      final noHttps = browserNoHttpsCopy();
      expect(noHttps.title, "This page can't reach that server");
      expect(
        noHttps.message,
        'Browsers block servers without HTTPS. Use an https address or the Syncter app.',
      );
      final copy = clipboardBlockedCopy();
      expect(copy.title, "Couldn't copy");
      expect(
        copy.message,
        'The browser blocked the clipboard. Select the text and copy it yourself.',
      );
    });
  });

  group('permission copy', () {
    test('Android file access notices', () {
      final allow = allowFilesCopy();
      expect(allow.title, 'Allow access to your files');
      expect(allow.message, 'Android hides your folders until you allow it.');
      expect(allow.actionLabel, 'Allow');

      final stillOff = fileAccessStillOffCopy();
      expect(stillOff.title, 'File access is still off');
      expect(
        stillOff.message,
        'In Android settings, turn on “All files access” for Syncter.',
      );
      expect(stillOff.actionLabel, 'Settings');

      final protected = protectedFolderCopy('Android/data');
      expect(protected.title, "This folder can't be backed up");
      expect(
        protected.message,
        'Android does not let apps read “Android/data”. Choose another folder.',
      );

      final off = fileAccessOffCardCopy();
      expect(off.label, 'Backups stopped');
      expect(off.title, 'File access is off');
      expect(off.message, 'Allow it again to keep backing up.');
      expect(off.actionLabel, 'Allow access');

      final note = backupStoppedFileAccessNotificationCopy();
      expect(note.title, 'Backup stopped');
      expect(
        note.message,
        "Syncter can't read your folders. Open Syncter to allow file access.",
      );
    });

    test('iPhone and Mac lost-folder cards', () {
      final iphone = iphoneFolderLostCardCopy('Work');
      expect(iphone.label, 'Backups stopped');
      expect(iphone.title, 'Choose the folder again');
      expect(iphone.message, 'iPhone ended access to “Work”.');
      expect(iphone.actionLabel, 'Choose folder');

      final mac = macFolderLostCardCopy('Work');
      expect(mac.label, 'Backups stopped');
      expect(mac.title, 'Choose the folder again');
      expect(mac.message, 'Syncter lost access to “Work”.');
      expect(mac.actionLabel, 'Choose folder');
    });

    test('skipped files wording', () {
      expect(skippedFilesTitle(1), '1 file skipped');
      expect(skippedFilesTitle(3), '3 files skipped');
      expect(
        skippedFilesBody('Work files'),
        'The rest of Work files is backed up.',
      );
    });

    test('audit 4.7 codes map by code and keep raw details', () {
      const locked = FfiException('raw-locked', code: 'LOCKED_FILE');
      final lockedCopy = uiErrorCopy(locked, subject: 'Outlook.pst');
      expect(lockedCopy.code, 'LOCKED_FILE');
      expect(lockedCopy.title, 'A file is open in another app');
      expect(lockedCopy.message, 'Close Outlook.pst and try again.');
      expect(lockedCopy.actionLabel, 'Try again');
      expect(lockedCopy.details, locked.toString());

      const long = FfiException('raw-long', code: 'PATH_TOO_LONG');
      expect(uiErrorCopy(long).title, 'This path is too long');
      expect(uiErrorCopy(long).details, contains('raw-long'));

      const local = FfiException('raw-net', code: 'LOCAL_NETWORK_DENIED');
      final localCopy = uiErrorCopy(local);
      expect(localCopy.title, 'Local network access is off');
      expect(
        localCopy.message,
        'Allow Syncter to reach devices in your home network.',
      );
      expect(localCopy.actionLabel, 'Settings');

      const blocked = FfiException('raw-dl', code: 'DOWNLOAD_BLOCKED');
      expect(uiErrorCopy(blocked).title, 'The download was blocked');

      const storage = FfiException('raw-st', code: 'STORAGE_UNAVAILABLE');
      expect(
        uiErrorCopy(storage).title,
        "Syncter can't save in this browser",
      );

      const denied = FfiException('raw-pd', code: 'PERMISSION_DENIED');
      final deniedCopy = uiErrorCopy(denied, subject: 'Work');
      expect(deniedCopy.title, 'Backup stopped');
      expect(deniedCopy.message, 'Allow access to your files to back up Work.');
      expect(deniedCopy.actionLabel, 'Allow');
    });

    test('permission card and notice text matches the design', () {
      expect(skippedCardTitle(3), 'Backed up,\n3 files skipped');
      expect(skippedCardTitle(1), 'Backed up,\n1 file skipped');
      expect(skippedCardSubtitle('Today, 09:41', 'Work files'),
          'Today, 09:41\nWork files');
      expect(skippedReasonLabel('permission'), 'No permission');
      expect(skippedReasonLabel('in_use'), 'Open in another app');
      expect(skippedReasonLabel('missing'), 'Deleted during the backup');
      expect(skippedReasonIcon('permission'), 'file-lock');
      expect(skippedReasonIcon('missing'), 'file-x');
      expect(unreadableFoldersBody(),
          'Nothing was saved, so your last version is safe.');
      final iphone = restoreFolderLostCopy('Recovered', macos: false);
      expect(iphone.title, 'Choose the folder again');
      expect(iphone.message, 'iPhone ended access to “Recovered”.');
      final mac = restoreFolderLostCopy('Recovered', macos: true);
      expect(mac.title, 'Choose the recovery folder again');
      expect(
        mac.message,
        'macOS ended access to “Recovered”. Choose it again to continue.',
      );
      final card = localNetworkOffCardCopy('Home NAS');
      expect(card.label, 'Offline');
      expect(card.title, 'Local network access is off');
      expect(card.message, "Home NAS can't be reached.");
      expect(card.actionLabel, 'Open settings');
    });

    test('unreadable folder card and sheet wording', () {
      final card = folderUnreadableCardCopy(subject: 'Work files');
      expect(card.label, 'Backup stopped');
      expect(card.title, "A folder can't be read");
      expect(card.message, 'Nothing was saved. Work files');
      expect(card.actionLabel, 'View folder');
      expect(unreadableFoldersSheetTitle(1), "1 folder can't be read");
      expect(unreadableFoldersSheetTitle(2), "2 folders can't be read");
      expect(unreadableFolderDetail('~/Work/HR'), 'No permission · ~/Work/HR');
    });
  });

  group('folder sync stop and skipped copy', () {
    test('the read card names the source folder and both buttons', () {
      final card = syncStoppedCardCopy(write: false, folder: 'Edits');
      expect(card.code, 'SOURCE_UNREADABLE');
      expect(card.label, 'Sync stopped');
      expect(card.title, "Syncter can't read “Edits”");
      expect(card.message, 'Nothing was changed.');
      expect(card.actionLabel, 'Choose the folder again');
      expect(card.secondaryActionLabel, 'Try again');
      expect(card.tone, UiErrorTone.error);
    });

    test('the write card names the destination folder', () {
      final card = syncStoppedCardCopy(write: true, folder: 'Backup');
      expect(card.code, 'DEST_PERMISSION_DENIED');
      expect(card.title, "Syncter can't write to “Backup”");
      expect(card.actionLabel, 'Choose another folder');
      expect(card.secondaryActionLabel, 'Try again');
    });

    test('the notification copy follows the handoff rows', () {
      final read = syncStoppedNotificationCopy(write: false, folder: 'Edits');
      expect(read.title, 'Sync stopped');
      expect(
        read.message,
        "Syncter can't read “Edits”. Open Syncter to choose it again.",
      );
      final write = syncStoppedNotificationCopy(write: true, folder: 'Backup');
      expect(
        write.message,
        "Syncter can't write to “Backup”. Open Syncter to choose another folder.",
      );
    });

    test('the pair row status line names the folder', () {
      expect(
        syncStoppedStatusLine(write: false, folder: 'Documents'),
        "Sync stopped · Can't read Documents",
      );
      expect(
        syncStoppedStatusLine(write: true, folder: 'Backup'),
        "Sync stopped · Can't write Backup",
      );
    });

    test('the folder-sync context maps the stop codes to the card', () {
      const read = FolderSyncException(
        'SOURCE_UNREADABLE',
        'source folder cannot be read: /Users/me/Pictures/Edits',
      );
      final card = uiErrorCopy(
        read,
        context: UiErrorContext.folderSync,
        subject: 'Edits',
      );
      expect(card.label, 'Sync stopped');
      expect(card.title, "Syncter can't read “Edits”");
      expect(card.message, 'Nothing was changed.');

      const write = FolderSyncException(
        'DEST_PERMISSION_DENIED',
        'destination folder cannot be written: workfiles/Backup',
      );
      final writeCard = uiErrorCopy(
        write,
        context: UiErrorContext.folderSync,
        subject: 'Backup',
      );
      expect(writeCard.title, "Syncter can't write to “Backup”");
      expect(writeCard.actionLabel, 'Choose another folder');
    });

    test('a server with a new identity says what it means', () {
      final copy = uiErrorCopy(
        const FfiException('knownhosts: key mismatch', code: 'HOST_KEY_CHANGED'),
      );
      expect(copy.title, 'This server shows a new identity');
      expect(copy.message, contains('another computer answers in its place'));
      expect(copy.actionLabel, 'Reconnect');
    });

    test('only a storage that wants a new sign-in needs one', () {
      for (final error in const [
        FfiException('x', code: 'REMOTE_AUTH_EXPIRED'),
        FfiException('x', code: 'HOST_KEY_CHANGED'),
        FfiException('ssh: unable to authenticate, attempted methods [none]'),
        FfiException('InvalidAccessKeyId: status code 403'),
      ]) {
        expect(storageNeedsSignIn(error), isTrue, reason: '$error');
      }
      for (final error in [
        null,
        const FfiException('authentication failed', code: 'WRONG_PASSWORD'),
        const FfiException('no route to host'),
        Exception('stats unavailable'),
      ]) {
        expect(storageNeedsSignIn(error), isFalse, reason: '$error');
      }
    });

    test('answers of the Syncter server say what to do', () {
      String text(String message, [String? code]) =>
          uiErrorMessage(SyncServerException(message, code: code));

      for (final code in ['invalid_token', 'session_ended']) {
        expect(text('x', code), contains('Sign in to your account again'));
      }
      expect(text('x', 'busy'), contains('Wait a few minutes'));
      expect(text('x', 'network_error'), contains('Check your connection'));
      expect(
        text('your own app could not be read; save it again in Settings'),
        contains('Enter its client ID and secret again'),
      );
    });

    test('the skipped line helpers never say backed up on a sync state', () {
      expect(syncSkippedFilesBody('Photo edits'), 'The rest of Photo edits is synced.');
      expect(skippedReasonLabel('missing', sync: true), 'Deleted during the sync');
      expect(skippedReasonLabel('missing'), 'Deleted during the backup');
      expect(skippedFilesTitle(1), '1 file skipped');
      expect(skippedFilesTitle(3), '3 files skipped');
    });
  });
}
