import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/database/app_database.dart';
import '../../../core/ffi/locations_bridge.dart';
import '../../../core/ffi/scheduler_transport.dart';
import '../../permissions/data/folder_permission_service.dart';
import '../data/file_actions_service.dart';
import '../data/files_preferences_store.dart';
import '../data/locations_service.dart';
import '../data/name_index_service.dart';
import '../data/pins_service.dart';
import '../data/transfers_service.dart';
import '../domain/location_models.dart';

part 'files_providers.g.dart';

@Riverpod(keepAlive: true)
LocationsService locationsService(Ref ref) => LocationsService(invokeLocations);

@Riverpod(keepAlive: true)
FileActionsService fileActionsService(Ref ref) =>
    FileActionsService(invokeLocations);

@riverpod
TransfersService transfersService(Ref ref) => TransfersService(invokeLocations);

/// Lets transfers go on at once that wait for the vault, the account or a
/// folder, after one of them opened. When another Syncter process holds the
/// queue, they go on there: two queues would run the same transfer twice.
@riverpod
Future<void> Function() continueTransfers(Ref ref) => () async {
  if (kIsWeb) return;
  try {
    if (!ref.read(schedulerTransportProvider).state().leaseHeld) return;
    await ref.read(transfersServiceProvider).start();
  } on Object catch (error) {
    debugPrint('[Transfers] not started: ${error.runtimeType}');
  }
};

@riverpod
PinsService pinsService(Ref ref) => PinsService(invokeLocations);

@Riverpod(keepAlive: true)
NameIndexService nameIndexService(Ref ref) => NameIndexService(invokeLocations);

@Riverpod(keepAlive: true)
FilesPreferencesStore filesPreferencesStore(Ref ref) =>
    DatabaseFilesPreferencesStore(ref.watch(appDatabaseProvider));

/// Asks for a folder. An iPhone needs the app's own picker: FilePicker keeps
/// no access to the folder there.
Future<String?> _pickFolder(Ref ref, String title) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
    return FilePicker.getDirectoryPath(dialogTitle: title);
  }
  final picked = await ref.read(folderPermissionServiceProvider).pickFolder();
  return picked?.path;
}

/// Asks for a folder on this device. Tests replace it with a fake picker.
@riverpod
Future<String?> Function() folderPicker(Ref ref) =>
    () => _pickFolder(ref, 'Add a folder');

/// Asks for the folder at [root], which the system opens to the app once the
/// person confirms it. Tests replace it with a fake.
@riverpod
Future<String?> Function(String root) closedFolderPicker(Ref ref) =>
    (root) => FilePicker.getDirectoryPath(
      dialogTitle: 'Choose this folder',
      initialDirectory: root,
    );

/// Asks for the folder a download goes into. Tests replace it with a fake.
@riverpod
Future<String?> Function() downloadFolderPicker(Ref ref) =>
    () => _pickFolder(ref, 'Download to');

/// Asks for files, or for one folder when [folder] is true, to upload.
/// Returns their paths. Tests replace it with a fake.
@riverpod
Future<List<String>> Function({required bool folder}) uploadPicker(Ref ref) =>
    ({required bool folder}) async {
      if (folder) {
        final path = await FilePicker.getDirectoryPath(
          dialogTitle: 'Upload a folder',
        );
        return [if (path != null && path.isNotEmpty) path];
      }
      final files = await FilePicker.pickFiles(dialogTitle: 'Upload files');
      return [
        for (final file in files)
          if (file.path != null && file.path!.isNotEmpty) file.path!,
      ];
    };

/// Capabilities of a folder's place, for showing New folder and the like.
@riverpod
Future<FileLocation> folderLocation(Ref ref, String id) =>
    ref.watch(locationsServiceProvider).resolve(id);
