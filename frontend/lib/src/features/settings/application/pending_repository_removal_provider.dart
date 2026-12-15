import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'pending_repository_removal_provider.g.dart';

/// Repository ids removed from the UI while their five-second Undo window is
/// open. Lists filter these ids out until the removal commits or is undone.
@Riverpod(keepAlive: true)
class PendingRepositoryRemoval extends _$PendingRepositoryRemoval {
  @override
  Set<String> build() => const <String>{};

  void markPending(String repositoryId) {
    if (!ref.mounted || state.contains(repositoryId)) return;
    state = {...state, repositoryId};
  }

  void clear(String repositoryId) {
    if (!ref.mounted || !state.contains(repositoryId)) return;
    state = {...state}..remove(repositoryId);
  }
}
