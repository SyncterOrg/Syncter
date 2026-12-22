/// Maps an unexpected error to calm, specific, user-facing copy.
///
/// The UI never shows raw exception text: restic/FFI/network internals read
/// as malfunction on privacy-critical screens. Full technical detail stays in
/// logs (providers and controllers already debugPrint the raw error) and in
/// the optional "Details" disclosure built on [uiErrorDetails].
///
/// Engine and permission codes are mapped from the stable `code` field only,
/// never from the exception text. Design copy lives on the helpers below; the
/// screens use [uiErrorCopy] when they need a title, body and action.
enum UiErrorTone { neutral, info, warning, error }

/// Where the permission error happened, for codes shared by several screens.
enum UiErrorContext { general, backup, folderSync, restore, export }

/// User-facing wording for one error, with the raw error kept in [details].
class UiErrorCopy {
  const UiErrorCopy({
    required this.message,
    this.code,
    this.label,
    this.title,
    this.actionLabel,
    this.secondaryActionLabel,
    this.tone = UiErrorTone.neutral,
    this.details,
  });

  /// Stable engine or permission code, when one was found.
  final String? code;

  /// Small status label above the title, such as "Backup stopped".
  final String? label;

  /// Design headline, when the copy has one. Legacy fallback copy has none.
  final String? title;

  /// Body line (or the single legacy sentence when [title] is null).
  final String message;

  final String? actionLabel;
  final String? secondaryActionLabel;
  final UiErrorTone tone;

  /// Raw diagnostic text for the "Details" disclosure.
  final String? details;

  String get headline => title ?? message;

  String get fullText => title == null ? message : '$title. $message';
}

/// The code of a clean-up of a backup without any version. The engine keeps
/// the stored data then, and the clean-up after the next backup frees it, so
/// this is no failure.
const pruneNoVersionsCode = 'PRUNE_NO_VERSIONS';

/// Whether [error] is the user stopping an operation (engine code CANCELLED),
/// not a failure. Go's own "context canceled" is spelled differently.
bool isCancelledError(Object error) =>
    _errorCode(error) == 'CANCELLED' ||
    error.toString().toLowerCase().contains('cancelled');

/// Whether signing in to the storage again can solve [error]: the sign-in
/// expired or was refused, or the server shows a new identity.
bool storageNeedsSignIn(Object? error) {
  if (error == null) return false;
  final code = _errorCode(error);
  if (code == 'REMOTE_AUTH_EXPIRED' || code == 'HOST_KEY_CHANGED') return true;
  // A wrong key of the backup also says "authentication", with its own code.
  if (code == 'WRONG_PASSWORD' || code == 'AUTH_ERROR') return false;
  return _storageRefusedSignIn(error.toString().toLowerCase());
}

String uiErrorMessage(
  Object error, {
  String fallback = 'Something went wrong. Please try again.',
  UiErrorContext context = UiErrorContext.general,
  String? subject,
}) {
  final copy = uiErrorCopy(
    error,
    fallback: fallback,
    context: context,
    subject: subject,
  );
  return copy.fullText;
}

/// Design copy for an error. New codes map by code only; unknown codes fall
/// back to the existing calm copy heuristics.
UiErrorCopy uiErrorCopy(
  Object error, {
  String fallback = 'Something went wrong. Please try again.',
  UiErrorContext context = UiErrorContext.general,
  String? subject,
}) {
  final code = _errorCode(error);
  final details = uiErrorDetails(error);
  final mapped = _copyForCode(
    error,
    code,
    context: context,
    subject: subject,
    details: details,
  );
  if (mapped != null) return mapped;
  if (isCancelledError(error)) {
    return UiErrorCopy(code: code, message: 'Cancelled.', details: details);
  }
  return UiErrorCopy(
    code: code,
    message: _legacyMessage(error, fallback),
    details: details,
  );
}

/// Design copy for a stable engine code on its own, for errors that carry the
/// code as a stored "CODE: message" prefix (folder-sync run rows). Returns
/// null for codes with no design copy.
UiErrorCopy? uiErrorCopyForCode(
  String code, {
  UiErrorContext context = UiErrorContext.general,
  String? subject,
  String details = '',
}) => _copyForCode(
  code,
  code,
  context: context,
  subject: subject,
  details: details,
);

