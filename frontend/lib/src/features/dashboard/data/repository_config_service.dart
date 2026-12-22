import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' as drift;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/database/app_database.dart';
import '../../../core/ignore/exclude_rules.dart';
import '../../../core/platform/folder_display.dart';
import '../../../core/platform/local_repository_cleanup.dart';
import '../../../core/vault/secure_storage.dart';
import '../domain/repository_config.dart';

part 'repository_config_service.g.dart';

@riverpod
RepositoryConfigService repositoryConfigService(Ref ref) {
  return RepositoryConfigService(
    ref.watch(appDatabaseProvider),
    // On Linux this reads the private file, where the legacy
    // keyring values the migration below looks for never lived, so it finds
    // nothing and deletes nothing.
    createSecureStorage(),
  );
}

/// Loads and saves repository metadata.
///
/// Restic backup keys are not stored here. The engine's key store holds them,
/// keyed by repository id; the legacy `repositories.password` column is always
/// written as an empty string.
class RepositoryConfigService {
  final AppDatabase _database;
  final FlutterSecureStorage _storage;
  static const _key = 'syncter_repositories';
  static const _legacyKey = 'restic_repositories';
  static const _selectedRepositoryKey = 'selected_repository_id';
  Future<void>? _migrationFuture;

  RepositoryConfigService(this._database, this._storage);

  Future<List<RepositoryConfig>> getRepositories() async {
    await _ensureMigrated();
    final rows = await _database.select(_database.repositories).get();
    return [for (final row in rows) _withReadableName(_mapRepositoryRow(row))];
  }

  /// Local backups made before names were derived from readable paths are
  /// called after the sandbox folder ("File Provider Storage"). Show those
  /// as the place's real name; a name the user chose is left alone. The next
  /// save stores it.
  RepositoryConfig _withReadableName(RepositoryConfig repository) {
    if (repository.type != 'local') return repository;
    final raw = p.basename(repository.path.trim());
    if (raw.isEmpty || repository.name != raw) return repository;
    final readable = friendlyFolderName(repository.path);
    return readable.isEmpty || readable == raw
        ? repository
        : repository.copyWith(name: readable);
  }

  Future<void> addRepository(RepositoryConfig repo) async {
    final current = await getRepositories();
    final updated = _upsertRepository(current, repo);
    await _save(updated);
    await _ensureSelectedRepositoryId(updated, preferredId: repo.id);
  }

  /// Applies [change] to backup [id] as it is stored now, and saves that row
  /// only: a change made elsewhere in the meantime is kept. Returns the row as
  /// saved.
  Future<RepositoryConfig> updateRepository(
    String id,
    RepositoryConfig Function(RepositoryConfig current) change,
  ) async {
    await _ensureMigrated();
    return _database.transaction(() async {
      final row = await (_database.select(
        _database.repositories,
      )..where((table) => table.id.equals(id))).getSingleOrNull();
      if (row == null) throw StateError('Repository not found: $id');
      final updated = change(_withReadableName(_mapRepositoryRow(row)));
      await (_database.update(_database.repositories)
            ..where((table) => table.id.equals(id)))
          .write(_mapRepositoryToCompanion(updated.copyWith(id: id)));
      return updated;
    });
  }

  Future<void> removeRepository(String id) async {
    final current = await getRepositories();
    final repo = current.firstWhere(
      (r) => r.id == id,
      orElse: () => throw Exception('Repository not found: $id'),
    );
    // Delete on-disk directory for local repos
    if (repo.type == 'local') {
      await deleteLocalRepositoryPath(repo.path);
    }
    final updated = current.where((r) => r.id != id).toList();
    await _save(updated);
    await _ensureSelectedRepositoryId(updated);
  }

