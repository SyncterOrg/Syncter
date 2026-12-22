import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../features/dashboard/data/repository_config_service.dart';
import '../../features/backup/data/backup_settings_writer.dart';
import '../../features/dashboard/domain/repository_config.dart';
import '../../features/folder_sync/data/sync_pair_service.dart';
import '../../features/folder_sync/domain/sync_endpoint.dart';
import '../../features/folder_sync/domain/sync_pair.dart';
import '../../features/sync/data/sync_policy_service.dart';
import '../database/app_database.dart';
import 'exclude_rules.dart';
import 'ignore_detection_service.dart';
import 'ignore_problem.dart';

part 'pending_ignore_ask.g.dart';

/// One unanswered ignore-file question: which backup or sync pair, which file
/// type, and where the file was found.
@immutable
class IgnoreAskTarget {
  const IgnoreAskTarget({
    required this.ownerId,
    required this.isSyncPair,
    required this.type,
    this.folderPath = '',
  });

  final String ownerId;
  final bool isSyncPair;
  final IgnoreFileType type;
  final String folderPath;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is IgnoreAskTarget &&
          other.ownerId == ownerId &&
          other.isSyncPair == isSyncPair &&
          other.type == type &&
          other.folderPath == folderPath;

  @override
  int get hashCode => Object.hash(ownerId, isSyncPair, type, folderPath);
}

/// The one ask the sheet may show, plus how many more wait behind it.
@immutable
class PendingIgnoreAskState {
  const PendingIgnoreAskState({this.current, this.queued = 0});

  final IgnoreAskTarget? current;
  final int queued;

  bool get isAsking => current != null;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PendingIgnoreAskState &&
          other.current == current &&
          other.queued == queued;

  @override
  int get hashCode => Object.hash(current, queued);
}

class _AskRequest {
  _AskRequest({required this.target, this.onAnswer});

  final IgnoreAskTarget target;
  final Future<void> Function(bool follow)? onAnswer;
  final Completer<bool> completer = Completer<bool>();
}

/// Shows the ask-once sheet for one backup or sync pair at a time. The sheet
/// cannot be dismissed: the returned future completes only
/// after [answer] is called.
@Riverpod(keepAlive: true)
class PendingIgnoreAskController extends _$PendingIgnoreAskController {
  _AskRequest? _current;
  Completer<bool>? _completer;
  final List<_AskRequest> _waiting = [];

  @override
  PendingIgnoreAskState build() => const PendingIgnoreAskState();

  /// Asks about [type] for a backup location and saves the answer at once
  /// Completes with the chosen answer.
  Future<bool> askBackup({
    required RepositoryConfig repository,
    required IgnoreFileType type,
    String folderPath = '',
  }) {
    return _enqueue(
      _AskRequest(
        target: IgnoreAskTarget(
          ownerId: repository.id,
          isSyncPair: false,
          type: type,
          folderPath: folderPath,
        ),
        onAnswer: (follow) async {
          final service = ref.read(repositoryConfigServiceProvider);
          RepositoryConfig latest;
          try {
            latest = await service.getRepository(repository.id) ?? repository;
          } on Object {
            latest = repository;
          }
          await service.saveExcludeRules(
            repository.id,
            latest.excludeRules.withAnswer(type, follow),
          );
          await ref
              .read(backupSettingsWriterProvider)
              .writeSaved(repository.id);
        },
      ),
    );
  }

  /// Asks about [type] for a sync pair draft. Does not persist: the caller
  /// puts the answer into the pair form state, which Save pair writes.
  Future<bool> askSyncPair({
    required SyncPair pair,
    required IgnoreFileType type,
    String folderPath = '',
  }) {
    return _enqueue(
      _AskRequest(
        target: IgnoreAskTarget(
          ownerId: pair.id,
          isSyncPair: true,
          type: type,
          folderPath: folderPath,
        ),
      ),
    );
  }

  /// Answers the current question. Without a pending ask this does nothing:
  /// the controller never resolves on its own.
  void answer(bool follow) {
    final request = _current;
    final completer = _completer;
    if (request == null || completer == null) return;
    _current = null;
    _completer = null;
    unawaited(_finish(request, follow, completer));
  }

  Future<void> _finish(
    _AskRequest request,
    bool follow,
    Completer<bool> completer,
  ) async {
    try {
      await request.onAnswer?.call(follow);
    } on Object catch (error) {
      debugPrint('[PendingIgnoreAsk] save answer failed: $error');
    }
    if (!completer.isCompleted) completer.complete(follow);
    if (!_alive()) return;
    if (_waiting.isEmpty) {
      state = const PendingIgnoreAskState();
      return;
    }
    _start(_waiting.removeAt(0));
  }

