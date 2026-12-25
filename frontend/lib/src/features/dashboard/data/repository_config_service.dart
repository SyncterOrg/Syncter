import 'package:drift/drift.dart' as drift;
import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/database/app_database.dart';
import '../../../core/ffi/locations_bridge.dart';
import '../../../core/ignore/exclude_rules.dart';
import '../../files/data/backup_versions_service.dart';
import '../../files/data/engine_call.dart';
import '../../files/data/locations_service.dart';
import '../domain/repository_config.dart';

part 'repository_config_service.g.dart';

@Riverpod(keepAlive: true)
RepositoryConfigService repositoryConfigService(Ref ref) {
  return RepositoryConfigService(
    ref.watch(appDatabaseProvider),
    engine: invokeLocations,
  );
}

/// Loads and saves repository metadata.
///
/// Restic backup keys are not stored here. The engine's key store holds them,
/// keyed by repository id; the `repositories.password` column is always written
/// as an empty string.
class RepositoryConfigService {
  final AppDatabase _database;

  /// Forgets the names in a removed backup; null leaves them.
  final LocationsInvoker? _engine;
  static const _selectedRepositoryKey = 'selected_repository_id';

  RepositoryConfigService(this._database, {LocationsInvoker? engine})
    : _engine = engine;

  Future<List<RepositoryConfig>> getRepositories() async {
    final rows = await _database.select(_database.repositories).get();
    return rows.map(_mapRepositoryRow).toList();
  }

  /// Saves [repo] as one row and selects it. One location holds one backup:
  /// a row with another id at the same place is replaced.
  Future<void> addRepository(RepositoryConfig repo) async {
    if (repo.id.trim().isEmpty) {
      throw ArgumentError.value(repo.id, 'repo.id', 'must not be empty');
    }
    await _database.transaction(() async {
      final replaced = await repositoryAtLocation(repo);
      if (replaced != null && replaced.id != repo.id) {
        await _deleteRow(replaced.id);
      }
      await _database
          .into(_database.repositories)
          .insertOnConflictUpdate(_mapRepositoryToCompanion(repo));
    });
    await _ensureSelectedRepositoryId(
      await getRepositories(),
      preferredId: repo.id,
    );
  }

  /// Applies [change] to backup [id] as it is stored now, and saves that row
  /// only: a change made elsewhere in the meantime is kept. Returns the row as
  /// saved.
  Future<RepositoryConfig> updateRepository(
    String id,
    RepositoryConfig Function(RepositoryConfig current) change,
  ) async {
    return _database.transaction(() async {
      final row = await (_database.select(
        _database.repositories,
      )..where((table) => table.id.equals(id))).getSingleOrNull();
      if (row == null) throw StateError('Repository not found: $id');
      final updated = change(_mapRepositoryRow(row));
      await (_database.update(_database.repositories)
            ..where((table) => table.id.equals(id)))
          .write(_mapRepositoryToCompanion(updated.copyWith(id: id)));
      return updated;
    });
  }

  /// The backup this app already lists at the place [location] names.
  Future<RepositoryConfig?> repositoryAtLocation(
    RepositoryConfig location,
  ) async {
    final key = _repositoryLocationKey(location);
    for (final row in await _database.select(_database.repositories).get()) {
      final repository = _mapRepositoryRow(row);
      if (_repositoryLocationKey(repository) == key) return repository;
    }
    return null;
  }

  Future<int> _deleteRow(String id) => (_database.delete(
    _database.repositories,
  )..where((table) => table.id.equals(id))).go();

  /// Takes the backup off the app's list. Its files stay where they are, on a
  /// local disk too, so it can be connected again.
  Future<void> removeRepository(String id) async {
    final places = await _placesOf({id});
    if (await _deleteRow(id) == 0) {
      throw Exception('Repository not found: $id');
    }
    await _ensureSelectedRepositoryId(await getRepositories());
    await _forgetPlaces(places);
  }

  /// Drops the rows for [ids] from the app's list without touching any files:
  /// used after account deletion has already deleted those backups.
  Future<void> forgetRepositories(Set<String> ids) async {
    if (ids.isEmpty) return;
    final places = await _placesOf(ids);
    final removed = await (_database.delete(
      _database.repositories,
    )..where((table) => table.id.isIn(ids))).go();
    if (removed == 0) return;
    await _ensureSelectedRepositoryId(await getRepositories());
    await _forgetPlaces(places);
  }

  /// The names the engine uses for the backups [ids]. It reads them from their
  /// rows, so this runs before those go.
  Future<List<String>> _placesOf(Set<String> ids) async {
    final engine = _engine;
    if (engine == null || kIsWeb) return const [];
    final places = <String>[];
    for (final id in ids) {
      try {
        final token = await BackupVersionsService(engine).backupToken(id);
        if (token.isNotEmpty) places.add('snap:$token');
      } on Object catch (error) {
        debugPrint('[RepositoryConfig] no place name: ${error.runtimeType}');
      }
    }
    return places;
  }

