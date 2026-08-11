import 'dart:convert';

import 'package:drift/drift.dart' as drift;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/database/app_database.dart';
import '../../../core/platform/local_repository_cleanup.dart';
import '../domain/repository_config.dart';

part 'repository_config_service.g.dart';

@riverpod
RepositoryConfigService repositoryConfigService(Ref ref) {
  return RepositoryConfigService(
    ref.watch(appDatabaseProvider),
    const FlutterSecureStorage(),
  );
}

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
    return rows.map(_mapRepositoryRow).toList();
  }

  Future<void> addRepository(RepositoryConfig repo) async {
    final current = await getRepositories();
    final updated = _upsertRepository(current, repo);
    await _save(updated);
    await _ensureSelectedRepositoryId(updated, preferredId: repo.id);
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

  Future<RepositoryConfig?> getRepository(String id) async {
    final repos = await getRepositories();
    for (final repo in repos) {
      if (repo.id == id) return repo;
    }
    return null;
  }

  Future<bool> updateRcloneConfigForLocation({
    required String remoteName,
    required String path,
    required String rcloneConfig,
  }) async {
    final current = await getRepositories();
    final normalizedRemote = remoteName.trim();
    final normalizedPath = path.trim();

    final existing = current.where((repo) {
      return repo.remoteName.trim() == normalizedRemote &&
          repo.path.trim() == normalizedPath;
    }).firstOrNull;

    if (existing == null) {
      return false;
    }

    final updated = existing.copyWith(rcloneConfig: rcloneConfig);
    await _save(_upsertRepository(current, updated));
    return true;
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
    await _database.transaction(() async {
      await _database.delete(_database.repositories).go();
      if (repos.isEmpty) {
        return;
      }

      await _database.batch((batch) {
        batch.insertAll(
          _database.repositories,
          repos.map(_mapRepositoryToCompanion).toList(),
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

  Future<void> _ensureMigrated() {
    return _migrationFuture ??= _migrateLegacyStorage();
  }

  Future<void> _migrateLegacyStorage() async {
    final existingRepositories = await (_database.select(
      _database.repositories,
    )..limit(1)).get();
    if (existingRepositories.isEmpty) {
      final jsonStr =
          await _storage.read(key: _key) ??
          await _storage.read(key: _legacyKey);
      if (jsonStr != null && jsonStr.trim().isNotEmpty) {
        try {
          final List<dynamic> list = jsonDecode(jsonStr) as List<dynamic>;
          final decoded = list
              .map((entry) => RepositoryConfig.fromJson(entry))
              .toList();
          final normalized = _normalizeRepositories(decoded);
          if (normalized.isNotEmpty) {
            await _save(normalized);
          }
          await _storage.delete(key: _key);
          await _storage.delete(key: _legacyKey);
        } catch (_) {
          // Ignore malformed legacy payloads and continue with a clean DB.
        }
      }
    }

    final existingSelected = await _readPreference(_selectedRepositoryKey);
    if (existingSelected == null || existingSelected.trim().isEmpty) {
      final legacySelected = await _storage.read(key: _selectedRepositoryKey);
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
      password: row.password,
      rcloneConfig: row.rcloneConfig,
      type: row.type,
      remoteName: row.remoteName,
      defaultCompression: row.defaultCompression,
      connectionId: row.connectionId,
    );
  }

  RepositoriesCompanion _mapRepositoryToCompanion(RepositoryConfig repo) {
    return RepositoriesCompanion.insert(
      id: repo.id,
      name: repo.name,
      path: repo.path,
      password: repo.password,
      rcloneConfig: drift.Value(repo.rcloneConfig),
      type: drift.Value(repo.type),
      remoteName: drift.Value(repo.remoteName),
      defaultCompression: drift.Value(repo.defaultCompression),
      connectionId: drift.Value(repo.connectionId),
    );
  }
}
