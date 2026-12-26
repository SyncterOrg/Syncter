import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugPrint, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/platform/extracted_file_actions.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../application/backup_places.dart';
import '../application/file_actions_controller.dart' show ActionDenied;
import '../application/files_providers.dart';
import '../application/transfer_queue.dart';
import '../domain/backup_versions.dart';
import '../domain/file_actions.dart';
import '../domain/folder_path.dart';
import '../domain/location_models.dart';
import 'backup_copy_out.dart';
import 'destination_picker.dart';
import 'files_errors.dart';
import 'files_image.dart';

var _requestSeq = 0;

/// A request ID for one engine copy, so it can be cancelled.
String _newRequestId() {
  _requestSeq++;
  return 'files-${DateTime.now().microsecondsSinceEpoch}-$_requestSeq';
}

/// The file actions a file's menu adds to the entry actions: open and
/// preview for a file, download for a connection item.
List<FileAction> fileMenuActions(
  FileLocation location,
  List<FileEntry> entries,
) {
  if (!location.capabilities.read) return const [];
  final single = entries.length == 1 ? entries.first : null;
  return [
    if (single != null && !single.isFolder) FileAction.open,
    if (single != null && !single.isFolder && isPreviewable(single.name))
      FileAction.preview,
    if (location.isConnection) FileAction.download,
  ];
}

/// Opens [entry] with the system app. A file on a connection or in a backup
/// is fetched first, under the open limit; the other app gets that copy.
Future<void> openFileFlow(
  BuildContext context,
  WidgetRef ref,
  FileEntry entry, {
  required String placeTitle,
}) async {
  final path = await _fetchLocalPath(
    context,
    ref,
    entry,
    placeTitle: placeTitle,
  );
  if (path == null || !context.mounted) return;
  // Asked once the file is here: a one-time approval is spent when given.
  if (!await approveCopyOut(context, ref, entries: [entry])) return;
  if (!context.mounted) return;
  final error = await openExtractedFile(path);
  if (!context.mounted) return;
  if (error == null) {
    if (_opensACopy(entry)) {
      showToneToast(
        context,
        message: 'This is a copy',
        sub: "Changes to it aren't saved to $placeTitle.",
      );
    }
  } else {
    debugPrint('[FilesOpen] open failed');
    showToneToast(
      context,
      message: 'Couldn\'t open this file on this device.',
      type: ToneToastType.error,
    );
  }
}

/// Shows an image in a full-screen viewer. Other types get their menu from
/// the caller, which checks [isPreviewable] first.
Future<void> previewFileFlow(
  BuildContext context,
  WidgetRef ref,
  FileEntry entry, {
  required String placeTitle,
}) async {
  final path = await _fetchLocalPath(
    context,
    ref,
    entry,
    placeTitle: placeTitle,
  );
  if (path == null || !context.mounted) return;
  await Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => _PreviewScreen(name: entry.name, path: path),
    ),
  );
}

/// Downloads [entries] from connections into a folder the person picks.
Future<void> downloadFlow(
  BuildContext context,
  WidgetRef ref, {
  required List<FileEntry> entries,
  required String fromPlace,
}) async {
  if (entries.isEmpty) return;
  if (!await fileAccessAllowed(context, ref)) return;
  final folder = await ref.read(downloadFolderPickerProvider)();
  if (folder == null || folder.trim().isEmpty || !context.mounted) return;
  try {
    await ref
        .read(transferQueueProvider.notifier)
        .addDownloads(
          sources: [for (final entry in entries) entry.id],
          folder: folder,
          places: (from: fromPlace, to: p.basename(folder)),
        );
  } catch (error) {
    debugPrint('[FilesDownload] failed: ${error.runtimeType}');
    showFilesError(context.mounted ? context : null, error);
  }
}

/// Asks for files (or one folder) and queues an upload for each, into
/// [dest]. Phones do not offer a folder on iOS.
Future<void> uploadFlow(
  BuildContext context,
  WidgetRef ref, {
  required FolderPath dest,
}) async {
  final folderAllowed = defaultTargetPlatform != TargetPlatform.iOS;
  final folder = await showToneSheet<bool>(
    context,
    title: 'Upload',
    builder: (sheetContext) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneListRow(
          title: 'Upload files…',
          leading: const ToneRowGlyph('hard-drive-upload'),
          trailingChevron: false,
          onTap: () => Navigator.of(sheetContext).pop(false),
        ),
        if (folderAllowed)
          ToneListRow(
            title: 'Upload a folder…',
            leading: const ToneRowGlyph('folder'),
            trailingChevron: false,
            onTap: () => Navigator.of(sheetContext).pop(true),
          ),
      ],
    ),
  );
  if (folder == null || !context.mounted) return;
  if (folder && !await fileAccessAllowed(context, ref)) return;
  final paths = await ref.read(uploadPickerProvider)(folder: folder);
  if (!context.mounted) return;
  await uploadPaths(context, ref, paths: paths, dest: dest);
}

/// Queues one upload job per path into [dest]. Dropped items come through
/// here too. A place that takes no new items refuses the upload.
Future<void> uploadPaths(
  BuildContext context,
  WidgetRef ref, {
  required List<String> paths,
  required FolderPath dest,
}) async {
  if (paths.isEmpty || dest.isThisDeviceRoot) return;
  try {
    final location = await ref.read(
      folderLocationProvider(dest.locationId).future,
    );
    if (!location.capabilities.write) {
      throw const ActionDenied(FileAction.copyTo);
    }
    await ref
        .read(transferQueueProvider.notifier)
        .addUploads(
          paths: paths,
          dest: dest.locationId,
          places: (from: 'This device', to: dest.place.title),
        );
  } catch (error) {
    debugPrint('[FilesUpload] failed: ${error.runtimeType}');
    showFilesError(context.mounted ? context : null, error);
  }
}