  /// Whether the controller still holds its Ref. `ref.mounted` throws once the
  /// provider is disposed, and the background scan has to notice that quietly.
  bool _alive() {
    try {
      return ref.mounted;
    } on Object {
      return false;
    }
  }

  Future<bool> _enqueue(_AskRequest request) {
    if (_current == null) {
      _start(request);
    } else {
      _waiting.add(request);
      state = PendingIgnoreAskState(
        current: state.current,
        queued: _waiting.length,
      );
    }
    return request.completer.future;
  }

  void _start(_AskRequest request) {
    _current = request;
    _completer = request.completer;
    state = PendingIgnoreAskState(
      current: request.target,
      queued: _waiting.length,
    );
  }

  /// Checks the chosen folders of every backup and sync pair for ignore files
  /// the user has not answered yet, and asks once for each.
  ///
  /// Called when the app opens: a scheduled run backs up / syncs everything
  /// until the user answers, so the answer is asked for here and saved.
  ///
  /// Two phases: the top level of each chosen folder is asked
  /// first. The recursive scan then runs in the background and queues what it
  /// finds. Folders whose questions are answered are not read at all.
  Future<void> askPendingOnOpen({
    List<RepositoryConfig>? repositories,
    List<SyncPair>? pairs,
    bool scanSubfolders = true,
  }) async {
    final detectionService = ref.read(ignoreDetectionServiceProvider);
    final backups =
        repositories ??
        await ref.read(repositoryConfigServiceProvider).getRepositories();
    final syncPairs = pairs ?? await ref.read(syncPairServiceProvider).all();
    final scheduled = <String>{};
    final pending = <Future<void>>[];
    for (final repository in backups) {
      try {
        final rules = repository.excludeRules;
        final unanswered = _unanswered(rules);
        if (unanswered.isEmpty) continue;
        final policy = await ref
            .read(syncPolicyServiceProvider)
            .getPolicy(repository.id);
        final folders = policy.syncSources;
        if (folders.isEmpty) continue;
        final detection = await detectionService.detectPaths(
          folders,
          recursive: false,
        );
        for (final type in unanswered) {
          if (!_detected(type, detection)) continue;
          if (!scheduled.add(_askKey(repository.id, false, type))) continue;
          pending.add(
            askBackup(
              repository: repository.copyWith(excludeRules: rules),
              type: type,
              folderPath: detection.folders.isEmpty
                  ? ''
                  : detection.folders.first.path,
            ).then((_) {}),
          );
        }
      } on Object catch (error) {
        debugPrint('[PendingIgnoreAsk] backup scan skipped: $error');
      }
    }

    for (final pair in syncPairs) {
      try {
        final unanswered = _unanswered(pair.excludeRules);
        final folders = _localSourceFolders(pair);
        if (folders.isEmpty || unanswered.isEmpty) continue;
        final detection = await detectionService.detectPaths(
          folders,
          recursive: false,
        );
        for (final type in unanswered) {
          if (!_detected(type, detection)) continue;
          if (!scheduled.add(_askKey(pair.id, true, type))) continue;
          pending.add(_askPairAndPersist(pair, type, folders.first));
        }
      } on Object catch (error) {
        debugPrint('[PendingIgnoreAsk] sync pair scan skipped: $error');
      }
    }
    if (scanSubfolders) {
      unawaited(_scanSubfolders(backups, syncPairs, scheduled));
    }
    await Future.wait(pending);
  }

  static String _askKey(String ownerId, bool isSyncPair, IgnoreFileType type) =>
      '${isSyncPair ? 'p' : 'b'}:$ownerId:${type.wireValue}';

  /// The app-open sheet has no pair form to return the answer to, so it saves
  /// the answer with the pair row when the user answers.
  Future<void> _askPairAndPersist(
    SyncPair pair,
    IgnoreFileType type,
    String folderPath,
  ) async {
    try {
      final answer = await askSyncPair(
        pair: pair,
        type: type,
        folderPath: folderPath,
      );
      final service = ref.read(syncPairServiceProvider);
      SyncPair latest;
      try {
        latest = await service.get(pair.id) ?? pair;
      } on Object {
        latest = pair;
      }
      await service.save(
        latest.copyWith(
          excludeRules: latest.excludeRules.withAnswer(type, answer),
        ),
      );
    } on Object catch (error) {
      debugPrint('[PendingIgnoreAsk] sync pair save failed: $error');
    }
  }

