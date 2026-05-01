import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../auth/data/sync_client_service.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../settings/data/sync_preferences_service.dart';

final mirroredRepositorySyncServiceProvider =
    Provider<MirroredRepositorySyncService>(
      (ref) => MirroredRepositorySyncService(
        database: ref.watch(appDatabaseProvider),
        repositoryConfigService: ref.watch(repositoryConfigServiceProvider),
        syncClientService: ref.watch(syncClientServiceProvider),
        syncPreferencesService: ref.watch(syncPreferencesServiceProvider),
      ),
    );

final mirroredRepositoryConflictsProvider =
    FutureProvider<List<MirroredRepositoryConflict>>(
      (ref) => ref.watch(mirroredRepositorySyncServiceProvider).getConflicts(),
    );

final mirroredRepositoryConflictCountProvider = FutureProvider<int>((
  ref,
) async {
  final conflicts = await ref
      .watch(mirroredRepositorySyncServiceProvider)
      .getConflicts();
  return conflicts.length;
});

@immutable
class MirroredRepositoryConflict {
  final String id;
  final String provider;
  final String remoteName;
  final RepositoryConfig localRepository;
  final RepositoryConfig serverRepository;
  final int serverVersion;
  final int updatedAt;
  final String? lastWriterDeviceId;

  const MirroredRepositoryConflict({
    required this.id,
    required this.provider,
    required this.remoteName,
    required this.localRepository,
    required this.serverRepository,
    required this.serverVersion,
    required this.updatedAt,
    this.lastWriterDeviceId,
  });

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'provider': provider,
      'remoteName': remoteName,
      'localRepository': localRepository.toJson(),
      'serverRepository': serverRepository.toJson(),
      'serverVersion': serverVersion,
      'updatedAt': updatedAt,
      'lastWriterDeviceId': lastWriterDeviceId,
    };
  }

  factory MirroredRepositoryConflict.fromJson(Map<String, dynamic> json) {
    return MirroredRepositoryConflict(
      id: (json['id'] as String?)?.trim() ?? '',
      provider: (json['provider'] as String?)?.trim() ?? '',
      remoteName: (json['remoteName'] as String?)?.trim() ?? '',
      localRepository: RepositoryConfig.fromJson(
        Map<String, dynamic>.from(json['localRepository'] as Map),
      ),
      serverRepository: RepositoryConfig.fromJson(
        Map<String, dynamic>.from(json['serverRepository'] as Map),
      ),
      serverVersion: (json['serverVersion'] as num?)?.toInt() ?? 0,
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
      lastWriterDeviceId: (json['lastWriterDeviceId'] as String?)?.trim(),
    );
  }
}

@immutable
class MirroredRepositorySyncResult {
  final int importedCount;
  final int updatedCount;
  final int conflictCount;
  final bool skipped;

  const MirroredRepositorySyncResult({
    required this.importedCount,
    required this.updatedCount,
    required this.conflictCount,
    this.skipped = false,
  });

  const MirroredRepositorySyncResult.skipped()
    : importedCount = 0,
      updatedCount = 0,
      conflictCount = 0,
      skipped = true;
}

class MirroredRepositorySyncService {
  static const _conflictsKey = 'mirrored_repository_sync_conflicts';

  final AppDatabase _database;
  final RepositoryConfigService _repositoryConfigService;
  final SyncClientService _syncClientService;
  final SyncPreferencesService _syncPreferencesService;

  MirroredRepositorySyncService({
    required AppDatabase database,
    required RepositoryConfigService repositoryConfigService,
    required SyncClientService syncClientService,
    required SyncPreferencesService syncPreferencesService,
  }) : _database = database,
       _repositoryConfigService = repositoryConfigService,
       _syncClientService = syncClientService,
       _syncPreferencesService = syncPreferencesService;