/// Raw diagnostic text for the optional "Details" disclosure in `ErrorView`.
///
/// Only show this behind an explicit expansion. It is intentionally verbatim
/// so support can match it against logs without retyping a sanitized version.
String uiErrorDetails(Object error) => error.toString();

// ---------------------------------------------------------------------------
// Permission and folder notices
// ---------------------------------------------------------------------------

UiErrorCopy allowFilesCopy() => const UiErrorCopy(
  label: 'Android file access',
  title: 'Allow access to your files',
  message: 'Android hides your folders until you allow it.',
  actionLabel: 'Allow',
  tone: UiErrorTone.warning,
);

UiErrorCopy fileAccessStillOffCopy() => const UiErrorCopy(
  label: 'Android file access',
  title: 'File access is still off',
  message: 'In Android settings, turn on “All files access” for Syncter.',
  actionLabel: 'Settings',
  tone: UiErrorTone.warning,
);

UiErrorCopy protectedFolderCopy(String folder) => UiErrorCopy(
  title: "This folder can't be backed up",
  message: 'Android does not let apps read “$folder”. Choose another folder.',
  tone: UiErrorTone.warning,
);

UiErrorCopy fileAccessOffCardCopy() => const UiErrorCopy(
  label: 'Backups stopped',
  title: 'File access is off',
  message: 'Allow it again to keep backing up.',
  actionLabel: 'Allow access',
  tone: UiErrorTone.warning,
);

/// Notification title and body when Android blocks a backup without file access.
UiErrorCopy backupStoppedFileAccessCopy(String? folder) => UiErrorCopy(
  code: 'PERMISSION_DENIED',
  label: 'Backup stopped',
  title: 'Backup stopped',
  message: folder == null || folder.trim().isEmpty
      ? "Syncter can't read your folders. Open Syncter to allow file access."
      : 'Allow access to your files to back up $folder.',
  actionLabel: 'Allow',
  tone: UiErrorTone.error,
);

/// Card when a home server cannot be reached because iOS/macOS Local
/// Network is off.
UiErrorCopy localNetworkOffCardCopy(String subject) => UiErrorCopy(
  code: 'LOCAL_NETWORK_DENIED',
  label: 'Offline',
  title: 'Local network access is off',
  message: "$subject can't be reached.",
  actionLabel: 'Open settings',
  tone: UiErrorTone.warning,
);

/// Inline notice on a LAN connection attempt.
UiErrorCopy localNetworkDeniedCopy() => const UiErrorCopy(
  code: 'LOCAL_NETWORK_DENIED',
  title: 'Local network access is off',
  message: 'Allow Syncter to reach devices in your home network.',
  actionLabel: 'Settings',
  tone: UiErrorTone.warning,
);

UiErrorCopy lockedFileCopy(String? name) => UiErrorCopy(
  code: 'LOCKED_FILE',
  title: 'A file is open in another app',
  message:
      'Close ${name == null || name.trim().isEmpty ? 'the file' : name} and '
      'try again.',
  actionLabel: 'Try again',
  tone: UiErrorTone.warning,
);

UiErrorCopy backupStoppedFileAccessNotificationCopy() => const UiErrorCopy(
  label: 'Backup stopped',
  title: 'Backup stopped',
  message:
      "Syncter can't read your folders. Open Syncter to allow file access.",
  tone: UiErrorTone.error,
);

UiErrorCopy iphoneFolderLostCardCopy(String subject) => UiErrorCopy(
  label: 'Backups stopped',
  title: 'Choose the folder again',
  message: 'iPhone ended access to “$subject”.',
  actionLabel: 'Choose folder',
  tone: UiErrorTone.warning,
);

UiErrorCopy macFolderLostCardCopy(String subject) => UiErrorCopy(
  label: 'Backups stopped',
  title: 'Choose the folder again',
  message: 'Syncter lost access to “$subject”.',
  actionLabel: 'Choose folder',
  tone: UiErrorTone.warning,
);

