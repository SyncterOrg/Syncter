import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../auth/application/auth_controller.dart';
import '../../auth/data/sync_client_service.dart';
import '../../auth/presentation/login_screen.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../setup/presentation/setup_screen.dart';
import '../../../core/ffi/repository.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool _isCheckingHealth = false;
  String? _healthResult;

  bool _isPruning = false;
  String? _pruneResult;

  @override
  Widget build(BuildContext context) {
    final userAsync = ref.watch(authControllerProvider);
    final user = userAsync.value;
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Settings'),
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          // ─── Account Section ───
          _buildSectionHeader(context, 'Account', Icons.person_outline),

          if (user == null)
            Card(
              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: ListTile(
                leading: CircleAvatar(
                  backgroundColor: colorScheme.primaryContainer,
                  child: Icon(Icons.login, color: colorScheme.primary),
                ),
                title: const Text('Login / Sign Up'),
                subtitle: const Text('Enable settings sync across devices'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                        builder: (context) => const LoginScreen()),
                  );
                },
              ),
            )
          else ...[
            Card(
              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Column(
                children: [
                  ListTile(
                    leading: CircleAvatar(
                      backgroundColor: colorScheme.primaryContainer,
                      child: Text(
                        user.email[0].toUpperCase(),
                        style: TextStyle(
                            color: colorScheme.primary,
                            fontWeight: FontWeight.bold),
                      ),
                    ),
                    title: Text(user.email),
                    subtitle: const Text('Logged in'),
                    trailing: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.green.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.check_circle,
                              color: Colors.green, size: 14),
                          SizedBox(width: 4),
                          Text('Connected',
                              style: TextStyle(
                                  color: Colors.green, fontSize: 12)),
                        ],
                      ),
                    ),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.sync),
                    title: const Text('Sync Server'),
                    subtitle: const Text('http://localhost:8080'),
                    trailing: IconButton(
                      icon: const Icon(Icons.edit_outlined),
                      onPressed: () => _showSyncServerDialog(context, ref),
                    ),
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 16),

          // ─── Repository Management ───
          _buildSectionHeader(
              context, 'Repository Management', Icons.folder_outlined),

          Card(
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Column(
              children: [
                // Health Check
                ListTile(
                  leading: Icon(Icons.health_and_safety_outlined,
                      color: _healthResult == null
                          ? null
                          : (_healthResult == 'healthy'
                              ? Colors.green
                              : Colors.orange)),
                  title: const Text('Repository Health Check'),
                  subtitle: Text(_healthResult != null
                      ? 'Status: $_healthResult'
                      : 'Verify repository integrity'),
                  trailing: _isCheckingHealth
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child:
                              CircularProgressIndicator(strokeWidth: 2))
                      : IconButton(
                          icon: const Icon(Icons.play_arrow_rounded),
                          onPressed: _runHealthCheck,
                        ),
                ),
                const Divider(height: 1),
                // Prune
                ListTile(
                  leading: Icon(Icons.cleaning_services_outlined,
                      color: _pruneResult != null ? Colors.green : null),
                  title: const Text('Prune Unused Data'),
                  subtitle: Text(_pruneResult != null
                      ? _pruneResult!
                      : 'Reclaim storage space'),
                  trailing: _isPruning
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child:
                              CircularProgressIndicator(strokeWidth: 2))
                      : IconButton(
                          icon: const Icon(Icons.play_arrow_rounded),
                          onPressed: () => _showPruneDialog(context),
                        ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 8),

          // Repository List
          _buildRepositoryList(context, ref),

          const SizedBox(height: 16),

          // ─── Danger Zone ───
          if (user != null) ...[
            _buildSectionHeader(context, 'Session', Icons.logout),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: OutlinedButton.icon(
                onPressed: () async {
                  await ref.read(authControllerProvider.notifier).logout();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Logged out')),
                    );
                  }
                },
                icon: const Icon(Icons.logout, color: Colors.red),
                label: const Text('Logout',
                    style: TextStyle(color: Colors.red)),
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: Colors.red),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSectionHeader(
      BuildContext context, String title, IconData icon) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Row(
        children: [
          Icon(icon,
              size: 18,
              color: Theme.of(context).colorScheme.primary),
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

  Widget _buildRepositoryList(BuildContext context, WidgetRef ref) {
    return FutureBuilder(
      future: ref.read(repositoryConfigServiceProvider).getRepositories(),
      builder: (context, snapshot) {
        if (!snapshot.hasData || snapshot.data!.isEmpty) {
          return const SizedBox.shrink();
        }

        final repos = snapshot.data!;
        return Card(
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Column(
            children: repos.map((repo) {
              return ListTile(
                leading: Icon(
                  repo.type == 'local'
                      ? Icons.folder_outlined
                      : Icons.cloud_outlined,
                ),
                title: Text(repo.name),
                subtitle: Text(
                  repo.path,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: IconButton(
                  icon: const Icon(Icons.delete_outline,
                      color: Colors.red, size: 20),
                  onPressed: () => _confirmDeleteRepo(context, ref, repo.id),
                ),
              );
            }).toList(),
          ),
        );
      },
    );
  }

  void _showSyncServerDialog(BuildContext context, WidgetRef ref) {
    final controller = TextEditingController(text: 'http://localhost:8080');
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Sync Server URL'),
          content: TextField(
            controller: controller,
            decoration: const InputDecoration(
              hintText: 'Enter server URL',
              border: OutlineInputBorder(),
              prefixIcon: Icon(Icons.link),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                await ref
                    .read(syncClientServiceProvider)
                    .setServerUrl(controller.text);
                if (context.mounted) {
                  Navigator.pop(context);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                        content: Text('Server URL updated')),
                  );
                }
              },
              child: const Text('Save'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _runHealthCheck() async {
    setState(() {
      _isCheckingHealth = true;
      _healthResult = null;
    });

    try {
      // Get password from the first configured repo
      final repos = await ref
          .read(repositoryConfigServiceProvider)
          .getRepositories();
      if (repos.isEmpty) {
        setState(() {
          _isCheckingHealth = false;
          _healthResult = 'No repository configured';
        });
        return;
      }

      final result =
          await ref.read(ffiRepositoryProvider).check(repos.first.password);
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
      final repos = await ref
          .read(repositoryConfigServiceProvider)
          .getRepositories();
      if (repos.isEmpty) {
        setState(() {
          _isPruning = false;
          _pruneResult = 'No repository configured';
        });
        return;
      }

      await ref
          .read(ffiRepositoryProvider)
          .prune(repos.first.password, '5');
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

  void _confirmDeleteRepo(
      BuildContext context, WidgetRef ref, String repoId) {
    final outerContext = context;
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
              style: FilledButton.styleFrom(
                backgroundColor: Colors.red,
              ),
              onPressed: () async {
                await ref
                    .read(repositoryConfigServiceProvider)
                    .removeRepository(repoId);
                if (dialogContext.mounted) Navigator.pop(dialogContext);
                final hasRepos = await ref
                    .read(repositoryConfigServiceProvider)
                    .hasRepositories();
                if (!hasRepos && outerContext.mounted) {
                  Navigator.of(outerContext).pushAndRemoveUntil(
                    MaterialPageRoute(builder: (_) => const SetupScreen()),
                    (route) => false,
                  );
                } else if (outerContext.mounted) {
                  setState(() {});
                }
              },
              child: const Text('Remove'),
            ),
          ],
        );
      },
    );
  }
}