  /// Drops the rows for [ids] from the app's list without touching any files:
  /// used after account deletion has already deleted those backups.
  Future<void> forgetRepositories(Set<String> ids) async {
    if (ids.isEmpty) return;
    final current = await getRepositories();
    final updated = current.where((r) => !ids.contains(r.id)).toList();
    if (updated.length == current.length) return;
    await _save(updated);
    await _ensureSelectedRepositoryId(updated);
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
    await _ensureMigrated();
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

  Future<void> _save(List<RepositoryConfig> repos) async {
    final companions = [
      for (final repo in repos) _mapRepositoryToCompanion(repo),
    ];

    await _database.transaction(() async {
      await _database.delete(_database.repositories).go();
      if (companions.isEmpty) {
        return;
      }

      await _database.batch((batch) {
        batch.insertAll(
          _database.repositories,
          companions,
          mode: drift.InsertMode.insertOrReplace,
        );
      });
    });
  }

  /// Returns true if at least one repository is configured
  Future<bool> hasRepositories() async {
    final repos = await getRepositories();
    return repos.isNotEmpty;
  }

  List<RepositoryConfig> _normalizeRepositories(List<RepositoryConfig> repos) {
    final seenIds = <String>{};
    final seenLocations = <String>{};
    final normalized = <RepositoryConfig>[];

    for (final repo in repos) {
      final repaired = _repairRepository(repo);
      if (repaired.id.trim().isEmpty) continue;
      if (!seenIds.add(repaired.id)) continue;

      final locationKey = _repositoryLocationKey(repaired);
      if (!seenLocations.add(locationKey)) continue;
      normalized.add(repaired);
    }

    return normalized;
  }

  RepositoryConfig _repairRepository(RepositoryConfig repo) {
    if (repo.remoteName.isNotEmpty || repo.type != 'rclone') {
      return repo;
    }

    final trimmedPath = repo.path.trim();
    final separator = trimmedPath.indexOf(':');
    if (separator <= 0 || separator == trimmedPath.length - 1) {
      return repo;
    }

    final remoteName = trimmedPath.substring(0, separator).trim();
    final remotePath = trimmedPath.substring(separator + 1).trim();
    if (remoteName.isEmpty || remotePath.isEmpty) {
      return repo;
    }

    return repo.copyWith(
      remoteName: remoteName,
      path: remotePath,
      name: repo.name.trim().isEmpty ? '$remoteName:$remotePath' : repo.name,
    );
  }

  List<RepositoryConfig> _upsertRepository(
    List<RepositoryConfig> current,
    RepositoryConfig next,
  ) {
    final nextLocationKey = _repositoryLocationKey(next);
    final updated = <RepositoryConfig>[];
    var replaced = false;

    for (final repo in current) {
      final sameId = repo.id == next.id;
      final sameLocation = _repositoryLocationKey(repo) == nextLocationKey;
      if (sameId || sameLocation) {
        if (!replaced) {
          updated.add(next);
          replaced = true;
        }
        continue;
      }
      updated.add(repo);
    }

    if (!replaced) {
      updated.add(next);
    }

    return _normalizeRepositories(updated);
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

  Future<void> _ensureMigrated() async {
    final pending = _migrationFuture;
    if (pending != null) {
      return pending;
    }

    final future = _migrateLegacyStorage();
    _migrationFuture = future;
    try {
      await future;
    } catch (_) {
      if (identical(_migrationFuture, future)) {
        _migrationFuture = null;
      }
      rethrow;
    }
  }

  Future<void> _migrateLegacyStorage() async {
    // An unavailable secure store cannot be read (a locked keyring; on
    // Linux the store is the private file, which holds no
    // legacy value because none was ever written there). Skip the migration
    // for this launch rather than fail startup; nothing is deleted, so the
    // next launch tries again.
    final String? jsonStr;
    final String? legacySelected;
    try {
      jsonStr =
          await _storage.read(key: _key) ??
          await _storage.read(key: _legacyKey);
      legacySelected = await _storage.read(key: _selectedRepositoryKey);
    } on PlatformException catch (error) {
      debugPrint(
        '[RepositoryConfigService] legacy storage unavailable: ${error.code}',
      );
      return;
    } on FileSystemException catch (error) {
      // The private file holds no legacy value, because none
      // was ever written there. A record that cannot be read must not fail
      // startup or every repository list: skip the migration for this
      // launch, delete nothing, and let the next launch try again.
      debugPrint(
        '[RepositoryConfigService] legacy storage unreadable: '
        '${error.runtimeType}',
      );
      return;
    }

    final existingRepositories = await (_database.select(
      _database.repositories,
    )..limit(1)).get();
    if (existingRepositories.isEmpty) {
      if (jsonStr != null && jsonStr.trim().isNotEmpty) {
        List<RepositoryConfig>? normalized;
        try {
          final List<dynamic> list = jsonDecode(jsonStr) as List<dynamic>;
          final decoded = list
              .map((entry) => RepositoryConfig.fromJson(entry))
              .toList();
          normalized = _normalizeRepositories(decoded);
        } catch (_) {
          // Ignore malformed legacy payloads and continue with a clean DB.
        }

        if (normalized != null && normalized.isNotEmpty) {
          // Let vault/DB failures propagate: deleting the only copy of these
          // keys after a failed write would lose access to the backups.
          await _save(normalized);
        }
        await _storage.delete(key: _key);
        await _storage.delete(key: _legacyKey);
      }
    }

    final existingSelected = await _readPreference(_selectedRepositoryKey);
    if (existingSelected == null || existingSelected.trim().isEmpty) {
      if (legacySelected != null && legacySelected.trim().isNotEmpty) {
        await _writePreference(_selectedRepositoryKey, legacySelected.trim());
        await _storage.delete(key: _selectedRepositoryKey);
      }
    }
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
    final repositories = await getRepositories();
    final index = repositories.indexWhere((repo) => repo.id == id);
    if (index < 0) {
      throw StateError('Repository not found: $id');
    }
    final updated = [...repositories];
    updated[index] = updated[index].copyWith(excludeRules: rules);
    await _save(updated);
  }
}
