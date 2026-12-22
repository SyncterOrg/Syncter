import '../../../core/database/app_database.dart';

/// Remembers which space this device shows. The value is a workspace id, or
/// empty for Personal. Failures fall back to Personal: the app never blocks
/// on this choice.
class WorkspaceSpaceStore {
  WorkspaceSpaceStore(this._database);

  static const _key = 'active_space_workspace_id';

  final AppDatabase _database;

  Future<String> read() async {
    try {
      final row = await (_database.select(
        _database.appPreferences,
      )..where((table) => table.key.equals(_key))).getSingleOrNull();
      return row?.value ?? '';
    } on Object {
      return '';
    }
  }

  Future<void> write(String workspaceId) {
    return _database
        .into(_database.appPreferences)
        .insertOnConflictUpdate(
          AppPreferencesCompanion.insert(key: _key, value: workspaceId),
        );
  }
}
