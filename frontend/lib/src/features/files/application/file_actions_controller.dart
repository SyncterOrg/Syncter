import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../domain/file_actions.dart';
import '../domain/location_models.dart';
import '../domain/transfer_job.dart';
import '../domain/typed_path.dart';
import 'files_providers.dart';
import 'folder_entries.dart';
import 'transfer_queue.dart';

part 'file_actions_controller.g.dart';

/// Thrown before a call when the place does not allow the action. The
/// engine would refuse it too.
class ActionDenied implements Exception {
  const ActionDenied(this.action);

  final FileAction action;

  @override
  String toString() => 'ActionDenied(${action.name})';
}

/// New folder, rename, delete, and copy or move. Each call reads the
/// place's capabilities first, then runs the engine call, then refreshes the
/// folders it changed.
///
/// Kept alive: the screen may leave before an engine call ends.
@Riverpod(keepAlive: true)
class FileActionsController extends _$FileActionsController {
  @override
  void build() {}

  Future<FileEntry> newFolder({
    required String parentId,
    required String name,
  }) async {
    final location = await _locationOf(parentId);
    _require(location, FileAction.newFolder, isFolder: true);
    final entry = await ref
        .read(fileActionsServiceProvider)
        .newFolder(parent: parentId, name: name);
    _refreshFolder(parentId);
    return entry;
  }

  Future<FileEntry> rename({
    required FileEntry entry,
    required String parentId,
    required String name,
  }) async {
    final location = await _locationOf(entry.id);
    _require(location, FileAction.rename, isFolder: entry.isFolder);
    final renamed = await ref
        .read(fileActionsServiceProvider)
        .rename(id: entry.id, name: name);
    _refreshFolder(parentId);
    return renamed;
  }

  Future<void> delete({
    required FileEntry entry,
    required String parentId,
  }) async {
    final location = await _locationOf(entry.id);
    _require(location, FileAction.delete, isFolder: entry.isFolder);
    await ref.read(fileActionsServiceProvider).delete(entry.id);
    _refreshFolder(parentId);
  }

  /// Throws when the two places do not allow the copy or move.
  Future<void> checkTransfer({
    required FileEntry entry,
    required String destFolderId,
    required bool move,
  }) async {
    final source = await _locationOf(entry.id);
    final dest = await _locationOf(destFolderId);
    if (!canTransfer(move: move, source: source, dest: dest)) {
      throw ActionDenied(move ? FileAction.moveTo : FileAction.copyTo);
    }
  }

  /// Copies or moves [entry] into [destFolderId]. The job runs in the
  /// background; clashes come back through the transfer queue.
  Future<TransferJob> transfer({
    required FileEntry entry,
    required String destFolderId,
    required bool move,
    required TransferPlaces places,
  }) async {
    await checkTransfer(entry: entry, destFolderId: destFolderId, move: move);
    // The activity list keeps the queue.
    // ignore: riverpod_lint/only_use_keep_alive_inside_keep_alive
    return ref
        .read(transferQueueProvider.notifier)
        .add(
          kind: move ? TransferKind.move : TransferKind.copy,
          source: entry.id,
          dest: destFolderId,
          places: places,
        );
  }

  Future<FileLocation> _locationOf(String id) =>
      ref.read(locationsServiceProvider).resolve(id);

  void _require(
    FileLocation location,
    FileAction action, {
    required bool isFolder,
  }) {
    if (!allows(location, action, isFolder: isFolder)) {
      throw ActionDenied(action);
    }
  }

  /// Folder listings are cached by the engine; a write needs a fresh read.
  /// Only a folder on screen is refreshed.
  void _refreshFolder(String folderId) {
    final changed = locationKey(folderId);
    refreshOpenListings(ref, (id) => locationKey(id) == changed);
  }
}
