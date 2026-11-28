import 'dart:convert';

import 'package:drift/drift.dart' as drift;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/database/app_database.dart';
import '../../../core/platform/folder_display.dart';
import '../../../core/platform/local_repository_cleanup.dart';
import '../../../core/vault/vault_models.dart';
import '../../../core/vault/vault_providers.dart';
import '../../../core/vault/vault_service.dart';
import '../domain/repository_config.dart';

part 'repository_config_service.g.dart';

@riverpod
RepositoryConfigService repositoryConfigService(Ref ref) {
  return RepositoryConfigService(
    ref.watch(appDatabaseProvider),
    const FlutterSecureStorage(),
    ref.watch(vaultServiceProvider),
  );
}

/// Loads and saves repository metadata.
///
/// Restic backup keys are never persisted to SQLite. They live in the local
/// [VaultService], keyed by repository id; the legacy `repositories.password`
/// column is always written as an empty string. Rows written by older builds
/// are migrated into the vault when they are read (or by
/// [migrateLegacyPasswords]).
class RepositoryConfigService {
  final AppDatabase _database;
  final FlutterSecureStorage _storage;
  final VaultService _vault;
  static const _key = 'syncter_repositories';
  static const _legacyKey = 'restic_repositories';
  static const _selectedRepositoryKey = 'selected_repository_id';
  Future<void>? _migrationFuture;
  VaultException? _lastVaultError;

  RepositoryConfigService(this._database, this._storage, this._vault);

  /// The vault failure from the most recent [getRepositories] call, if any.
  ///
  /// Reads degrade to empty passwords while the vault is locked. Callers that
  /// need to distinguish "no key configured" from "vault locked" can inspect
  /// this value. Writes throw instead of silently dropping a backup key.
  VaultException? get lastVaultError => _lastVaultError;

  Future<List<RepositoryConfig>> getRepositories() async {
    _lastVaultError = null;
    if (_vault.isUnlocked) {
      await _ensureMigrated();
    } else {
      _lastVaultError = _vaultUnavailableError();
    }

    final rows = await _database.select(_database.repositories).get();
    if (!_vault.isUnlocked) {
      _lastVaultError ??= _vaultUnavailableError();
      return rows.map((row) => _mapRepositoryRow(row, '')).toList();
    }

    final repositories = <RepositoryConfig>[];
    for (final row in rows) {
      repositories.add(
        _withReadableName(_mapRepositoryRow(row, await _resolvePassword(row))),
      );
    }
    return repositories;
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

  /// Moves every plaintext password left in the repository table into the
  /// vault and clears the column.
  ///
  /// Migration is idempotent and applied one row at a time: the key is written
  /// to the vault first, then the single row is cleared. If the process stops
  /// between the two steps, the stale plaintext remains and the next run
  /// migrates it again. If the vault already holds a key for a row, the vault
  /// value wins and the stale plaintext is only cleared.
  ///
  /// Returns the number of rows that contained a plaintext password.
  Future<int> migrateLegacyPasswords() async {
    _requireVaultUnlocked();
    final rows = await (_database.select(
      _database.repositories,
    )..where((table) => table.password.isNotValue(''))).get();

    for (final row in rows) {
      if (_vault.backupKey(row.id) == null) {
        await _vault.setBackupKey(row.id, row.password);
      }
      await _clearPersistedPassword(row.id);
    }
    return rows.length;
  }

  Future<void> addRepository(RepositoryConfig repo) async {
    final current = await getRepositories();
    final updated = _upsertRepository(current, repo);
    await _save(updated);
    await _ensureSelectedRepositoryId(updated, preferredId: repo.id);
  }

  Future<void> removeRepository(String id) async {
    // Check before deleting the on-disk backup folder: a locked vault would
    // otherwise destroy the data and then fail to update the row.
    _requireVaultUnlocked();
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
    if (_vault.backupKey(id) != null) {
      await _vault.removeBackupKey(id);
    }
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
    // Refuse metadata writes while locked: the caller could otherwise persist
    // a config whose key was loaded as empty, losing access to the backup.
    if (repos.isNotEmpty) {
      _requireVaultUnlocked();
    }

    final companions = <RepositoriesCompanion>[];
    for (final repo in repos) {
      final password = repo.password;
      if (password.isNotEmpty && _vault.backupKey(repo.id) != password) {
        await _vault.setBackupKey(repo.id, password);
      }
      companions.add(_mapRepositoryToCompanion(repo));
    }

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
    if (!_vault.isUnlocked) {
      _lastVaultError = _vaultUnavailableError();
      return;
    }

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
    // A locked or missing OS keyring (common on Linux without a desktop
    // session) cannot be read. Skip the migration for this launch rather than
    // fail startup; nothing is deleted, so the next launch tries again.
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

  Future<String> _resolvePassword(Repository row) async {
    final storedKey = _vault.backupKey(row.id);
    if (storedKey != null) {
      // The vault is authoritative. Drop any stale plaintext copy left behind
      // by an older build.
      if (row.password.isNotEmpty) {
        await _clearPersistedPassword(row.id);
      }
      return storedKey;
    }

    if (row.password.isEmpty) {
      return '';
    }

    // Legacy row: move the key into the vault before clearing the column.
    await _vault.setBackupKey(row.id, row.password);
    await _clearPersistedPassword(row.id);
    return row.password;
  }

  Future<void> _clearPersistedPassword(String repositoryId) {
    return (_database.update(_database.repositories)
          ..where((table) => table.id.equals(repositoryId)))
        .write(const RepositoriesCompanion(password: drift.Value('')));
  }

  void _requireVaultUnlocked() {
    if (_vault.isUnlocked) {
      return;
    }
    throw _vaultUnavailableError();
  }

  VaultException _vaultUnavailableError() {
    return VaultException(
      'Unlock your vault before accessing backup keys.',
      code: _vault.status == VaultStatus.uninitialized
          ? 'vault_uninitialized'
          : 'vault_locked',
    );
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

  RepositoryConfig _mapRepositoryRow(Repository row, String password) {
    return RepositoryConfig(
      id: row.id,
      name: row.name,
      path: row.path,
      password: password,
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
      // The restic key is stored in the vault under the repository id.
      password: '',
      rcloneConfig: drift.Value(repo.rcloneConfig),
      type: drift.Value(repo.type),
      remoteName: drift.Value(repo.remoteName),
      defaultCompression: drift.Value(repo.defaultCompression),
      connectionId: drift.Value(repo.connectionId),
    );
  }
}

/// Generates a random 256-bit restic repository key for a new backup.
///
/// Call sites use this seam instead of rolling their own random source, so the
/// vault can own generation once its key API is available on every platform.
String generateRepositoryBackupKey(VaultService vault) =>
    vault.generateBackupKey();
