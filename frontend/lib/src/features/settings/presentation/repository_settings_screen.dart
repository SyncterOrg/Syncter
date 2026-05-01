import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/repository_capabilities.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/ffi/repository.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/data/repository_metadata_cache_service.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../data/sync_preferences_service.dart';
import '../../sync/data/mirrored_repository_sync_service.dart';
import '../data/backup_defaults_service.dart';
import '../../setup/presentation/setup_screen.dart';

class RepositorySettingsScreen extends ConsumerStatefulWidget {
  final RepositoryConfig repository;

  const RepositorySettingsScreen({super.key, required this.repository});

  @override
  ConsumerState<RepositorySettingsScreen> createState() =>
      _RepositorySettingsScreenState();
}

class _RepositorySettingsScreenState
    extends ConsumerState<RepositorySettingsScreen> {
  late RepositoryConfig _repository;
  bool _isCheckingHealth = false;
  String? _healthResult;

  bool _isPruning = false;
  String? _pruneResult;

  @override
  void initState() {
    super.initState();
    _repository = widget.repository;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final appTheme = context.appTheme;
    final colorScheme = theme.colorScheme;
    final repository = _repository;
    final isLocal = repository.type == 'local';
    final availability = RepositoryCapabilities.describe(repository);
    final canPrune = RepositoryCapabilities.canRunPrune(repository);

    return Scaffold(
      appBar: AppBar(title: const Text('Repository Settings')),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Text(
              repository.name,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Card(
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      CircleAvatar(
                        backgroundColor: colorScheme.primaryContainer,
                        child: Icon(
                          isLocal
                              ? Icons.storage_rounded
                              : Icons.cloud_done_rounded,
                          color: colorScheme.onPrimaryContainer,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              isLocal
                                  ? 'Local repository'
                                  : 'Remote ${repository.type}',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              repository.path,
                              style: context.codeTextStyle(
                                theme.textTheme.bodyMedium,
                                color: colorScheme.onSurface.withValues(
                                  alpha: 0.68,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  FilledButton.tonalIcon(
                    onPressed: availability.isAvailable
                        ? () async {
                            ref
                                .read(selectedRepositoryIdProvider.notifier)
                                .set(repository.id);
                            await ref
                                .read(repositoryConfigServiceProvider)
                                .setSelectedRepositoryId(repository.id);
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  '${repository.name} is now active.',
                                ),
                              ),
                            );
                          }
                        : null,
                    icon: const Icon(Icons.check_circle_outline_rounded),
                    label: const Text('Use This Repository'),
                  ),
                ],
              ),
            ),
          ),
          if (!availability.isAvailable)
            Card(
              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              color: colorScheme.secondaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      color: colorScheme.onSecondaryContainer,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        availability.reason ??
                            'This repository is unavailable in the current app variant.',
                        style: TextStyle(
                          color: colorScheme.onSecondaryContainer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          FutureBuilder<String>(
            future: ref
                .read(backupDefaultsServiceProvider)
                .getGlobalCompression(),
            builder: (context, snapshot) {
              final globalCompression = normalizeBackupCompression(
                snapshot.data,
              );
              final repoCompression = repository.defaultCompression.trim();
              final effectiveCompression = repoCompression.isEmpty
                  ? globalCompression
                  : normalizeBackupCompression(repoCompression);

              return Card(
                margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: ListTile(
                  leading: const Icon(Icons.compress_rounded),
                  title: const Text('Default backup compression'),
                  subtitle: Text(
                    repoCompression.isEmpty
                        ? 'Inheriting global default: ${backupCompressionLabel(effectiveCompression)}'
                        : 'Repository default: ${backupCompressionLabel(effectiveCompression)}',
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => _showCompressionDialog(globalCompression),
                ),
              );
            },
          ),
          _buildSectionHeader(
            context,
            'Maintenance',
            Icons.health_and_safety_outlined,
          ),
          Card(
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Column(
              children: [
                ListTile(
                  leading: Icon(
                    Icons.health_and_safety_outlined,
                    color: _healthResult == null
                        ? null
                        : (_healthResult == 'healthy'
                              ? appTheme.success
                              : appTheme.warning),
                  ),
                  title: const Text('Repository Health Check'),
                  subtitle: Text(
                    _healthResult != null
                        ? 'Status: $_healthResult'
                        : 'Verify repository integrity',
                  ),
                  trailing: _isCheckingHealth
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : IconButton(
                          icon: const Icon(Icons.play_arrow_rounded),
                          onPressed: availability.isAvailable
                              ? _runHealthCheck
                              : null,
                        ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: Icon(
                    Icons.cleaning_services_outlined,
                    color: _pruneResult != null ? appTheme.success : null,
                  ),
                  title: const Text('Prune Unused Data'),
                  subtitle: Text(
                    _pruneResult != null
                        ? _pruneResult!
                        : 'Reclaim storage space for this repository',
                  ),
                  trailing: _isPruning
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : IconButton(
                          icon: const Icon(Icons.play_arrow_rounded),
                          onPressed: canPrune
                              ? () => _showPruneDialog(context)
                              : null,
                        ),
                ),
              ],
            ),
          ),
          _buildSectionHeader(context, 'Danger Zone', Icons.delete_outline),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                foregroundColor: colorScheme.onErrorContainer,
                backgroundColor: colorScheme.errorContainer,
              ),
              onPressed: () => _confirmDeleteRepo(context),
              icon: const Icon(Icons.delete_outline_rounded),
              label: Text('Remove ${repository.name}'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(
    BuildContext context,
    String title,
    IconData icon,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Row(
        children: [
          Icon(icon, size: 18, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 8),
          Text(
            title,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _runHealthCheck() async {
    final availability = RepositoryCapabilities.describe(_repository);
    if (!availability.isAvailable) {
      setState(() {
        _healthResult = availability.reason;
      });
      return;
    }

    setState(() {
      _isCheckingHealth = true;
      _healthResult = null;
    });

    try {
      final repository = _repository;
      final effectiveRemote = repository.remoteName.isNotEmpty
          ? repository.remoteName
          : (repository.type == 'local' ? '' : repository.type);
      await ref
          .read(ffiRepositoryProvider)
          .connectWithStoredConfig(
            effectiveRemote,
            repository.path,
            serializedRemoteConfig: repository.rcloneConfig,
          );

      final result = await ref
          .read(ffiRepositoryProvider)
          .check(repository.password);
      final healthy = result['healthy'] ?? result['data']?['healthy'] ?? false;
      setState(() {
        _isCheckingHealth = false;
        _healthResult = healthy ? 'healthy' : 'issues found';
      });
    } catch (e) {
      setState(() {
        _isCheckingHealth = false;
        _healthResult = 'error: $e';
      });
    }
  }

  void _showPruneDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Prune Repository'),
          content: const Text(
            'This will remove unused data from the repository to reclaim storage space. '
            'This operation is safe and will not affect your snapshots.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                Navigator.pop(context);
                _runPrune();
              },
              child: const Text('Prune'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _runPrune() async {
    if (!RepositoryCapabilities.canRunPrune(_repository)) {
      setState(() {
        _pruneResult = RepositoryCapabilities.unsupportedMutationReason;
      });
      return;
    }

    setState(() {
      _isPruning = true;
      _pruneResult = null;
    });

    try {
      final repository = _repository;
      final effectiveRemote = repository.remoteName.isNotEmpty
          ? repository.remoteName
          : (repository.type == 'local' ? '' : repository.type);
      await ref
          .read(ffiRepositoryProvider)
          .connectWithStoredConfig(
            effectiveRemote,
            repository.path,
            serializedRemoteConfig: repository.rcloneConfig,
          );

      await ref.read(ffiRepositoryProvider).prune(repository.password, '5');
      await ref
          .read(repositoryMetadataStoreProvider)
          .removeRepositoryStats(repository.id);
      ref.invalidate(repositoryStatsProvider(repository));
      setState(() {
        _isPruning = false;
        _pruneResult = 'Prune completed successfully';
      });
    } catch (e) {
      setState(() {
        _isPruning = false;
        _pruneResult = 'Error: $e';
      });
    }
  }

  void _confirmDeleteRepo(BuildContext context) {
    final repository = _repository;
    final availability = RepositoryCapabilities.describe(repository);
    final deleteMessage = _deleteRepositoryMessage(repository, availability);

    showDialog(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Remove Repository'),
          content: Text(deleteMessage),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () async {
                await ref
                    .read(repositoryConfigServiceProvider)
                    .removeRepository(_repository.id);
                ref.invalidate(repositoriesProvider);
                final syncPreferences = await ref
                    .read(syncPreferencesServiceProvider)
                    .getSettings();
                if (syncPreferences.syncOnConfigurationChange) {
                  try {
                    await ref
                        .read(mirroredRepositorySyncServiceProvider)
                        .pushLocalRepositories();
                  } catch (_) {
                    // Ignore backend sync failures during local removal.
                  }
                }
                if (dialogContext.mounted) Navigator.pop(dialogContext);
                final hasRepos = await ref
                    .read(repositoryConfigServiceProvider)
                    .hasRepositories();
                if (!context.mounted) return;
                if (!hasRepos) {
                  Navigator.of(context).pushAndRemoveUntil(
                    MaterialPageRoute(builder: (_) => const SetupScreen()),
                    (route) => false,
                  );
                  return;
                }
                Navigator.of(context).popUntil((route) => route.isFirst);
              },
              child: const Text('Remove'),
            ),
          ],
        );
      },
    );
  }

  String _deleteRepositoryMessage(
    RepositoryConfig repository,
    RepositoryAvailability availability,
  ) {
    if (repository.type == 'local' && availability.deletesStoredData) {
      return 'This will permanently delete the repository directory and all backup data stored inside it. This cannot be undone.';
    }

    if (repository.type == 'local') {
      return 'This will remove the repository from this app only. The underlying local repository data will remain on the machine where it was created.';
    }

    return 'This will remove the repository from this app only. It does not delete snapshots or data stored in the remote backend.';
  }

  Future<void> _showCompressionDialog(String globalCompression) async {
    var selected = _repository.defaultCompression.trim();

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Repository Compression Default'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ChoiceChip(
                        label: const Text('Use global default'),
                        selected: selected.isEmpty,
                        onSelected: (_) {
                          setDialogState(() => selected = '');
                        },
                      ),
                      ...backupCompressionModes.map(
                        (mode) => ChoiceChip(
                          label: Text(backupCompressionLabel(mode)),
                          selected: selected == mode,
                          onSelected: (_) {
                            setDialogState(() => selected = mode);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    selected.isEmpty
                        ? 'Using global default: ${backupCompressionLabel(globalCompression)}'
                        : selected,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(
                        context,
                      ).colorScheme.onSurface.withValues(alpha: 0.62),
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () async {
                    final updated = _repository.copyWith(
                      defaultCompression: selected,
                    );
                    await ref
                        .read(repositoryConfigServiceProvider)
                        .addRepository(updated);
                    ref.invalidate(repositoriesProvider);
                    final syncPreferences = await ref
                        .read(syncPreferencesServiceProvider)
                        .getSettings();
                    if (syncPreferences.syncOnConfigurationChange) {
                      try {
                        await ref
                            .read(mirroredRepositorySyncServiceProvider)
                            .pushLocalRepositories(onlyRepository: updated);
                      } catch (_) {
                        // Ignore backend sync failures during local edits.
                      }
                    }
                    if (!mounted) return;
                    setState(() => _repository = updated);
                    if (dialogContext.mounted) {
                      Navigator.pop(dialogContext);
                    }
                  },
                  child: const Text('Save'),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