UiErrorCopy restoreFolderLostCopy(String subject, {required bool macos}) =>
    UiErrorCopy(
      title: macos
          ? 'Choose the recovery folder again'
          : 'Choose the folder again',
      message: macos
          ? 'macOS ended access to “$subject”. Choose it again to continue.'
          : 'iPhone ended access to “$subject”.',
      actionLabel: 'Choose',
      tone: UiErrorTone.warning,
    );

UiErrorCopy folderMovedCopy(String subject) => UiErrorCopy(
  title: 'The folder moved',
  message: 'Syncter found “$subject” in a new place and keeps backing it up.',
  tone: UiErrorTone.info,
);

UiErrorCopy folderLostCopy(String subject) => UiErrorCopy(
  title: 'Choose the folder again',
  message:
      'Syncter lost access to “$subject”. It may be deleted or on a drive '
      'that is not connected.',
  actionLabel: 'Choose',
  tone: UiErrorTone.warning,
);

UiErrorCopy folderUsePickerCopy() => const UiErrorCopy(
  title: 'Use the folder button',
  message:
      'macOS gives access only to folders you choose, not to a typed path.',
  actionLabel: 'Choose',
  tone: UiErrorTone.warning,
);

UiErrorCopy folderUnreadableNoticeCopy(String? subject) => UiErrorCopy(
  title: "Syncter can't read this folder",
  message:
      'Your user account has no permission for “${subject ?? 'this folder'}”.',
  actionLabel: 'Choose',
  tone: UiErrorTone.warning,
);

UiErrorCopy folderUnwritableCopy(String? subject) => UiErrorCopy(
  title: "Syncter can't write to this folder",
  message:
      'Your user account has no permission for “${subject ?? 'this folder'}”. '
      'Choose another folder.',
  actionLabel: 'Choose',
  tone: UiErrorTone.warning,
);

UiErrorCopy windowsProtectedFolderCopy() => const UiErrorCopy(
  title: 'Windows protects this folder',
  message:
      'Allow Syncter in Windows Security under “Controlled folder access”, or '
      'choose another folder.',
  actionLabel: 'Choose',
  tone: UiErrorTone.warning,
);

UiErrorCopy pathTooLongCopy() => const UiErrorCopy(
  title: 'This path is too long',
  message: 'Choose a folder with a shorter path.',
  actionLabel: 'Choose',
  tone: UiErrorTone.warning,
);

UiErrorCopy noTrayCopy() => const UiErrorCopy(
  title: 'This desktop has no tray',
  message:
      'Syncter keeps running when you close the window. Open it again from '
      'the app menu.',
  tone: UiErrorTone.warning,
);

/// The rose card on a sync pair whose run stopped
/// because a whole folder can't be read or the other side can't be written.
/// [folder] is the source folder for the read case and the destination
/// folder for the write case.
UiErrorCopy syncStoppedCardCopy({
  required bool write,
  required String folder,
}) => UiErrorCopy(
  code: write ? 'DEST_PERMISSION_DENIED' : 'SOURCE_UNREADABLE',
  label: 'Sync stopped',
  title: write
      ? "Syncter can't write to “$folder”"
      : "Syncter can't read “$folder”",
  message: 'Nothing was changed.',
  actionLabel: write ? 'Choose another folder' : 'Choose the folder again',
  secondaryActionLabel: 'Try again',
  tone: UiErrorTone.error,
);

/// The phone heads-up and desktop notification body for a
/// background or scheduled folder sync stopped by folder access.
UiErrorCopy syncStoppedNotificationCopy({
  required bool write,
  required String folder,
}) => UiErrorCopy(
  code: write ? 'DEST_PERMISSION_DENIED' : 'SOURCE_UNREADABLE',
  title: 'Sync stopped',
  message: write
      ? "Syncter can't write to “$folder”. Open Syncter to choose another folder."
      : "Syncter can't read “$folder”. Open Syncter to choose it again.",
  tone: UiErrorTone.error,
);

/// The pair row and run status line of a stopped pair.
String syncStoppedStatusLine({required bool write, required String folder}) =>
    write
    ? "Sync stopped · Can't write $folder"
    : "Sync stopped · Can't read $folder";