  Future<MirroredRepositorySyncResult> syncFromServer({
    bool? requireConflictReview,
  }) async {
    final session = await _syncClientService.tryRestoreSession();
    if (session == null && !_syncClientService.isLoggedIn) {
      return const MirroredRepositorySyncResult.skipped();
    }

    final preferences = await _syncPreferencesService.getSettings();
    final shouldRequireReview =
        requireConflictReview ?? preferences.requireConflictReview;
    final mirrored = await _syncClientService.getOAuthCredentials();
    if (mirrored.isEmpty) {
      await _writeConflicts(const []);
      return const MirroredRepositorySyncResult(
        importedCount: 0,
        updatedCount: 0,
        conflictCount: 0,
      );
    }

    var repositories = await _repositoryConfigService.getRepositories();
    final nextConflicts = <MirroredRepositoryConflict>[];
    var importedCount = 0;
    var updatedCount = 0;

    for (final entry in mirrored) {
      final remoteName = (entry['remoteName'] as String?)?.trim() ?? '';
      final provider = (entry['provider'] as String?)?.trim() ?? '';
      final repositoryPath = (entry['repositoryPath'] as String?)?.trim() ?? '';
      final repositoryPassword = (entry['repositoryPassword'] as String?) ?? '';
      final repositoryType =
          (entry['repositoryType'] as String?)?.trim().isNotEmpty == true
          ? (entry['repositoryType'] as String).trim()
          : 'rclone';
      final rcloneConfig = (entry['rcloneConfig'] as String?)?.trim() ?? '';

      if (remoteName.isEmpty ||
          repositoryPath.isEmpty ||
          repositoryPassword.isEmpty ||
          rcloneConfig.isEmpty) {
        continue;
      }

      final local = _findLocalRepository(
        repositories,
        remoteName,
        repositoryPath,
      );
      final serverRepository = RepositoryConfig(
        id: local?.id ?? const Uuid().v4(),
        name: (entry['repositoryName'] as String?)?.trim().isNotEmpty == true
            ? (entry['repositoryName'] as String).trim()
            : '$remoteName:$repositoryPath',
        path: repositoryPath,
        password: repositoryPassword,
        rcloneConfig: rcloneConfig,
        type: repositoryType,
        remoteName: remoteName,
      );

      if (local == null) {
        await _repositoryConfigService.addRepository(serverRepository);
        repositories = _upsertLocalRepository(repositories, serverRepository);
        importedCount += 1;
        continue;
      }

      if (_repositoriesEquivalent(local, serverRepository)) {
        continue;
      }

      if (shouldRequireReview) {
        nextConflicts.add(
          MirroredRepositoryConflict(
            id: '${remoteName}_${entry['version'] ?? 0}',
            provider: provider,
            remoteName: remoteName,
            localRepository: local,
            serverRepository: serverRepository,
            serverVersion: (entry['version'] as num?)?.toInt() ?? 0,
            updatedAt: (entry['updatedAt'] as num?)?.toInt() ?? 0,
            lastWriterDeviceId: (entry['lastWriterDeviceId'] as String?)
                ?.trim(),
          ),
        );
        continue;
      }

      await _repositoryConfigService.addRepository(serverRepository);
      repositories = _upsertLocalRepository(repositories, serverRepository);
      updatedCount += 1;
    }

    await _writeConflicts(nextConflicts);
    return MirroredRepositorySyncResult(
      importedCount: importedCount,
      updatedCount: updatedCount,
      conflictCount: nextConflicts.length,
    );
  }

  Future<List<MirroredRepositoryConflict>> getConflicts() async {
    final raw = await _readPreference(_conflictsKey);
    if (raw == null || raw.trim().isEmpty) {
      return const [];
    }

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        return const [];
      }
      return decoded
          .whereType<Map>()
          .map(
            (entry) => MirroredRepositoryConflict.fromJson(
              Map<String, dynamic>.from(entry),
            ),
          )
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> applySyncedVersion(String conflictId) async {
    final conflicts = await getConflicts();
    MirroredRepositoryConflict? selected;
    for (final conflict in conflicts) {
      if (conflict.id == conflictId) {
        selected = conflict;
        break;
      }
    }
    if (selected == null) {
      return;
    }

    await _repositoryConfigService.addRepository(selected.serverRepository);
    await _removeConflict(conflictId);
  }

  Future<void> keepLocalVersion(String conflictId) async {
    final conflicts = await getConflicts();
    MirroredRepositoryConflict? selected;
    for (final conflict in conflicts) {
      if (conflict.id == conflictId) {
        selected = conflict;
        break;
      }
    }
    if (selected == null) {
      return;
    }

    await pushLocalRepositories(onlyRepository: selected.localRepository);

    await _removeConflict(conflictId);
  }

  Future<void> pushLocalRepositories({
    RepositoryConfig? onlyRepository,
    Map<String, dynamic>? backupConfig,
  }) async {
    final session = await _syncClientService.tryRestoreSession();
    if (session == null && !_syncClientService.isLoggedIn) {
      return;
    }

    final repositories = onlyRepository != null
        ? <RepositoryConfig>[onlyRepository]
        : await _repositoryConfigService.getRepositories();
    final mirrorable = repositories.where(_isMirrorableRepository).toList();
    if (mirrorable.isEmpty) {
      if (onlyRepository == null) {
        await _deleteAllMirroredRepositories();
      }
      return;
    }

    for (final repository in mirrorable) {
      final serializedConfig = repository.rcloneConfig?.trim();
      if (serializedConfig == null || serializedConfig.isEmpty) {
        continue;
      }

      final decoded = jsonDecode(serializedConfig);
      if (decoded is! Map<String, dynamic>) {
        continue;
      }

      final tokenData = _decodeRcloneToken(decoded);
      await _syncClientService.storeOAuthCredentials(
        provider: _providerForRepository(repository, decoded),
        remoteName: repository.remoteName,
        rcloneConfig: serializedConfig,
        oauthToken: (tokenData?['access_token'] as String?)?.trim(),
        refreshToken: (tokenData?['refresh_token'] as String?)?.trim(),
        repositoryName: repository.name,
        repositoryPath: repository.path,
        repositoryType: repository.type,
        repositoryPassword: repository.password,
        backupConfig: identical(onlyRepository, repository)
            ? backupConfig
            : null,
      );
    }

    if (onlyRepository == null) {
      final existing = await _syncClientService.getOAuthCredentials();
      final localRemoteNames = mirrorable
          .map((repository) => repository.remoteName.trim())
          .where((remoteName) => remoteName.isNotEmpty)
          .toSet();
      for (final entry in existing) {
        final remoteName = (entry['remoteName'] as String?)?.trim() ?? '';
        if (remoteName.isEmpty || localRemoteNames.contains(remoteName)) {
          continue;
        }
        await _syncClientService.deleteMirroredRepository(remoteName);
      }
    }
  }

