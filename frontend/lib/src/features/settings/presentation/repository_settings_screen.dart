import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/selected_repository_session.dart';
import '../../../core/platform/repository_capabilities.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/data/repository_metadata_cache_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../setup/presentation/setup_screen.dart';
import '../../sync/data/mirrored_repository_sync_service.dart';
import '../data/backup_defaults_service.dart';
import '../data/sync_preferences_service.dart';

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
    final repository = _repository;
    final isLocal = repository.type == 'local';
    final operations = RepositoryCapabilities.operationsFor(repository);
    final availability = operations.availability;
    final pruneSupport = operations.prune;
    final subtitle =
        '${isLocal ? 'Local repository' : 'Remote ${repository.type}'} '
        '· ${repository.path}';

    return QuietPage(
      maxWidth: 560,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          QuietHeader(
            title: repository.name,
            subtitle: subtitle,
            onBack: () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(height: 40),
          if (!availability.isAvailable) ...[
            _HairlineNotice(
              message:
                  availability.reason ??
                  'This repository is unavailable in the current app variant.',
            ),
            const SizedBox(height: 24),
          ],
          const QuietSectionLabel('Repository'),
          QuietRow(title: 'Rename', onTap: _showRenameDialog),
          QuietRow(
            title: 'Password',
            subtitle: 'Update the saved password for this location.',
            onTap: _showPasswordDialog,
          ),
          QuietRow(
            title: 'Use this repository',
            subtitle: availability.isAvailable
                ? 'Make this the active backup location.'
                : 'Unavailable in this app variant.',
            onTap: availability.isAvailable
                ? () => _activateRepository(context)
                : null,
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

              return QuietRow(
                title: 'Default backup compression',
                subtitle: repoCompression.isEmpty
                    ? 'Inheriting global default: '
                          '${backupCompressionLabel(effectiveCompression)}'
                    : 'Repository default: '
                          '${backupCompressionLabel(effectiveCompression)}',
                onTap: () => _showCompressionDialog(globalCompression),
              );
            },
          ),
          const SizedBox(height: 32),
          const QuietSectionLabel('Maintenance'),
          QuietRow(
            title: 'Health check',
            subtitle: _isCheckingHealth
                ? 'Checking…'
                : (_healthResult == null
                      ? 'Verify repository integrity.'
                      : 'Status: $_healthResult'),
            trailingChevron: false,
            trailing: _isCheckingHealth
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      semanticsLabel: 'Running repository health check',
                    ),
                  )
                : _QuietRowAction(
                    label: 'Check',
                    semanticsLabel: 'Run repository health check',
                    onTap: availability.isAvailable ? _runHealthCheck : null,
                  ),
          ),
          QuietRow(
            title: 'Prune unused data',
            subtitle: _isPruning
                ? 'Pruning…'
                : (_pruneResult ?? 'Reclaim unused space.'),
            trailingChevron: false,
            trailing: _isPruning
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      semanticsLabel: 'Pruning repository',
                    ),
                  )
                : _QuietRowAction(
                    label: 'Prune',
                    semanticsLabel: 'Prune repository',
                    onTap: pruneSupport.isAvailable
                        ? () => _showPruneDialog(context)
                        : null,
                  ),
          ),
          const SizedBox(height: 32),
          const QuietSectionLabel('Danger zone'),
          _QuietDangerRow(
            label: 'Remove this repository',
            onTap: () => _confirmDeleteRepo(context),
          ),
          const SizedBox(height: 48),
        ],
      ),
    );
  }

  Future<void> _activateRepository(BuildContext context) async {
    ref.read(selectedRepositoryIdProvider.notifier).set(_repository.id);
    await ref
        .read(repositoryConfigServiceProvider)
        .setSelectedRepositoryId(_repository.id);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${_repository.name} is now active.')),
    );
  }

  Future<void> _showRenameDialog() async {
    final controller = TextEditingController(text: _repository.name);
    final formKey = GlobalKey<FormState>();
    final String? name;
    try {
      name = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          scrollable: true,
          title: const Text('Rename'),
          content: Form(
            key: formKey,
            child: TextFormField(
              controller: controller,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Name'),
              textInputAction: TextInputAction.done,
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Please enter a name';
                }
                return null;
              },
              onFieldSubmitted: (_) {
                if (formKey.currentState?.validate() ?? false) {
                  Navigator.of(dialogContext).pop(controller.text.trim());
                }
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (formKey.currentState?.validate() ?? false) {
                  Navigator.of(dialogContext).pop(controller.text.trim());
                }
              },
              child: const Text('Save'),
            ),
          ],
        ),
      );
    } finally {
      controller.dispose();
    }
    if (!mounted || name == null || name == _repository.name) return;

    final updated = _repository.copyWith(name: name);
    await ref.read(repositoryConfigServiceProvider).addRepository(updated);
    ref.invalidate(repositoriesProvider);
    await _pushRepositoryUpdate(updated);
    if (!mounted) return;
    setState(() => _repository = updated);
  }

  Future<void> _showPasswordDialog() async {
    final controller = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final String? password;
    try {
      password = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          scrollable: true,
          title: const Text('Repository password'),
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'The saved password unlocks this backup location. Changing '
                  'it does not re-encrypt existing backups, so it must match '
                  "the repository's password.",
                  style: context.quietBodySm,
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: controller,
                  autofocus: true,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'New password'),
                  textInputAction: TextInputAction.done,
                  validator: (value) {
                    if (value == null || value.isEmpty) {
                      return 'Please enter the repository password';
                    }
                    return null;
                  },
                  onFieldSubmitted: (_) {
                    if (formKey.currentState?.validate() ?? false) {
                      Navigator.of(dialogContext).pop(controller.text);
                    }
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (formKey.currentState?.validate() ?? false) {
                  Navigator.of(dialogContext).pop(controller.text);
                }
              },
              child: const Text('Save'),
            ),
          ],
        ),
      );
    } finally {
      controller.dispose();
    }
    if (!mounted || password == null || password == _repository.password) {
      return;
    }

    final updated = _repository.copyWith(password: password);
    await ref.read(repositoryConfigServiceProvider).addRepository(updated);
    ref.invalidate(repositoriesProvider);
    await _pushRepositoryUpdate(updated);
    if (!mounted) return;
    setState(() => _repository = updated);
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Repository password updated')),
    );
  }

  Future<void> _runHealthCheck() async {
    final availability = RepositoryCapabilities.operationsFor(_repository)
        .availability;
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
      final session = await ref
          .read(selectedRepositorySessionFacadeProvider)
          .connectRepository(_repository);

      final result = await session.ffiRepository.check(
        session.repository.password,
      );
      final healthy = result['healthy'] ?? result['data']?['healthy'] ?? false;
      setState(() {
        _isCheckingHealth = false;
        _healthResult = healthy ? 'healthy' : 'issues found';
      });
    } catch (error) {
      debugPrint('[RepositorySettings] health check failed: $error');
      setState(() {
        _isCheckingHealth = false;
        _healthResult = uiErrorMessage(
          error,
          fallback: 'The health check could not finish. Please try again.',
        );
      });
    }
  }

  Future<void> _showPruneDialog(BuildContext context) async {
    final settings = await showDialog<_PruneSettings>(
      context: context,
      builder: (_) => const _PruneDialog(),
    );
    if (settings == null || !mounted) return;
    await _runPrune(settings);
  }

  Future<void> _runPrune(_PruneSettings settings) async {
    final pruneSupport = RepositoryCapabilities.operationsFor(_repository)
        .prune;
    if (!pruneSupport.isAvailable) {
      setState(() {
        _pruneResult =
            pruneSupport.unavailableReason ??
            RepositoryCapabilities.unsupportedMutationReason;
      });
      return;
    }

    setState(() {
      _isPruning = true;
      _pruneResult = null;
    });

    try {
      final session = await ref
          .read(selectedRepositorySessionFacadeProvider)
          .connectRepository(_repository);

      await session.ffiRepository.prune(
        session.repository.password,
        settings.unusedPercent.toStringAsFixed(0),
        dryRun: settings.dryRun,
        repackCacheableOnly: settings.repackCacheableOnly,
        repackUncompressed: settings.repackUncompressed,
      );
      await ref
          .read(repositoryMetadataStoreProvider)
          .removeRepositoryStats(session.repository.id);
      ref.invalidate(repositoryStatsProvider(session.repository));
      setState(() {
        _isPruning = false;
        _pruneResult = settings.dryRun
            ? 'Prune dry run complete. No data was removed.'
            : 'Prune completed successfully';
      });
    } catch (error) {
      debugPrint('[RepositorySettings] prune failed: $error');
      setState(() {
        _isPruning = false;
        _pruneResult = uiErrorMessage(
          error,
          fallback: 'Pruning could not finish. Please try again.',
        );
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
        final colorScheme = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          title: const Text('Remove Repository'),
          content: Text(deleteMessage),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: colorScheme.error),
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

    return 'This removes the backup from this app only. It does not delete versions or data stored in the destination.';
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
                  _DialogChoiceRow(
                    label: 'Use global default',
                    selected: selected.isEmpty,
                    onTap: () => setDialogState(() => selected = ''),
                  ),
                  for (final mode in backupCompressionModes)
                    _DialogChoiceRow(
                      label: backupCompressionLabel(mode),
                      selected: selected == mode,
                      onTap: () => setDialogState(() => selected = mode),
                    ),
                  const SizedBox(height: 14),
                  Text(
                    selected.isEmpty
                        ? 'Using global default: '
                              '${backupCompressionLabel(globalCompression)}'
                        : selected,
                    style: context.quietBodySm,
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
                    await _pushRepositoryUpdate(updated);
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

  Future<void> _pushRepositoryUpdate(RepositoryConfig updated) async {
    final syncPreferences = await ref
        .read(syncPreferencesServiceProvider)
        .getSettings();
    if (!syncPreferences.syncOnConfigurationChange) return;
    try {
      await ref
          .read(mirroredRepositorySyncServiceProvider)
          .pushLocalRepositories(onlyRepository: updated);
    } catch (_) {
      // Ignore backend sync failures during local edits.
    }
  }
}

class _PruneSettings {
  const _PruneSettings({
    required this.unusedPercent,
    required this.dryRun,
    required this.repackCacheableOnly,
    required this.repackUncompressed,
  });

  final double unusedPercent;
  final bool dryRun;
  final bool repackCacheableOnly;
  final bool repackUncompressed;
}

class _PruneDialog extends StatefulWidget {
  const _PruneDialog();

  @override
  State<_PruneDialog> createState() => _PruneDialogState();
}

class _PruneDialogState extends State<_PruneDialog> {
  double _unusedPercent = 5;
  bool _dryRun = false;
  bool _repackCacheableOnly = false;
  bool _repackUncompressed = false;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Prune Repository'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Removes unused data and repacks packs that waste space. '
              'This does not remove versions.',
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<double>(
              initialValue: _unusedPercent,
              decoration: const InputDecoration(
                labelText: 'Maximum unused space',
              ),
              items: const [
                DropdownMenuItem(value: 0, child: Text('0%')),
                DropdownMenuItem(value: 5, child: Text('5% (default)')),
                DropdownMenuItem(value: 10, child: Text('10%')),
                DropdownMenuItem(value: 20, child: Text('20%')),
                DropdownMenuItem(value: 50, child: Text('50%')),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _unusedPercent = value);
              },
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('Dry run'),
              subtitle: const Text(
                'Show what would be repacked, remove nothing.',
              ),
              value: _dryRun,
              onChanged: (value) => setState(() => _dryRun = value),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('Repack cacheable packs only'),
              value: _repackCacheableOnly,
              onChanged: (value) => setState(() {
                _repackCacheableOnly = value;
                if (value) _repackUncompressed = false;
              }),
            ),
            SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('Repack uncompressed packs'),
              value: _repackUncompressed,
              onChanged: (value) => setState(() {
                _repackUncompressed = value;
                if (value) _repackCacheableOnly = false;
              }),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            Navigator.pop(
              context,
              _PruneSettings(
                unusedPercent: _unusedPercent,
                dryRun: _dryRun,
                repackCacheableOnly: _repackCacheableOnly,
                repackUncompressed: _repackUncompressed,
              ),
            );
          },
          child: Text(_dryRun ? 'Preview prune' : 'Prune'),
        ),
      ],
    );
  }
}