/// What stopped a sync before it changed anything. [reason] is the engine's
/// `review.reason`: many files of [folder] deleted, every file of it changed,
/// or, without a reason, the folder empty.
String syncStopCause({required String reason, required String folder}) =>
    switch (reason) {
      'many_deleted' => 'Many files were deleted from “$folder”',
      'all_changed' => 'Every file in “$folder” was changed',
      _ => '“$folder” is empty',
    };

/// The amber card on a pair whose run stopped because
/// one side became empty or changed too much. [copy] is the copy case (an
/// empty destination), [folder] that side's folder name.
UiErrorCopy syncEmptySideCardCopy({
  required bool copy,
  required String folder,
  String reason = '',
}) => UiErrorCopy(
  code: 'SOURCE_EMPTY',
  label: 'Sync stopped',
  title: syncStopCause(reason: reason, folder: folder),
  message: copy ? 'Nothing was copied.' : 'Nothing was deleted.',
  actionLabel: 'Review',
  secondaryActionLabel: 'Try again',
  tone: UiErrorTone.warning,
);

/// The pair row and run status line of an empty-side
/// stop, and the waiting line of a run in its three tries.
String syncEmptySideStatusLine({required String folder, String reason = ''}) =>
    'Sync stopped · ${syncStopCause(reason: reason, folder: folder)}';

/// The phone heads-up and desktop notification body of a
/// background folder sync stopped because one side became empty or changed too
/// much.
UiErrorCopy syncEmptySideNotificationCopy({
  required bool copy,
  required String folder,
  String reason = '',
}) => UiErrorCopy(
  code: 'SOURCE_EMPTY',
  title: copy
      ? 'Sync stopped, nothing was copied'
      : 'Sync stopped, nothing was deleted',
  message:
      '${syncStopCause(reason: reason, folder: folder)}'
      '${reason.isEmpty ? ' on this device' : ''}. Check the folder, or '
      'review what a sync would ${copy ? 'copy' : 'delete'}.',
  actionLabel: 'Review',
  tone: UiErrorTone.warning,
);

/// The REVIEW sheet title, from the review's exact count.
String syncReviewSheetTitle({
  required bool copy,
  required int count,
  String reason = '',
}) => copy
    ? 'Copy $count ${count == 1 ? 'file' : 'files'}'
          '${reason.isEmpty ? ' again' : ''}?'
    : 'Delete $count ${count == 1 ? 'file' : 'files'}?';

/// The REVIEW sheet subtitle: why the sync stopped and what confirming does.
String syncReviewSheetSubtitle({
  required bool copy,
  required String pairName,
  required int count,
  String reason = '',
}) {
  final files = '$count ${count == 1 ? 'file' : 'files'}';
  final why = switch (reason) {
    'many_deleted' => 'Many files were deleted from one side of $pairName',
    'all_changed' => 'Every file on one side of $pairName was changed',
    _ when copy => 'The destination of $pairName is empty',
    _ => 'One side of $pairName is empty',
  };
  final what = !copy
      ? 'delete $files from the other side'
      : reason.isEmpty
      ? 'copy $files again'
      : 'copy $files to the other side';
  return '$why, so this sync would $what. Confirming runs it once; the '
      'protection stays on for later runs.';
}

/// Folder-sync variant of [skippedFilesBody]; a sync state
/// never says "backed up".
String syncSkippedFilesBody(String subject) =>
    'The rest of $subject is synced.';

UiErrorCopy syncSourceEmptyCopy(String? subject) => UiErrorCopy(
  title: 'Sync stopped, nothing was deleted',
  message:
      '“${subject ?? 'Documents'}” is empty on this device. Check the folder, '
      'or review what a sync would delete.',
  actionLabel: 'Review',
  tone: UiErrorTone.warning,
);

UiErrorCopy passwordBackupsWaitCopy() => const UiErrorCopy(
  title: 'Backups wait for your password',
  message:
      'The background key is off, so backups run only while Syncter is open.',
  actionLabel: 'Turn on',
  tone: UiErrorTone.warning,
);

