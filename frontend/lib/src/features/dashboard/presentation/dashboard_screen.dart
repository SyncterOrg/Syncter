import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/repository_capabilities.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/app_shell.dart';
import '../../../core/widgets/app_test_keys.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/shell_navigation.dart';
import '../../connections/presentation/connect_screen.dart';
import '../application/repository_browser_controller.dart';
import '../data/repository_config_service.dart';
import '../domain/repository_config.dart';
import '../domain/snapshot_summary.dart';
import 'repository_detail_screen.dart';

class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repositoriesAsync = ref.watch(repositoriesProvider);
    final storedSelectedRepositoryIdAsync = ref.watch(
      storedSelectedRepositoryIdProvider,
    );
    final selectedRepositoryId = ref.watch(selectedRepositoryIdProvider);

    repositoriesAsync.whenData((repositories) {
      if (repositories.isEmpty) return;

      final storedSelectedRepositoryId = storedSelectedRepositoryIdAsync.value;
      final nextRepositoryId = _resolveRepositorySelection(
        repositories,
        selectedRepositoryId,
        storedSelectedRepositoryId,
      );
      if (nextRepositoryId == selectedRepositoryId) {
        return;
      }

      WidgetsBinding.instance.addPostFrameCallback((_) async {
        ref.read(selectedRepositoryIdProvider.notifier).set(nextRepositoryId);
        await ref
            .read(repositoryConfigServiceProvider)
            .setSelectedRepositoryId(nextRepositoryId);
      });
    });

    final repositories = repositoriesAsync.value ?? const <RepositoryConfig>[];
    final subtitle = repositories.isEmpty
        ? null
        : '${repositories.length} '
              '${repositories.length == 1 ? 'location' : 'locations'}';

    void openAddRepository() {
      Navigator.of(context)
          .push(MaterialPageRoute(builder: (_) => const ConnectScreen()))
          .then((_) => ref.invalidate(repositoriesProvider));
    }

    void refresh() => ref.invalidate(repositoriesProvider);

    return AppShell(
      selectedDestination: AppDestination.dashboard,
      onDestinationSelected: (destination) =>
          openShellDestination(context, ref, destination),
      child: QuietPage(
        maxWidth: 880,
        scrollable: false,
        child: RefreshIndicator(
          onRefresh: () async {
            refresh();
          },
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            children: [
              QuietHeader(
                title: 'Repositories',
                subtitle: subtitle,
                actions: [
                  IconButton(
                    tooltip: 'Refresh',
                    onPressed: refresh,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                  IconButton(
                    key: AppTestKeys.addRepository,
                    tooltip: 'Add Repository',
                    onPressed: openAddRepository,
                    icon: const Icon(Icons.add_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 32),
              ...repositoriesAsync.when(
                data: (items) {
                  if (items.isEmpty) {
                    return [
                      QuietEmptyState(
                        title: 'No backups yet',
                        body:
                            'Add a backup location to start protecting files '
                            'and browsing versions.',
                        action: SizedBox(
                          width: 216,
                          child: QuietPrimaryButton(
                            label: 'Add repository',
                            onPressed: openAddRepository,
                          ),
                        ),
                      ),
                    ];
                  }

                  return [
                    _RepositoryList(
                      repositories: items,
                      onOpen: (repository) =>
                          _openRepository(context, ref, repository),
                    ),
                  ];
                },
                loading: () => const [_RepositoryListSkeleton()],
                error: (error, _) => [
                  QuietEmptyState(
                    title: 'Unable to load repositories',
                    body: uiErrorMessage(error),
                    action: QuietLink(label: 'Try again', onTap: refresh),
                  ),
                ],
              ),
              const SizedBox(height: 40),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openRepository(
    BuildContext context,
    WidgetRef ref,
    RepositoryConfig repository,
  ) async {
    ref.read(selectedRepositoryIdProvider.notifier).set(repository.id);
    await ref
        .read(repositoryConfigServiceProvider)
        .setSelectedRepositoryId(repository.id);
    if (!context.mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RepositoryDetailScreen(repository: repository),
      ),
    );
  }
}

String? _resolveRepositorySelection(
  List<RepositoryConfig> repositories,
  String? currentId,
  String? storedId,
) {
  RepositoryConfig? resolveUsable(String? id) {
    if (id == null || id.trim().isEmpty) return null;
    for (final repository in repositories) {
      final availability = RepositoryCapabilities.describe(repository);
      if (repository.id == id && availability.isAvailable) {
        return repository;
      }
    }
    return null;
  }

  final currentRepository = resolveUsable(currentId);
  if (currentRepository != null) return currentRepository.id;

  final storedRepository = resolveUsable(storedId);
  if (storedRepository != null) return storedRepository.id;

  return RepositoryCapabilities.firstUsableRepository(repositories)?.id;
}

class _RepositoryList extends StatelessWidget {
  const _RepositoryList({required this.repositories, required this.onOpen});

  final List<RepositoryConfig> repositories;
  final ValueChanged<RepositoryConfig> onOpen;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (final repository in repositories)
          _RepositoryRow(
            repository: repository,
            onOpen: () => onOpen(repository),
          ),
        // QuietRow draws the hairline above each row; close the list with one
        // bottom hairline so it reads as a single group.
        Container(height: 1, color: context.quietHair),
      ],
    );
  }
}

class _RepositoryRow extends ConsumerWidget {
  const _RepositoryRow({required this.repository, required this.onOpen});

  final RepositoryConfig repository;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final availability = RepositoryCapabilities.describe(repository);
    final isAvailable = availability.isAvailable;
    final isRouteCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    final statsAsync = isRouteCurrent && isAvailable
        ? ref.watch(repositoryStatsProvider(repository))
        : null;
    final isLocal = repository.type == 'local';
    final unavailableReason = availability.reason;

    void handleTap() {
      if (isAvailable) {
        onOpen();
        return;
      }
      if (unavailableReason == null || unavailableReason.isEmpty) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(unavailableReason)));
    }

    final semanticsLabel = isAvailable
        ? 'Open ${repository.name}, ${availability.kindLabel}, ${repository.path}'
        : '${repository.name}, ${availability.kindLabel}, unavailable. '
              '${unavailableReason ?? 'Tap for availability details.'}';

    return Semantics(
      button: true,
      excludeSemantics: true,
      label: semanticsLabel,
      onTap: handleTap,
      child: Opacity(
        opacity: isAvailable ? 1 : 0.74,
        child: QuietRow(
          title: repository.name,
          subtitle: _rowSubtitle(statsAsync, isAvailable: isAvailable),
          leading: RoleIcon(
            isLocal ? QuietRole.device : QuietRole.cloud,
            size: 22,
          ),
          onTap: handleTap,
        ),
      ),
    );
  }
}

