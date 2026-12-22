import '../../../core/database/app_database.dart';

/// Raw storage for Files state. A JSON string under one key.
abstract class FilesPreferencesStore {
  Future<String?> read();

  Future<void> write(String json);
}

/// Stores Files state in the app's preferences table.
class DatabaseFilesPreferencesStore implements FilesPreferencesStore {
  DatabaseFilesPreferencesStore(this._database);

  static const _key = 'files_browser_state';

  final AppDatabase _database;

  @override
  Future<String?> read() async {
    final row = await (_database.select(
      _database.appPreferences,
    )..where((table) => table.key.equals(_key))).getSingleOrNull();
    return row?.value;
  }

  @override
  Future<void> write(String json) {
    return _database
        .into(_database.appPreferences)
        .insertOnConflictUpdate(
          AppPreferencesCompanion.insert(key: _key, value: json),
        );
  }
}