UiErrorCopy popupBlockedCopy() => const UiErrorCopy(
  title: 'The sign-in window was blocked',
  message: 'Allow pop-ups for this site, then try again.',
  actionLabel: 'Retry',
  tone: UiErrorTone.warning,
);

UiErrorCopy downloadBlockedCopy() => const UiErrorCopy(
  title: 'The download was blocked',
  message: 'Allow downloads for this site, then try again.',
  actionLabel: 'Retry',
  tone: UiErrorTone.warning,
);

UiErrorCopy browserStorageBlockedCopy() => const UiErrorCopy(
  title: "Syncter can't save in this browser",
  message:
      'The browser blocks storage or is full. Leave private mode or free some '
      'space.',
  actionLabel: 'Retry',
  tone: UiErrorTone.error,
);

UiErrorCopy passkeysUnsupportedCopy() => const UiErrorCopy(
  title: "Passkeys don't work here",
  message:
      'This browser or address does not support passkeys. Use your Syncter '
      'password.',
  tone: UiErrorTone.warning,
);

UiErrorCopy browserRestoreFolderLostCopy() => const UiErrorCopy(
  title: 'Choose the recovery folder again',
  message:
      'The browser forgot the folder after a reload. The recovery goes on '
      'from where it stopped.',
  actionLabel: 'Choose',
  tone: UiErrorTone.warning,
);

UiErrorCopy browserNoHttpsCopy() => const UiErrorCopy(
  title: "This page can't reach that server",
  message:
      'Browsers block servers without HTTPS. Use an https address or the '
      'Syncter app.',
  tone: UiErrorTone.warning,
);

UiErrorCopy clipboardBlockedCopy() => const UiErrorCopy(
  title: "Couldn't copy",
  message:
      'The browser blocked the clipboard. Select the text and copy it '
      'yourself.',
  tone: UiErrorTone.warning,
);

UiErrorCopy folderUnreadableCopy({String? subject}) => UiErrorCopy(
  label: 'Backup stopped',
  title: "A folder can't be read",
  message: 'Nothing was saved, so your last version is safe.',
  actionLabel: 'Try again',
  secondaryActionLabel: 'Change folders',
  tone: UiErrorTone.error,
);

/// Card on the Backup tab when a chosen folder cannot be read.
UiErrorCopy folderUnreadableCardCopy({String? subject}) => UiErrorCopy(
  label: 'Backup stopped',
  title: "A folder can't be read",
  message: subject == null
      ? 'Nothing was saved.'
      : 'Nothing was saved. $subject',
  actionLabel: 'View folder',
  tone: UiErrorTone.error,
);

/// Title of the list sheet opened by "View folder".
String unreadableFoldersSheetTitle(int count) =>
    '$count ${count == 1 ? 'folder' : 'folders'} can\'t be read';

/// One row in the unreadable-folder list sheet.
String unreadableFolderDetail(String path) => 'No permission · $path';

UiErrorCopy folderEmptyCopy({String? subject}) => UiErrorCopy(
  code: 'SOURCE_EMPTY',
  label: 'Nothing saved',
  title: 'This folder has no files',
  message: subject == null
      ? 'Choose a folder that contains files.'
      : '$subject. Choose a folder that contains files.',
  actionLabel: 'Choose folder',
  tone: UiErrorTone.warning,
);

UiErrorCopy filtersExcludeAllCopy({String? subject}) => UiErrorCopy(
  code: 'SOURCE_EMPTY',
  label: 'Nothing saved',
  title: 'Your filters exclude every file',
  message: subject == null
      ? 'Change the filters to back up.'
      : '$subject. Change the filters to back up.',
  actionLabel: 'Edit filters',
  tone: UiErrorTone.warning,
);

/// Unreadable files are skipped and listed; the rest of the backup is kept.
String skippedFilesTitle(int count) =>
    '$count ${count == 1 ? 'file' : 'files'} skipped';

String skippedFilesBody(String subject) => 'The rest of $subject is backed up.';

/// Status card title for a saved backup with skipped files.
String skippedCardTitle(int count) =>
    'Backed up,\n$count ${count == 1 ? 'file' : 'files'} skipped';