String _rowSubtitle(
  AsyncValue<DashboardStats>? statsAsync, {
  required bool isAvailable,
}) {
  if (!isAvailable) return 'Unavailable in this app';
  if (statsAsync == null) return 'Status loading…';
  return statsAsync.when(
    data: _statsSummary,
    loading: () => 'Loading status…',
    error: (_, _) => 'Status unavailable',
  );
}

String _statsSummary(DashboardStats stats) {
  if (stats.totalSnapshots == 0) return 'No versions yet';
  final count = stats.totalSnapshots;
  return '$count ${count == 1 ? 'version' : 'versions'} · '
      '${_lastBackupLabel(stats.daysSinceLastBackup)}';
}

String _lastBackupLabel(int? days) {
  if (days == null || days < 0) return 'No backups yet';
  if (days == 0) return 'Today';
  if (days == 1) return 'Yesterday';
  return '${days}d ago';
}

class _RepositoryListSkeleton extends StatelessWidget {
  const _RepositoryListSkeleton();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (var index = 0; index < 3; index++)
          Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(vertical: 14),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: context.quietHair)),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 26,
                  child: Center(
                    child: Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        color: context.quietHair,
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _SkeletonBar(width: index.isEven ? 184 : 148),
                      const SizedBox(height: 8),
                      const _SkeletonBar(width: 116, height: 10),
                    ],
                  ),
                ),
              ],
            ),
          ),
        Container(height: 1, color: context.quietHair),
      ],
    );
  }
}

class _SkeletonBar extends StatelessWidget {
  const _SkeletonBar({required this.width, this.height = 12});

  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: context.quietHair,
        borderRadius: BorderRadius.circular(6),
      ),
    );
  }
}