  /// Looks for a `.gitignore` deeper in the chosen folders. A `.stignore`
  /// counts only at the top of a folder, which was read before.
  Future<void> _scanSubfolders(
    List<RepositoryConfig> backups,
    List<SyncPair> syncPairs,
    Set<String> scheduled,
  ) async {
    if (!_alive()) return;
    const type = IgnoreFileType.gitignore;
    try {
      final repositoryService = ref.read(repositoryConfigServiceProvider);
      final pairService = ref.read(syncPairServiceProvider);
      for (final repository in backups) {
        final key = _askKey(repository.id, false, type);
        if (scheduled.contains(key)) continue;
        try {
          final latest = await repositoryService.getRepository(repository.id);
          if (!_alive()) return;
          if (latest == null || latest.excludeRules.answerFor(type) != null) {
            continue;
          }
          final policy = await ref
              .read(syncPolicyServiceProvider)
              .getPolicy(latest.id);
          final folder = await _nestedGitignore(policy.syncSources);
          if (!_alive()) return;
          if (folder == null || !scheduled.add(key)) continue;
          unawaited(
            askBackup(
              repository: latest,
              type: type,
              folderPath: folder,
            ).then((_) {}),
          );
        } on Object catch (error) {
          debugPrint(
            '[PendingIgnoreAsk] subfolder backup scan skipped: $error',
          );
        }
      }

      for (final pair in syncPairs) {
        final key = _askKey(pair.id, true, type);
        if (scheduled.contains(key)) continue;
        try {
          final latest = await pairService.get(pair.id);
          if (!_alive()) return;
          if (latest == null || latest.excludeRules.answerFor(type) != null) {
            continue;
          }
          final folder = await _nestedGitignore(_localSourceFolders(latest));
          if (!_alive()) return;
          if (folder == null || !scheduled.add(key)) continue;
          unawaited(_askPairAndPersist(latest, type, folder));
        } on Object catch (error) {
          debugPrint('[PendingIgnoreAsk] subfolder pair scan skipped: $error');
        }
      }
    } on Object catch (error) {
      debugPrint('[PendingIgnoreAsk] subfolder scan skipped: $error');
    }
  }

  static const _searchedKey = 'ignore_files_searched_v1';
  static const _searchAgainAfter = Duration(days: 7);

  /// The first of [folders] with a `.gitignore` at any depth. The search reads
  /// every subfolder, so a folder without one is searched once a week.
  Future<String?> _nestedGitignore(List<String> folders) async {
    final detection = ref.read(ignoreDetectionServiceProvider);
    final database = ref.read(appDatabaseProvider);
    for (final folder in folders) {
      final searched = await _searchedFolders(database);
      final last = searched[folder];
      final now = DateTime.now();
      if (last is int &&
          now.difference(DateTime.fromMillisecondsSinceEpoch(last)) <
              _searchAgainAfter) {
        continue;
      }
      if (!_alive()) return null;
      final found = await detection.detectPaths([folder], recursive: true);
      if (found.hasGitignore) return folder;
      searched[folder] = now.millisecondsSinceEpoch;
      searched.removeWhere(
        (_, at) =>
            at is! int ||
            now.difference(DateTime.fromMillisecondsSinceEpoch(at)) >=
                _searchAgainAfter,
      );
      await database
          .into(database.appPreferences)
          .insertOnConflictUpdate(
            AppPreferencesCompanion.insert(
              key: _searchedKey,
              value: jsonEncode(searched),
            ),
          );
    }
    return null;
  }

  static Future<Map<String, Object?>> _searchedFolders(
    AppDatabase database,
  ) async {
    final row = await (database.select(
      database.appPreferences,
    )..where((table) => table.key.equals(_searchedKey))).getSingleOrNull();
    try {
      return Map<String, Object?>.from(jsonDecode(row?.value ?? '{}') as Map);
    } on Object {
      return {};
    }
  }

  static List<IgnoreFileType> _unanswered(ExcludeRules rules) => [
    for (final type in IgnoreFileType.values)
      if (rules.answerFor(type) == null) type,
  ];

  static bool _detected(IgnoreFileType type, IgnoreDetectionResult detection) =>
      switch (type) {
        IgnoreFileType.gitignore => detection.hasGitignore,
        IgnoreFileType.stignore => detection.hasStignore,
      };

  static List<String> _localSourceFolders(SyncPair pair) {
    final folders = <String>[];
    for (final endpoint in pair.sources) {
      if (!endpoint.isLocal) continue;
      final path = (endpoint.localPath ?? endpoint.path).trim();
      if (path.isNotEmpty) folders.add(path);
    }
    return folders;
  }
}

extension on SyncEndpoint {
  bool get isLocal => kind.trim().toLowerCase() != 'remote';
}
