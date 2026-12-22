import 'package:flutter/material.dart';

import '../../../core/widgets/tone/tone_toast.dart';
import '../application/file_actions_controller.dart';
import '../domain/location_models.dart';

/// Short text for a failed Files action. Engine messages can name remotes or
/// paths, so only the code picks the text.
String filesErrorMessage(Object error) {
  if (error is ActionDenied) return "This place doesn't allow that.";
  final code = error is LocationsException ? error.code : '';
  return switch (code) {
    'CAPABILITY_DENIED' => "This place doesn't allow that.",
    'NAME_EXISTS' => 'An item with that name is already here.',
    'INVALID_NAME' => "That name can't be used.",
    'REPOSITORY_WRITE_BLOCKED' =>
      "Syncter's backups can't be changed from Files.",
    'PROTECTED_FOLDER' => "Syncter's own data can't be changed here.",
    'PLACE_REFUSED' => "Syncter's own folders can't be added here.",
    'TRASH_FAILED' => "Couldn't move it to the Trash.",
    'NOT_FOUND' => "That item isn't there any more.",
    _ => "Couldn't finish that. Try again.",
  };
}

/// Shows the error of a failed Files action as an error toast.
void showFilesError(BuildContext context, Object error) {
  if (!context.mounted) return;
  showToneToast(
    context,
    message: filesErrorMessage(error),
    type: ToneToastType.error,
  );
}
