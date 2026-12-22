import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/repository.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/domain/repository_config.dart';
import '../data/engine_account.dart';
import 'workspace_providers.dart';

/// The backups of the space this device shows: Personal, or one workspace.
/// Backups the key store does not name a space for belong to Personal.
/// Background jobs keep using [repositoriesProvider] for every space.
final spaceRepositoriesProvider = FutureProvider<List<RepositoryConfig>>((
  ref,
) async {
  final repositories = await ref.watch(repositoriesProvider.future);
  final spaceId = ref.watch(activeSpaceProvider);
  final workspaces =
      ref.watch(accountWorkspacesProvider).asData?.value ??
      const <AccountWorkspace>[];
  // Without workspaces every backup is Personal, so the key store is not read.
  if (workspaces.isEmpty && spaceId.isEmpty) return repositories;

  Map<String, String>? spaceOf;
  try {
    final rows = await ref.read(ffiRepositoryProvider).listBackupSettings();
    spaceOf = {
      for (final row in rows)
        (row['id'] ?? '').toString(): (row['workspaceId'] ?? '').toString(),
    };
  } on Object catch (error) {
    debugPrint('[spaceRepositoriesProvider] key store unreadable: $error');
  }
  if (spaceOf == null) {
    // The key store could not list the spaces: show Personal only.
    return spaceId.isEmpty ? repositories : const [];
  }
  return [
    for (final repository in repositories)
      if ((spaceOf[repository.id] ?? '') == spaceId) repository,
  ];
});