/// Whether [entry] opens as a copy: it is not a file on this device.
bool _opensACopy(FileEntry entry) =>
    entry.id.startsWith('conn:') || isSnapshotLocationId(entry.id);

/// The local path of [entry]. A file on this device is read in place. A file
/// on a connection or in a backup is copied first, under [openLimitBytes]: a
/// progress sheet with Cancel shows while it copies, and a file above the
/// limit gets the too-large sheet. Null when the file cannot be opened.
Future<String?> _fetchLocalPath(
  BuildContext context,
  WidgetRef ref,
  FileEntry entry, {
  required String placeTitle,
}) async {
  final service = ref.read(locationsServiceProvider);
  final requestId = _newRequestId();
  if (!_opensACopy(entry)) {
    try {
      return (await service.localCopy(id: entry.id, requestId: requestId)).path;
    } catch (error) {
      debugPrint('[FilesOpen] local path failed: ${error.runtimeType}');
      if (context.mounted) showFilesError(context, error);
      return null;
    }
  }

  final inBackup = isSnapshotLocationId(entry.id);
  if (inBackup && entry.size > openLimitBytes) {
    await _showTooLarge(context, ref, entry, placeTitle: placeTitle);
    return null;
  }

  var cancelled = false;
  var closed = false;
  // Pops the progress sheet once, whichever side ends first.
  void closeSheet() {
    if (closed) return;
    closed = true;
    if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
  }

  unawaited(
    showToneSheet<void>(
      context,
      title: entry.name,
      barrierDismissible: false,
      builder: (sheetContext) => _FetchBody(
        name: entry.name,
        onCancel: () => Navigator.of(sheetContext).pop(),
      ),
    ).then((_) {
      if (closed) return;
      // Closed by the person: with Cancel, the X, Back or Escape.
      closed = true;
      cancelled = true;
      // The engine can only stop every read from a backup at once, also
      // one of another screen. This one ends in the engine's own cache.
      if (inBackup) return;
      service.cancelLocalCopy(requestId).ignore();
    }),
  );

  try {
    final path = inBackup
        ? await ref.read(backupItemCopyProvider)(entry)
        : (await service.localCopy(
            id: entry.id,
            requestId: requestId,
            maxBytes: openLimitBytes,
          )).path;
    closeSheet();
    return cancelled ? null : path;
  } catch (error) {
    closeSheet();
    if (cancelled || !context.mounted) return null;
    final code = error is LocationsException ? error.code : '';
    if (code == 'TOO_LARGE') {
      await _showTooLarge(context, ref, entry, placeTitle: placeTitle);
    } else if (code != 'CANCELLED') {
      debugPrint('[FilesOpen] fetch failed: ${error.runtimeType} $code');
      showFilesError(context, error);
    }
    return null;
  }
}

/// The sheet for a file above the open limit: download it instead, or copy it
/// out of its backup.
Future<void> _showTooLarge(
  BuildContext context,
  WidgetRef ref,
  FileEntry entry, {
  required String placeTitle,
}) async {
  final inBackup = isSnapshotLocationId(entry.id);
  final go = await showToneSheet<bool>(
    context,
    title: 'This file is too large to open here',
    builder: (sheetContext) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          inBackup
              ? 'Copy it to a folder on this device to open it.'
              : 'Download it to this device to open it.',
          style: context.toneCaption,
        ),
        const SizedBox(height: 20),
        ToneButton(
          label: inBackup ? 'Copy to…' : 'Download',
          expand: true,
          onPressed: () => Navigator.of(sheetContext).pop(true),
        ),
        const SizedBox(height: 8),
        ToneButton(
          label: 'Not now',
          kind: ToneButtonKind.quiet,
          height: 44,
          expand: true,
          onPressed: () => Navigator.of(sheetContext).pop(false),
        ),
      ],
    ),
  );
  if (go != true || !context.mounted) return;
  if (inBackup) {
    return transferFlow(
      context,
      ref,
      entries: [entry],
      move: false,
      sourcePlaceTitle: placeTitle,
    );
  }
  await downloadFlow(context, ref, entries: [entry], fromPlace: placeTitle);
}

/// The "Fetching" sheet: a moving bar and Cancel.
class _FetchBody extends StatelessWidget {
  const _FetchBody({required this.name, required this.onCancel});

  final String name;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Fetching “$name”…', style: context.toneCaption),
        const SizedBox(height: 16),
        const ToneProgressBar(indeterminate: true),
        const SizedBox(height: 20),
        ToneButton(
          label: 'Cancel',
          kind: ToneButtonKind.quiet,
          height: 44,
          expand: true,
          onPressed: onCancel,
        ),
      ],
    );
  }
}

/// Full-screen image viewer. Escape and the close button leave it.
class _PreviewScreen extends StatelessWidget {
  const _PreviewScreen({required this.name, required this.path});

  final String name;
  final String path;

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).maybePop(),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: 'Close',
                        icon: const QuietGlyph(
                          'x',
                          size: 20,
                          color: Colors.white,
                        ),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      Expanded(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: InteractiveViewer(
                    child: Center(child: filePicture(name, path)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