/// Card subtitle for a saved backup with skipped files.
String skippedCardSubtitle(String when, String backupName) =>
    '$when\n$backupName';

/// Human reason for a skipped file row. Folder-sync rows say "the sync"
/// instead of "the backup".
String skippedReasonLabel(String reason, {bool sync = false}) {
  switch (reason.trim()) {
    case 'permission':
      return 'No permission';
    case 'in_use':
      return 'Open in another app';
    case 'missing':
      return sync ? 'Deleted during the sync' : 'Deleted during the backup';
    default:
      return sync ? "Couldn't be synced" : "Couldn't be backed up";
  }
}

/// Icon for a skipped file row.
String skippedReasonIcon(String reason) {
  switch (reason.trim()) {
    case 'permission':
    case 'in_use':
      return 'file-lock';
    default:
      return 'file-x';
  }
}

/// Title of the unreadable-folder list sheet.
String unreadableFoldersBody() =>
    'Nothing was saved, so your last version is safe.';

// ---------------------------------------------------------------------------
// Code mapping
// ---------------------------------------------------------------------------

UiErrorCopy? _copyForCode(
  Object error,
  String? code, {
  required UiErrorContext context,
  String? subject,
  required String details,
}) {
  if (code == null || code.isEmpty) return null;
  switch (code) {
    case 'PERMISSION_DENIED':
      return _withDetails(backupStoppedFileAccessCopy(subject), code, details);
    case 'SOURCE_UNREADABLE':
      if (context == UiErrorContext.folderSync && subject != null) {
        return _withDetails(
          syncStoppedCardCopy(write: false, folder: subject),
          code,
          details,
        );
      }
      return _withDetails(
        folderUnreadableCopy(subject: subject),
        code,
        details,
      );
    case 'SOURCE_EMPTY':
      if (context == UiErrorContext.folderSync) {
        return _withDetails(syncSourceEmptyCopy(subject), code, details);
      }
      if (_allExcluded(error)) {
        return _withDetails(
          filtersExcludeAllCopy(subject: subject),
          code,
          details,
        );
      }
      return _withDetails(folderEmptyCopy(subject: subject), code, details);
    case 'DEST_PERMISSION_DENIED':
      if (context == UiErrorContext.folderSync && subject != null) {
        return _withDetails(
          syncStoppedCardCopy(write: true, folder: subject),
          code,
          details,
        );
      }
      return _withDetails(folderUnwritableCopy(subject), code, details);
    case 'RESTORE_PERMISSION_DENIED':
    case 'EXPORT_PERMISSION_DENIED':
      return _withDetails(folderUnwritableCopy(subject), code, details);
    case 'LOCAL_NETWORK_DENIED':
      return _withDetails(localNetworkDeniedCopy(), code, details);
    case 'DOWNLOAD_BLOCKED':
      return _withDetails(downloadBlockedCopy(), code, details);
    case 'STORAGE_UNAVAILABLE':
      return _withDetails(browserStorageBlockedCopy(), code, details);
    case 'LOCKED_FILE':
      return _withDetails(lockedFileCopy(subject), code, details);
    case 'PATH_TOO_LONG':
      return _withDetails(pathTooLongCopy(), code, details);
    case 'REPOSITORY_CHANGED':
      return UiErrorCopy(
        code: code,
        title: 'Another backup is stored here now',
        message:
            'Check the drive or server. To use the other backup, connect it '
            'again.',
        tone: UiErrorTone.error,
        details: details,
      );
    case 'LOCK_DAMAGED':
      return UiErrorCopy(
        code: code,
        title: 'A lock of this backup is damaged',
        message:
            'If no other device uses this backup, open Unlock backup in its '
            'settings and remove all locks. Then try again.',
        tone: UiErrorTone.error,
        details: details,
      );
    case 'BUSY':
      return UiErrorCopy(
        code: code,
        title: 'This backup is in use on this device',
        message: 'Wait until the running job ends, then try again.',
        tone: UiErrorTone.warning,
        details: details,
      );
    case 'INVALID_POLICY':
      return UiErrorCopy(
        code: code,
        title: 'Check the keep counts',
        message: 'Each count must be 0 or more.',
        tone: UiErrorTone.error,
        details: details,
      );
    case pruneNoVersionsCode:
      return UiErrorCopy(
        code: code,
        title: 'No versions are left',
        message: 'The space is freed after the next backup.',
        details: details,
      );
    case 'UPLOAD_SESSION_EXPIRED':
      return UiErrorCopy(
        code: code,
        title: 'Choose the files again',
        message:
            'The browser no longer has these files. Choose them again, then '
            'start the backup.',
        tone: UiErrorTone.error,
        details: details,
      );
    case 'DISK_FULL':
      return UiErrorCopy(
        code: code,
        title: 'There is not enough space on the destination',
        message: 'Free up space and try again.',
        tone: UiErrorTone.error,
        details: details,
      );
    case 'HOST_KEY_CHANGED':
      return UiErrorCopy(
        code: code,
        title: 'This server shows a new identity',
        message:
            'It was set up again, or another computer answers in its place. '
            'If you know why, choose Reconnect and sign in again.',
        actionLabel: 'Reconnect',
        tone: UiErrorTone.warning,
        details: details,
      );
    case 'LOGIN_EXISTS':
      return UiErrorCopy(
        code: code,
        title: 'This name is already in use',
        message:
            'Another connection with this name signs in somewhere else. '
            'Use another name, or reconnect that connection.',
        tone: UiErrorTone.error,
        details: details,
      );
    case 'LOGIN_OTHER_SPACE':
      return UiErrorCopy(
        code: code,
        title: 'This storage belongs to another space',
        message: 'Use storage from this workspace, or add a new one.',
        tone: UiErrorTone.error,
        details: details,
      );
    case 'NOT_SIGNED_IN':
      return UiErrorCopy(
        code: code,
        title: 'Sign in to use this workspace',
        message: 'Sign in to your account, then try again.',
        tone: UiErrorTone.error,
        details: details,
      );
    // Answers of the Syncter server, and of the engine that renews the session.
    case 'invalid_token':
    case 'session_ended':
    case 'device_wipe_required':
      return UiErrorCopy(
        code: code,
        title: 'Your sign-in to Syncter has ended',
        message: 'Sign in to your account again, then try once more.',
        tone: UiErrorTone.error,
        details: details,
      );
    case 'busy':
    case 'rate_limited':
      return UiErrorCopy(
        code: code,
        title: 'Too many attempts right now',
        message: 'Wait a few minutes, then try again.',
        tone: UiErrorTone.error,
        details: details,
      );
    case 'network_error':
      return UiErrorCopy(
        code: code,
        message:
            'Could not reach the service. Check your connection and try again.',
        tone: UiErrorTone.error,
        details: details,
      );
    case 'permission_denied':
      return UiErrorCopy(
        code: code,
        title: "Your role doesn't allow that",
        message: 'Ask an admin to change your role.',
        tone: UiErrorTone.error,
        details: details,
      );
    default:
      return null;
  }
}

