import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/repository_capabilities.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/transfer_formatters.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/app_shell.dart';
import '../../../core/widgets/app_test_keys.dart';
import '../../backup/presentation/backup_screen.dart';
import '../../connections/presentation/connect_screen.dart';
import '../../restore/presentation/restore_screen.dart';
import '../../settings/presentation/settings_screen.dart';
import '../application/repository_browser_controller.dart';
import '../data/repository_config_service.dart';
import '../domain/repository_config.dart';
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
    final theme = Theme.of(context);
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

    final repositories = repositoriesAsync.asData?.value ?? const [];

    return AppShell(
      selectedDestination: AppDestination.dashboard,
      onDestinationSelected: (destination) => _openDestination(
        context,
        ref,
        destination,
        repositories,
        selectedRepositoryId,
      ),
      child: Scaffold(
        body: RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(repositoriesProvider);
          },
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverAppBar(
                pinned: true,
                foregroundColor: colorScheme.onSurface,
                backgroundColor: colorScheme.surface,
                title: Text(
                  'Repositories',
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: colorScheme.onSurface,
                  ),
                ),
                actions: [
                  IconButton(
                    tooltip: 'Refresh',
                    onPressed: () => ref.invalidate(repositoriesProvider),
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                  IconButton(
                    key: AppTestKeys.addRepository,
                    tooltip: 'Add Repository',
                    onPressed: () => Navigator.of(context)
                        .push(
                          MaterialPageRoute(
                            builder: (_) => const ConnectScreen(),
                          ),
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
                                    builder: (_) => const ConnectScreen(),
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
                    SliverToBoxAdapter(
                      child: _RepositoryGrid(
                        repositories: repositories,
                        itemBuilder: (repository) => _RepositoryCard(
                          repository: repository,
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
                      ),
                    ),
                  ];
                },
                loading: () => [
                  const SliverToBoxAdapter(child: _RepositorySkeletonGrid()),
                ],
                error: (error, _) => [
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 720),
                          child: _RepositoryLoadError(
                            message: uiErrorMessage(error),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 24)),
            ],
          ),
        ),
      ),
    );
  }

  void _openDestination(
    BuildContext context,
    WidgetRef ref,
    AppDestination destination,
    List<RepositoryConfig> repositories,
    String? selectedRepositoryId,
  ) {
    if (destination == AppDestination.dashboard) return;

    RepositoryConfig? selectedRepository;
    for (final repository in repositories) {
      if (repository.id == selectedRepositoryId &&
          RepositoryCapabilities.describe(repository).isAvailable) {
        selectedRepository = repository;
        break;
      }
    }
    selectedRepository ??= RepositoryCapabilities.firstUsableRepository(
      repositories,
    );

    Widget? destinationScreen;
    switch (destination) {
      case AppDestination.dashboard:
        return;
      case AppDestination.backup:
        destinationScreen = BackupScreen(repository: selectedRepository);
        break;
      case AppDestination.restore:
        destinationScreen = RestoreScreen(repository: selectedRepository);
        break;
      case AppDestination.browse:
        if (selectedRepository != null) {
          destinationScreen = RepositoryDetailScreen(
            repository: selectedRepository,
          );
        }
        break;
      case AppDestination.settings:
        destinationScreen = const SettingsScreen();
        break;
    }

    if (destinationScreen == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Connect an available repository to continue.'),
          action: SnackBarAction(
            label: 'Connect',
            onPressed: () {
              Navigator.of(context)
                  .push(
                    MaterialPageRoute(builder: (_) => const ConnectScreen()),
                  )
                  .then((_) => ref.invalidate(repositoriesProvider));
            },
          ),
        ),
      );
      return;
    }

    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => destinationScreen!));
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
  final VoidCallback onOpen;

  const _RepositoryCard({required this.repository, required this.onOpen});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final appTheme = context.appTheme;
    final colorScheme = theme.colorScheme;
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
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(unavailableReason)));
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
        child: Card(
          margin: EdgeInsets.zero,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            borderRadius: BorderRadius.circular(appTheme.cardRadius),
            onTap: handleTap,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: colorScheme.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(
                            appTheme.iconContainerRadius,
                          ),
                        ),
                        child: Icon(
                          isLocal
                              ? Icons.storage_rounded
                              : Icons.cloud_done_rounded,
                          color: colorScheme.primary,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              repository.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 2),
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
                      const SizedBox(width: 8),
                      Icon(
                        Icons.chevron_right_rounded,
                        color: colorScheme.onSurface.withValues(
                          alpha: appTheme.mutedMedium,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    repository.path,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.codeTextStyle(
                      theme.textTheme.bodyMedium,
                      color: colorScheme.onSurface.withValues(alpha: 0.76),
                    ),
                  ),
                  const Spacer(),
                  if (!isAvailable)
                    _RepositoryMetaItem(
                      icon: Icons.lock_outline_rounded,
                      label: 'Unavailable in this app',
                    )
                  else if (statsAsync == null)
                    const _RepositoryMetaItem(
                      icon: Icons.schedule_rounded,
                      label: 'Status loading…',
                    )
                  else
                    statsAsync.when(
                      data: (stats) => _RepositoryMeta(
                        snapshots: stats.totalSnapshots,
                        daysSinceLastBackup: stats.daysSinceLastBackup,
                        totalSizeBytes: stats.statsLoaded
                            ? stats.totalSizeBytes
                            : null,
                      ),
                      loading: () => const _RepositoryMetaItem(
                        icon: Icons.sync_rounded,
                        label: 'Loading status…',
                      ),
                      error: (_, _) => const _RepositoryMetaItem(
                        icon: Icons.info_outline_rounded,
                        label: 'Status unavailable',
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RepositoryGrid extends StatelessWidget {
  const _RepositoryGrid({
    required this.repositories,
    required this.itemBuilder,
  });

  final List<RepositoryConfig> repositories;
  final Widget Function(RepositoryConfig repository) itemBuilder;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1120),
        child: GridView.builder(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 420,
            mainAxisExtent: _repositoryCardExtent(context),
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
          ),
          itemCount: repositories.length,
          itemBuilder: (context, index) => itemBuilder(repositories[index]),
        ),
      ),
    );
  }
}

