import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/repository.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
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
  bool _isCheckingHealth = false;
  String? _healthResult;

  bool _isPruning = false;
  String? _pruneResult;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final repository = widget.repository;
    final isLocal = repository.type == 'local';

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
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: colorScheme.onSurface.withValues(
                                  alpha: 0.68,
                                ),
                                fontFamily: 'monospace',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  FilledButton.tonalIcon(
                    onPressed: () async {
                      ref
                          .read(selectedRepositoryIdProvider.notifier)
                          .set(repository.id);
                      await ref
                          .read(repositoryConfigServiceProvider)
                          .setSelectedRepositoryId(repository.id);
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('${repository.name} is now active.'),
                        ),
                      );
                    },
                    icon: const Icon(Icons.check_circle_outline_rounded),
                    label: const Text('Use This Repository'),
                  ),
                ],
              ),
            ),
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
                              ? Colors.green
                              : Colors.orange),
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
                          onPressed: _runHealthCheck,
                        ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: Icon(
                    Icons.cleaning_services_outlined,
                    color: _pruneResult != null ? Colors.green : null,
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
                          onPressed: () => _showPruneDialog(context),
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
    setState(() {
      _isCheckingHealth = true;
      _healthResult = null;
    });

    try {
      final repository = widget.repository;
      final effectiveRemote = repository.remoteName.isNotEmpty
          ? repository.remoteName
          : (repository.type == 'local' ? '' : repository.type);
      await ref
          .read(ffiRepositoryProvider)
          .connect(effectiveRemote, repository.path);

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
    setState(() {
      _isPruning = true;
      _pruneResult = null;
    });

    try {
      final repository = widget.repository;
      final effectiveRemote = repository.remoteName.isNotEmpty
          ? repository.remoteName
          : (repository.type == 'local' ? '' : repository.type);
      await ref
          .read(ffiRepositoryProvider)
          .connect(effectiveRemote, repository.path);

      await ref.read(ffiRepositoryProvider).prune(repository.password, '5');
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
    showDialog(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Remove Repository'),
          content: const Text(
            'This will permanently delete the repository directory and all '
            'backup data stored inside it. This cannot be undone.',
          ),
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
                    .removeRepository(widget.repository.id);
                ref.invalidate(repositoriesProvider);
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
}