  /// The backup is gone from the list either way, so a failure is only logged.
  Future<void> _forgetPlaces(List<String> places) async {
    for (final place in places) {
      try {
        await LocationsService(_engine!).forgetPlace(place);
      } on Object catch (error) {
        debugPrint('[RepositoryConfig] not forgotten: ${error.runtimeType}');
      }
    }
  }

  Future<RepositoryConfig?> getRepository(String id) async {
    final repos = await getRepositories();
    for (final repo in repos) {
      if (repo.id == id) return repo;
    }
    return null;
  }

  Future<RepositoryConfig?> getSelectedRepository() async {
    final repos = await getRepositories();
    if (repos.isEmpty) return null;

    final selectedId = await getSelectedRepositoryId();
    for (final repo in repos) {
      if (repo.id == selectedId) return repo;
    }
    return repos.first;
  }

  Future<String?> getSelectedRepositoryId() async {
    final selectedId = await _readPreference(_selectedRepositoryKey);
    if (selectedId == null || selectedId.trim().isEmpty) {
      return null;
    }
    return selectedId;
  }

  Future<void> setSelectedRepositoryId(String? id) async {
    final trimmed = id?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      await _deletePreference(_selectedRepositoryKey);
      return;
    }

    final repo = await getRepository(trimmed);
    if (repo == null) {
      throw Exception('Repository not found: $trimmed');
    }
    await _writePreference(_selectedRepositoryKey, trimmed);
  }

  /// Returns true if at least one repository is configured
  Future<bool> hasRepositories() async {
    final repos = await getRepositories();
    return repos.isNotEmpty;
  }

  String _repositoryLocationKey(RepositoryConfig repo) {
    final remote = repo.remoteName.isNotEmpty
        ? repo.remoteName
        : (repo.type == 'local' ? 'local' : repo.type);
    return '$remote|${repo.path.trim()}';
  }

  Future<void> _ensureSelectedRepositoryId(
    List<RepositoryConfig> repos, {
    String? preferredId,
  }) async {
    if (repos.isEmpty) {
      await _deletePreference(_selectedRepositoryKey);
      return;
    }

    final existing = await getSelectedRepositoryId();
    final preferred = preferredId?.trim();
    final selected =
        preferred != null && repos.any((repo) => repo.id == preferred)
        ? preferred
        : existing != null && repos.any((repo) => repo.id == existing)
        ? existing
        : repos.first.id;

    await _writePreference(_selectedRepositoryKey, selected);
  }

  Future<String?> _readPreference(String key) async {
    final row = await (_database.select(
      _database.appPreferences,
    )..where((table) => table.key.equals(key))).getSingleOrNull();
    return row?.value;
  }

  Future<void> _writePreference(String key, String value) {
    return _database
        .into(_database.appPreferences)
        .insertOnConflictUpdate(
          AppPreferencesCompanion.insert(key: key, value: value),
        );
  }

  Future<void> _deletePreference(String key) {
    return (_database.delete(
      _database.appPreferences,
    )..where((table) => table.key.equals(key))).go();
  }

  RepositoryConfig _mapRepositoryRow(Repository row) {
    return RepositoryConfig(
      id: row.id,
      name: row.name,
      path: row.path,
      rcloneConfig: row.rcloneConfig,
      type: row.type,
      remoteName: row.remoteName,
      defaultCompression: row.defaultCompression,
      connectionId: row.connectionId,
      excludeRules: ExcludeRules.fromJsonString(row.excludeJson),
    );
  }

  RepositoriesCompanion _mapRepositoryToCompanion(RepositoryConfig repo) {
    return RepositoriesCompanion.insert(
      id: repo.id,
      name: repo.name,
      path: repo.path,
      // The restic key is in the engine key store under the repository id.
      password: '',
      rcloneConfig: drift.Value(repo.rcloneConfig),
      type: drift.Value(repo.type),
      remoteName: drift.Value(repo.remoteName),
      defaultCompression: drift.Value(repo.defaultCompression),
      connectionId: drift.Value(repo.connectionId),
      excludeJson: drift.Value(repo.excludeRules.toJsonString()),
    );
  }

  /// Saves one backup's Never back up rules and ask-once answers.
  ///
  /// Backup settings have no Save button, so every edit calls this
  /// at once. Sync pairs keep their rules in the pair form until Save pair.
  Future<void> saveExcludeRules(String repositoryId, ExcludeRules rules) async {
    final id = repositoryId.trim();
    if (id.isEmpty) {
      throw ArgumentError.value(repositoryId, 'repositoryId');
    }
    await updateRepository(
      id,
      (current) => current.copyWith(excludeRules: rules),
    );
  }
}
