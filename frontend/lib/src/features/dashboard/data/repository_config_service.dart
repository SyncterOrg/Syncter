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

  RepositoryConfigService(this._storage);

  Future<List<RepositoryConfig>> getRepositories() async {
    final jsonStr = await _storage.read(key: _key);
    if (jsonStr == null) return [];

    try {
      final List<dynamic> list = jsonDecode(jsonStr);
      return list.map((e) => RepositoryConfig.fromJson(e)).toList();
    } catch (e) {
      // If corruption, return empty (or handle better in prod)
      return [];
    }
  }

  Future<void> addRepository(RepositoryConfig repo) async {
    final current = await getRepositories();
    // Check dups by ID or Path?
    final updated = [...current, repo];
    await _save(updated);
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
}