class _RepositoryMeta extends StatelessWidget {
  const _RepositoryMeta({
    required this.snapshots,
    required this.daysSinceLastBackup,
    required this.totalSizeBytes,
  });

  final int snapshots;
  final int daysSinceLastBackup;
  final int? totalSizeBytes;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 14,
      runSpacing: 6,
      children: [
        _RepositoryMetaItem(
          icon: Icons.history_rounded,
          label: '$snapshots ${snapshots == 1 ? 'snapshot' : 'snapshots'}',
        ),
        _RepositoryMetaItem(
          icon: Icons.schedule_rounded,
          label: _lastBackupLabel(daysSinceLastBackup),
        ),
        if (totalSizeBytes != null)
          _RepositoryMetaItem(
            icon: Icons.storage_outlined,
            label: TransferFormatters.formatBytes(totalSizeBytes!),
          ),
      ],
    );
  }
}

class _RepositoryMetaItem extends StatelessWidget {
  const _RepositoryMetaItem({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          icon,
          size: 15,
          color: colorScheme.onSurface.withValues(alpha: appTheme.mutedMedium),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurface.withValues(alpha: appTheme.mutedHigh),
          ),
        ),
      ],
    );
  }
}

String _lastBackupLabel(int? days) {
  if (days == null || days < 0) return 'No backups yet';
  if (days == 0) return 'Today';
  if (days == 1) return 'Yesterday';
  return '${days}d ago';
}

class _RepositorySkeletonGrid extends StatefulWidget {
  const _RepositorySkeletonGrid();

  @override
  State<_RepositorySkeletonGrid> createState() => _RepositorySkeletonGridState();
}

class _RepositorySkeletonGridState extends State<_RepositorySkeletonGrid>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _opacity;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    );
    _opacity = Tween<double>(begin: 0.45, end: 0.9).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
    );
    // One animation for the whole grid (cheap). Reduced-motion users get a
    // static, legible skeleton instead of a pulsing one.
    if (!MediaQuery.disableAnimationsOf(context)) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _opacity,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: GridView.builder(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 420,
              mainAxisExtent: _repositoryCardExtent(context),
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
            ),
            itemCount: 3,
            itemBuilder: (context, index) => const _RepositorySkeletonCard(),
          ),
        ),
      ),
    );
  }
}

/// Mirrors the real repository card anatomy so the arriving content is
/// recognizable: icon container, name/kind bars, path bars, meta row.
class _RepositorySkeletonCard extends StatelessWidget {
  const _RepositorySkeletonCard();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final appTheme = context.appTheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(appTheme.cardRadius),
        border: Border.all(
          color: colorScheme.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(
                    appTheme.iconContainerRadius,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _SkeletonBar(width: 140, height: 14),
                    SizedBox(height: 8),
                    _SkeletonBar(width: 88, height: 11),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          const _SkeletonBar(height: 12),
          const SizedBox(height: 8),
          const _SkeletonBar(width: 190, height: 12),
          const Spacer(),
          const Row(
            children: [
              _SkeletonBar(width: 92, height: 11),
              SizedBox(width: 14),
              _SkeletonBar(width: 72, height: 11),
            ],
          ),
        ],
      ),
    );
  }
}

class _SkeletonBar extends StatelessWidget {
  const _SkeletonBar({this.width, this.height = 12});

  final double? width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(height / 2),
      ),
    );
  }
}

class _RepositoryLoadError extends StatelessWidget {
  const _RepositoryLoadError({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final appTheme = context.appTheme;
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.error_outline_rounded, color: appTheme.danger),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            'Unable to load repositories. Pull to refresh.\n$message',
            style: TextStyle(color: colorScheme.onSurface),
          ),
        ),
      ],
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
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 56),
      child: Column(
        children: [
          Icon(
            Icons.folder_off_rounded,
            size: 48,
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

/// Card height grows with the user's text scale (capped, mirroring the iOS
/// tab-bar clamp in app_shell.dart) so the meta row and path never clip.
double _repositoryCardExtent(BuildContext context) {
  final scale = MediaQuery.textScalerOf(context).scale(1.0);
  return 196 * scale.clamp(1.0, 1.35);
}