class _QuietRowAction extends StatelessWidget {
  const _QuietRowAction({
    required this.label,
    required this.semanticsLabel,
    required this.onTap,
  });

  final String label;
  final String semanticsLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semanticsLabel,
      excludeSemantics: true,
      onTap: onTap,
      child: QuietLink(label: label, onTap: onTap),
    );
  }
}

class _QuietDangerRow extends StatelessWidget {
  const _QuietDangerRow({required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const EdgeInsets.symmetric(vertical: 16),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: context.quietHair)),
          ),
          child: Text(
            label,
            style: context.quietTitle.copyWith(
              color: Theme.of(context).colorScheme.error,
            ),
          ),
        ),
      ),
    );
  }
}

class _HairlineNotice extends StatelessWidget {
  const _HairlineNotice({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: context.quietHair),
          bottom: BorderSide(color: context.quietHair),
        ),
      ),
      child: Text(message, style: context.quietBodySm),
    );
  }
}

class _DialogChoiceRow extends StatelessWidget {
  const _DialogChoiceRow({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: context.quietHair)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: context.quietBody.copyWith(color: context.quietInk),
                ),
              ),
              if (selected) ...[
                const SizedBox(width: 12),
                Icon(Icons.check_rounded, size: 16, color: context.quietInk),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