UiErrorCopy _withDetails(UiErrorCopy copy, String code, String details) =>
    UiErrorCopy(
      code: code,
      label: copy.label,
      title: copy.title,
      message: copy.message,
      actionLabel: copy.actionLabel,
      secondaryActionLabel: copy.secondaryActionLabel,
      tone: copy.tone,
      details: details,
    );

String? _errorCode(Object error) {
  if (error is String) return null;
  try {
    final dynamic value = error;
    final code = value.code;
    if (code is String && code.trim().isNotEmpty) return code.trim();
  } on Object {
    // Most errors have no stable code.
  }
  return null;
}

bool _allExcluded(Object error) {
  try {
    final dynamic value = error;
    if (value.allExcluded == true) return true;
  } on Object {
    // Fall through to the payload map.
  }
  try {
    final dynamic value = error;
    final data = value.data;
    if (data is Map && data['all_excluded'] == true) return true;
  } on Object {
    // No payload.
  }
  return false;
}

/// The storage's own sign-in failed, not the key of the backup.
bool _storageRefusedSignIn(String lowerCaseText) =>
    lowerCaseText.contains('unable to authenticate') ||
    lowerCaseText.contains('invalidaccesskeyid') ||
    lowerCaseText.contains('signaturedoesnotmatch') ||
    lowerCaseText.contains('attempted logon is invalid') ||
    lowerCaseText.contains('logon failure') ||
    lowerCaseText.contains('authentication failed');