  Future<void> dismissConflict(String conflictId) {
    return _removeConflict(conflictId);
  }

  Map<String, dynamic>? _decodeRcloneToken(Map<String, dynamic> config) {
    final raw = (config['token'] as String?)?.trim();
    if (raw == null || raw.isEmpty) {
      return null;
    }

    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      return null;
    }
    return decoded;
  }

  bool _isMirrorableRepository(RepositoryConfig repository) {
    return repository.type != 'local' &&
        repository.remoteName.trim().isNotEmpty &&
        (repository.rcloneConfig?.trim().isNotEmpty ?? false);
  }

  String _providerForRepository(
    RepositoryConfig repository,
    Map<String, dynamic> config,
  ) {
    final type = (config['type'] as String?)?.trim() ?? repository.type.trim();
    if (type == 'drive') {
      return 'google';
    }
    if (type == 'onedrive') {
      return 'onedrive';
    }
    if (type == 'dropbox') {
      return 'dropbox';
    }
    if (type == 's3' &&
        ((config['provider'] as String?)?.trim().toLowerCase() ==
            'cloudflare')) {
      return 'cloudflare';
    }
    return repository.type.trim().isEmpty ? type : repository.type.trim();
  }

  Future<void> _deleteAllMirroredRepositories() async {
    final existing = await _syncClientService.getOAuthCredentials();
    for (final entry in existing) {
      final remoteName = (entry['remoteName'] as String?)?.trim() ?? '';
      if (remoteName.isEmpty) {
        continue;
      }
      await _syncClientService.deleteMirroredRepository(remoteName);
    }
  }

  RepositoryConfig? _findLocalRepository(
    List<RepositoryConfig> repositories,
    String remoteName,
    String path,
  ) {
    for (final repository in repositories) {
      if (repository.remoteName.trim() == remoteName) {
        return repository;
      }
    }

    for (final repository in repositories) {
      if (repository.path.trim() == path.trim()) {
        return repository;
      }
    }

    return null;
  }

  bool _repositoriesEquivalent(
    RepositoryConfig local,
    RepositoryConfig remote,
  ) {
    return local.name.trim() == remote.name.trim() &&
        local.path.trim() == remote.path.trim() &&
        local.password == remote.password &&
        local.type.trim() == remote.type.trim() &&
        local.remoteName.trim() == remote.remoteName.trim() &&
        (local.rcloneConfig?.trim() ?? '') ==
            (remote.rcloneConfig?.trim() ?? '');
  }

  List<RepositoryConfig> _upsertLocalRepository(
    List<RepositoryConfig> repositories,
    RepositoryConfig next,
  ) {
    final updated = <RepositoryConfig>[];
    var replaced = false;

    for (final repository in repositories) {
      final sameId = repository.id == next.id;
      final sameRemote = repository.remoteName.trim() == next.remoteName.trim();
      if (sameId || sameRemote) {
        if (!replaced) {
          updated.add(next);
          replaced = true;
        }
        continue;
      }
      updated.add(repository);
    }

    if (!replaced) {
      updated.add(next);
    }
    return updated;
  }

  Future<void> _removeConflict(String conflictId) async {
    final conflicts = await getConflicts();
    await _writeConflicts(
      conflicts.where((conflict) => conflict.id != conflictId).toList(),
    );
  }

  Future<void> _writeConflicts(List<MirroredRepositoryConflict> conflicts) {
    return _database
        .into(_database.appPreferences)
        .insertOnConflictUpdate(
          AppPreferencesCompanion.insert(
            key: _conflictsKey,
            value: jsonEncode(
              conflicts.map((entry) => entry.toJson()).toList(),
            ),
          ),
        );
  }

  Future<String?> _readPreference(String key) async {
    final row = await (_database.select(
      _database.appPreferences,
    )..where((table) => table.key.equals(key))).getSingleOrNull();
    return row?.value;
  }
}
