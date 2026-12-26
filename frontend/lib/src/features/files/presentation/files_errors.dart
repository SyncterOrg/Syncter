import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/repository.dart' show FfiException;
import '../../../core/notifications/root_navigator_key.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../account/presentation/account_messages.dart';
import '../../permissions/application/ask_for_file_access.dart';
import '../application/file_actions_controller.dart';
import '../domain/location_models.dart';

/// Short text for a failed Files action. Engine messages can name remotes or
/// paths, so only the code picks the text.
String filesErrorMessage(Object error) {
  if (error is ActionDenied) return "This place doesn't allow that.";
  // Asking for an approval goes through the account.
  if (error is FfiException) {
    // The shared text of this code is for the person who sets approvals up.
    if (error.code == 'approver_missing') return error.message;
    return accountErrorText(
      error,
      fallback: "Couldn't ask for approval. Try again.",
    );
  }
  final code = error is LocationsException ? error.code : '';
  return switch (code) {
    'CAPABILITY_DENIED' => "This place doesn't allow that.",
    'NAME_EXISTS' => 'An item with that name is already here.',
    'INVALID_NAME' => "That name can't be used.",
    'SAME_PLACE' =>
      'Both places are the same folder, so there is nothing to do.',
    'REPOSITORY_WRITE_BLOCKED' =>
      "Syncter's backups can't be changed from Files.",
    'PROTECTED_FOLDER' => "Syncter's own data can't be changed here.",
    'PLACE_REFUSED' => "Syncter's own folders can't be used here.",
    'TRASH_FAILED' => "Couldn't move it to the Trash.",
    'NOT_FOUND' => "That item isn't there any more.",
    'INVALID_INPUT' => "That doesn't work for this item.",
    'INVALID_LOCATION' ||
    'UNKNOWN_LOCATION' => "This place isn't set up on this device any more.",
    'REPOSITORY_NOT_CONNECTED' => "This backup isn't connected on this device.",
    'REPO_ERROR' =>
      "Couldn't read this backup. Check the connection and try again.",
    'LIST_ERROR' =>
      "Couldn't read this folder. Check the connection and try again.",
    'IO_ERROR' =>
      "Couldn't read or write that item. Check the disk and the connection.",
    'STORE_ERROR' => "Couldn't save this on your device. Try again.",
    'VAULT_LOCKED' => 'Unlock Syncter, then try again.',
    'PAIR_KEY_MISSING' =>
      "This device doesn't have the key of this folder pair. "
          'Run the pair once, or sign in to your account.',
    'KEPT_WITH_FOLDER' =>
      'This item is kept with its folder. Stop keeping the folder instead.',
    'NOT_ENOUGH_SPACE' => "This device has no room for the copy that a restore to this place needs. Free up some space, then try again.",
    'PAGE_LEFT' =>
      "The restore didn't start, because you left the page. Start it again.",
    'JOB_STATE' => 'This transfer has already moved on.',
    _ =>
      uiErrorCopyForCode(code)?.fullText ?? "Couldn't finish that. Try again.",
  };
}

/// Whether a folder of this phone can be picked. Android hides most files until
/// the person allows file access: a folder would be shown and copied in part.
Future<bool> fileAccessAllowed(BuildContext context, WidgetRef ref) async {
  if (await askForFileAccess(ref)) return true;
  if (context.mounted) {
    showToneToast(
      context,
      message: fileAccessStillOffCopy().message,
      type: ToneToastType.error,
    );
  }
  return false;
}

/// Shows the error of a failed Files action as an error toast. Without a
/// [context], because the person left that folder meanwhile, it comes up over
/// the screen they are on now.
void showFilesError(BuildContext? context, Object error) {
  final place = context ?? rootToastAnchorKey.currentContext;
  if (place == null || !place.mounted) return;
  showToneToast(
    place,
    message: filesErrorMessage(error),
    type: ToneToastType.error,
  );
}