String _legacyMessage(Object error, String fallback) {
  final text = error.toString().toLowerCase();
  if (text.contains('timeout') || text.contains('timed out')) {
    return 'That took too long and timed out. Check your connection and try again.';
  }
  if (_storageRefusedSignIn(text)) {
    return 'The storage refused the sign-in. Check the user name, password or keys and try again.';
  }
  if (text.contains('wrong_password') ||
      text.contains('wrong password') ||
      text.contains('invalid password') ||
      text.contains('incorrect password') ||
      text.contains('auth_error')) {
    return 'That password is incorrect for this repository.';
  }
  if (text.contains('repository_locked') ||
      text.contains('repository locked') ||
      text.contains('locked by another')) {
    return 'The repository is busy with another operation. Wait a moment and try again.';
  }
  if (text.contains('not_initialized') ||
      text.contains('repository_does_not_exist') ||
      text.contains('repository does not exist') ||
      text.contains('not a restic repository') ||
      text.contains('unknown repository')) {
    return 'That repository could not be opened. Check that it exists and that the location is correct.';
  }
  if (text.contains('no such file or directory') ||
      text.contains('file not found') ||
      text.contains('directory not found')) {
    return 'That folder could not be found. Choose another destination and try again.';
  }
  if (text.contains('incomplete_source_data') ||
      text.contains('incomplete source data')) {
    return 'Some files were skipped because they could not be read. Try again, or exclude files that are in use.';
  }
  if (text.contains('restore_error') ||
      text.contains('restore_permission_denied')) {
    return 'The restore could not be completed. Check the destination folder and try again.';
  }
  if (text.contains('load_error') ||
      text.contains('invalid_id') ||
      text.contains('invalid snapshot')) {
    return 'That restore point could not be opened. Refresh the list and choose another one.';
  }
  if (text.contains('io_error') || text.contains('blob_error')) {
    return 'Some files could not be written. Check the destination folder, free space, and permissions, then try again.';
  }
  if (text.contains('repo_error')) {
    return 'The repository could not be opened. Check its location and password, then try again.';
  }
  if (text.contains('unauthor') ||
      text.contains('invalid token') ||
      text.contains('session expired')) {
    return 'Your sign-in has expired or is invalid. Sign in again and retry.';
  }
  if (text.contains('no internet') ||
      text.contains('network') ||
      text.contains('socket') ||
      text.contains('connection refused') ||
      text.contains('connection failed') ||
      text.contains('failed to connect') ||
      text.contains('no such host') ||
      text.contains('no route to host') ||
      text.contains('host unreachable')) {
    return 'Could not reach the service. Check your connection and try again.';
  }
  if (text.contains('permission denied') ||
      text.contains('access denied') ||
      text.contains('forbidden')) {
    return 'Access was denied. Check the credentials or permissions and try again.';
  }
  if (text.contains('your own app could not be read')) {
    return 'Your own OAuth app could not be read. Enter its client ID and secret again, then connect.';
  }
  if (text.contains('no space') ||
      text.contains('disk full') ||
      text.contains('insufficient storage')) {
    return 'There is not enough space on the destination. Free up space and try again.';
  }
  if (text.contains('no repository')) {
    return 'No repository is selected. Choose a repository and try again.';
  }
  if (text.contains('unsupported_platform') ||
      text.contains('not available in this') ||
      text.contains('only available in the')) {
    return 'This action is not available in this version of the app. Open Syncter on a supported platform and try again.';
  }
  if (text.contains('cancel')) {
    return 'The operation was cancelled.';
  }
  if (text.contains('not found') || text.contains('not_found')) {
    return 'That item could not be found. It may have been removed or renamed.';
  }
  if (text.contains('already exists')) {
    return 'That name is already in use. Choose a different one.';
  }
  return fallback;
}
