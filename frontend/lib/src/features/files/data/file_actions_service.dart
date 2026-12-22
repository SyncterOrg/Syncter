import 'dart:convert';

import '../domain/location_models.dart';
import 'engine_call.dart';

/// New folder, rename and delete. The engine checks capability, names and
/// repository write blocks on each call.
class FileActionsService {
  const FileActionsService(this._invoke);

  final LocationsInvoker _invoke;

  Future<FileEntry> newFolder({
    required String parent,
    required String name,
  }) async {
    final data = await callEngine(
      _invoke,
      'newFolder',
      jsonEncode({'parent': parent, 'name': name}),
    );
    return FileEntry.fromJson(data);
  }

  /// Renames in place. Returns the entry under its new ID.
  Future<FileEntry> rename({required String id, required String name}) async {
    final data = await callEngine(
      _invoke,
      'rename',
      jsonEncode({'id': id, 'name': name}),
    );
    return FileEntry.fromJson(data);
  }

  /// Deletes an entry: to the system Trash on this device, otherwise on the
  /// storage (its own trash or versions first when it has them).
  Future<void> delete(String id) async {
    await callEngine(_invoke, 'delete', jsonEncode({'id': id}));
  }
}
