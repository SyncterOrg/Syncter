import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/repository_capabilities.dart';
import '../../../core/theme/app_theme.dart';
import '../application/repository_browser_controller.dart';
import '../data/repository_config_service.dart';
import '../domain/repository_config.dart';
import '../../auth/application/auth_controller.dart';
import '../../settings/presentation/settings_screen.dart';
import '../../setup/presentation/setup_screen.dart';
import 'repository_detail_screen.dart';

class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final userAsync = ref.watch(authControllerProvider);
    final repositoriesAsync = ref.watch(repositoriesProvider);
    final storedSelectedRepositoryIdAsync = ref.watch(
      storedSelectedRepositoryIdProvider,
    );
    final selectedRepositoryId = ref.watch(selectedRepositoryIdProvider);
    final theme = Theme.of(context);
    final appTheme = context.appTheme;
    final colorScheme = theme.colorScheme;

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

    return Scaffold(
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(repositoriesProvider);
        },
        child: CustomScrollView(
          slivers: [
            SliverAppBar(
              expandedHeight: 148,
              pinned: true,
              foregroundColor: colorScheme.onSurface,
              flexibleSpace: FlexibleSpaceBar(
                title: Text(
                  'Hello, ${userAsync.value?.name ?? 'User'}!',
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: colorScheme.onSurface,
                  ),
                ),
                background: Container(
                  decoration: BoxDecoration(gradient: appTheme.heroGradient),
                ),
              ),
              actions: [
                IconButton(
                  tooltip: 'Add Repository',
                  onPressed: () => Navigator.of(context)
                      .push(
                        MaterialPageRoute(builder: (_) => const SetupScreen()),
                      )
                      .then((_) => ref.invalidate(repositoriesProvider)),
                  icon: const Icon(Icons.add_circle_outline_rounded),
                ),
                IconButton(
                  tooltip: 'Settings',
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const SettingsScreen()),
                  ),
                  icon: const Icon(Icons.settings_rounded),
                ),
              ],
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 20, 16, 12),
                child: Text(
                  'Repositories',
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
            ...repositoriesAsync.when(
              data: (repositories) {
                if (repositories.isEmpty) {
                  return [
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: _EmptyRepositoryState(
                          onAddRepository: () => Navigator.of(context)
                              .push(
                                MaterialPageRoute(
                                  builder: (_) => const SetupScreen(),
                                ),
                              )
                              .then(
                                (_) => ref.invalidate(repositoriesProvider),
                              ),
                        ),
                      ),
                    ),
                  ];
                }

                return [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    sliver: SliverList(
                      delegate: SliverChildBuilderDelegate((context, index) {
                        final repository = repositories[index];
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: _RepositoryCard(
                            repository: repository,
                            isSelected: repository.id == selectedRepositoryId,
                            onSelected: () async {
                              ref
                                  .read(selectedRepositoryIdProvider.notifier)
                                  .set(repository.id);
                              await ref
                                  .read(repositoryConfigServiceProvider)
                                  .setSelectedRepositoryId(repository.id);
                            },
                            onOpen: () async {
                              ref
                                  .read(selectedRepositoryIdProvider.notifier)
                                  .set(repository.id);
                              await ref
                                  .read(repositoryConfigServiceProvider)
                                  .setSelectedRepositoryId(repository.id);
                              if (!context.mounted) return;
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => RepositoryDetailScreen(
                                    repository: repository,
                                  ),
                                ),
                              );
                            },
                          ),
                        );
                      }, childCount: repositories.length),
                    ),
                  ),
                ];
              },
              loading: () => [
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: _RepositorySkeletonList(),
                  ),
                ),
              ],
              error: (error, _) => [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Card(
                      color: colorScheme.errorContainer,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Row(
                          children: [
                            Icon(
                              Icons.error_outline_rounded,
                              color: colorScheme.onErrorContainer,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                'Unable to load repositories: $error',
                                style: TextStyle(
                                  color: colorScheme.onErrorContainer,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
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

class _RepositoryCard extends ConsumerWidget {
  final RepositoryConfig repository;
  final bool isSelected;
  final VoidCallback onSelected;
  final VoidCallback onOpen;

  const _RepositoryCard({
    required this.repository,
    required this.isSelected,
    required this.onSelected,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final appTheme = context.appTheme;
    final colorScheme = theme.colorScheme;
    final availability = RepositoryCapabilities.describe(repository);
    final isAvailable = availability.isAvailable;
    final isRouteCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    final statsAsync = isSelected && isRouteCurrent && isAvailable
        ? ref.watch(repositoryStatsProvider(repository))
        : null;
    final isLocal = repository.type == 'local';

    return Opacity(
      opacity: isAvailable ? 1 : 0.74,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        decoration: BoxDecoration(
          color: isSelected
              ? colorScheme.primary.withValues(alpha: 0.14)
              : colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(appTheme.cardRadius),
          border: Border.all(
            color: isSelected
                ? colorScheme.primary.withValues(
                    alpha: appTheme.strongBorderOpacity,
                  )
                : colorScheme.outlineVariant.withValues(
                    alpha: appTheme.borderOpacity,
                  ),
          ),
          boxShadow: [
            BoxShadow(
              color: colorScheme.shadow.withValues(alpha: 0.14),
              blurRadius: 18,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(appTheme.cardRadius),
          onTap: isAvailable
              ? onOpen
              : () {
                  final reason = availability.reason;
                  if (reason == null || reason.isEmpty) {
                    return;
                  }
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(SnackBar(content: Text(reason)));
                },
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: isSelected
                            ? colorScheme.primary.withValues(alpha: 0.18)
                            : colorScheme.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(
                          appTheme.iconContainerRadius,
                        ),
                      ),
                      child: Icon(
                        isLocal
                            ? Icons.storage_rounded
                            : Icons.cloud_done_rounded,
                        color: isSelected
                            ? colorScheme.primary
                            : colorScheme.primary,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  repository.name,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              if (isSelected)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: colorScheme.primary.withValues(
                                      alpha: 0.16,
                                    ),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    'Selected',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: colorScheme.primary,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            availability.kindLabel,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurface.withValues(
                                alpha: appTheme.mutedMedium,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Text(
                  repository.path,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.codeTextStyle(
                    theme.textTheme.bodyMedium,
                    color: colorScheme.onSurface.withValues(alpha: 0.76),
                  ),
                ),
                if (!isAvailable && availability.reason != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    availability.reason!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurface.withValues(alpha: 0.72),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                if (statsAsync == null)
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      _MetricChip(
                        icon: isAvailable
                            ? Icons.tips_and_updates_rounded
                            : Icons.lock_outline_rounded,
                        label: isAvailable
                            ? 'Open to load stats'
                            : 'Unavailable in this app',
                      ),
                    ],
                  )
                else
                  statsAsync.when(
                    data: (stats) => Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        _MetricChip(
                          icon: Icons.history_rounded,
                          label: '${stats.totalSnapshots} snapshots',
                        ),
                        _MetricChip(
                          icon: Icons.schedule_rounded,
                          label: _lastBackupLabel(stats.daysSinceLastBackup),
                        ),
                      ],
                    ),
                    loading: () => const Row(
                      children: [
                        Expanded(child: _MetricChipSkeleton()),
                        SizedBox(width: 10),
                        Expanded(child: _MetricChipSkeleton()),
                      ],
                    ),
                    error: (_, _) => Text(
                      'Repository stats unavailable',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: appTheme.danger,
                      ),
                    ),
                  ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    OutlinedButton(
                      onPressed: isAvailable ? onSelected : null,
                      child: Text(isSelected ? 'Active' : 'Use'),
                    ),
                    const SizedBox(width: 10),
                    FilledButton.icon(
                      onPressed: isAvailable ? onOpen : null,
                      icon: const Icon(Icons.arrow_forward_rounded),
                      label: Text(isAvailable ? 'Open' : 'Unavailable'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _lastBackupLabel(int? days) {
    if (days == null || days < 0) return 'No backups yet';
    if (days == 0) return 'Backed up today';
    if (days == 1) return 'Backed up yesterday';
    return 'Backed up $days days ago';
  }
}

class _MetricChip extends StatelessWidget {
  final IconData icon;
  final String label;

  const _MetricChip({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: colorScheme.primary.withValues(
                alpha: appTheme.iconContainerOpacity,
              ),
              borderRadius: BorderRadius.circular(
                appTheme.iconContainerRadius - 6,
              ),
            ),
            child: Icon(icon, size: 14, color: colorScheme.primary),
          ),
          const SizedBox(width: 8),
          Text(label),
        ],
      ),
    );
  }
}

class _MetricChipSkeleton extends StatelessWidget {
  const _MetricChipSkeleton();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      height: 40,
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
      ),
    );
  }
}

class _RepositorySkeletonList extends StatelessWidget {
  const _RepositorySkeletonList();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: List.generate(
        3,
        (index) => const Padding(
          padding: EdgeInsets.only(bottom: 12),
          child: _RepositorySkeletonCard(),
        ),
      ),
    );
  }
}

class _RepositorySkeletonCard extends StatelessWidget {
  const _RepositorySkeletonCard();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      height: 210,
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(24),
      ),
    );
  }
}

class _EmptyRepositoryState extends StatelessWidget {
  final VoidCallback onAddRepository;

  const _EmptyRepositoryState({required this.onAddRepository});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    return Container(
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        children: [
          Icon(
            Icons.folder_off_rounded,
            size: 60,
            color: colorScheme.onSurface.withValues(alpha: 0.35),
          ),
          const SizedBox(height: 16),
          Text(
            'No repositories configured',
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Text(
            'Add a repository to browse snapshots, run backups, and restore data.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: colorScheme.onSurface.withValues(
                alpha: appTheme.mutedMedium,
              ),
            ),
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: onAddRepository,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Add Repository'),
          ),
        ],
      ),
    );
  }
}
