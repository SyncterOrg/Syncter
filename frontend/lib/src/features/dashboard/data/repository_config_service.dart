import 'dart:convert';
import 'dart:io';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../domain/repository_config.dart';

part 'repository_config_service.g.dart';

@riverpod
RepositoryConfigService repositoryConfigService(Ref ref) {
  return RepositoryConfigService(const FlutterSecureStorage());
}

class RepositoryConfigService {
  final FlutterSecureStorage _storage;
  static const _key = 'restic_repositories';
  static const _selectedRepositoryKey = 'selected_repository_id';

  RepositoryConfigService(this._storage);

  Future<List<RepositoryConfig>> getRepositories() async {
    final jsonStr = await _storage.read(key: _key);
    if (jsonStr == null) return [];

    try {
      final List<dynamic> list = jsonDecode(jsonStr);
      final decoded = list.map((e) => RepositoryConfig.fromJson(e)).toList();
      final normalized = _normalizeRepositories(decoded);
      if (!_sameRepositoryList(decoded, normalized)) {
        await _save(normalized);
      }
      return normalized;
    } catch (e) {
      // If corruption, return empty (or handle better in prod)
      return [];
    }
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
      final dir = Directory(repo.path);
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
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
    final selectedId = await _storage.read(key: _selectedRepositoryKey);
    if (selectedId == null || selectedId.trim().isEmpty) {
      return null;
    }
    return selectedId;
  }

  Future<void> setSelectedRepositoryId(String? id) async {
    final trimmed = id?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      await _storage.delete(key: _selectedRepositoryKey);
      return;
    }

    final repo = await getRepository(trimmed);
    if (repo == null) {
      throw Exception('Repository not found: $trimmed');
    }
    await _storage.write(key: _selectedRepositoryKey, value: trimmed);
  }

  Future<void> _save(List<RepositoryConfig> repos) async {
    final jsonStr = jsonEncode(repos.map((e) => e.toJson()).toList());
    await _storage.write(key: _key, value: jsonStr);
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
      if (repo.id.trim().isEmpty) continue;
      if (!seenIds.add(repo.id)) continue;

      final locationKey = _repositoryLocationKey(repo);
      if (!seenLocations.add(locationKey)) continue;
      normalized.add(repo);
    }

    return normalized;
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

  bool _sameRepositoryList(
    List<RepositoryConfig> first,
    List<RepositoryConfig> second,
  ) {
    if (first.length != second.length) return false;
    for (var index = 0; index < first.length; index++) {
      if (first[index] != second[index]) return false;
    }
    return true;
  }

  Future<void> _ensureSelectedRepositoryId(
    List<RepositoryConfig> repos, {
    String? preferredId,
  }) async {
    if (repos.isEmpty) {
      await _storage.delete(key: _selectedRepositoryKey);
      return;
    }

    final existing = await getSelectedRepositoryId();
    final preferred = preferredId?.trim();
    final selected =
        preferred != null && repos.any((repo) => repo.id == preferred)
        ? preferred
        : repos.any((repo) => repo.id == existing)
        ? existing
        : repos.first.id;

    await _storage.write(key: _selectedRepositoryKey, value: selected);
  }
}
