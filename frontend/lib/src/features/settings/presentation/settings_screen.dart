import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/appearance_settings.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../auth/application/auth_controller.dart';
import '../../auth/data/sync_client_service.dart';
import '../../auth/presentation/login_screen.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../data/backup_defaults_service.dart';
import '../data/sync_preferences_service.dart';
import '../../sync/data/mirrored_repository_sync_service.dart';
import '../../sync/data/synced_settings_sync_service.dart';
import '../../sync/presentation/sync_conflicts_screen.dart';
import 'repository_settings_screen.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  Future<void> _runMirroredSync(BuildContext context) async {
    try {
      final settingsResult = await ref
          .read(syncedSettingsSyncServiceProvider)
          .syncDocuments(requireConflictReview: true);
      final service = ref.read(mirroredRepositorySyncServiceProvider);
      await service.pushLocalRepositories();
      final result = await service.syncFromServer(requireConflictReview: true);
      ref.invalidate(mirroredRepositoryConflictsProvider);
      ref.invalidate(mirroredRepositoryConflictCountProvider);
      ref.invalidate(syncedSettingsConflictsProvider);
      ref.invalidate(syncedSettingsConflictCountProvider);
      ref.invalidate(totalSyncConflictCountProvider);
      ref.invalidate(syncPreferencesControllerProvider);
      ref.invalidate(appearanceSettingsControllerProvider);
      ref.invalidate(globalBackupDefaultsProvider);
      ref.invalidate(repositoriesProvider);

      if (!context.mounted) {
        return;
      }

      final skipped = result.skipped && settingsResult.skipped;
      final totalConflicts =
          result.conflictCount + settingsResult.conflictCount;
      final message = skipped
          ? 'Log in to the sync backend before running sync.'
          : 'Sync complete: ${settingsResult.pushedCount} settings pushed, ${settingsResult.pulledCount} settings applied, ${result.importedCount} repositories imported, ${result.updatedCount} repositories updated, $totalConflicts conflicts.';
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } catch (error) {
      if (!context.mounted) {
        return;
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(uiErrorMessage(error))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final userAsync = ref.watch(authControllerProvider);
    final user = userAsync.value;
    final theme = Theme.of(context);
    final appearanceAsync = ref.watch(appearanceSettingsControllerProvider);
    final appearance =
        appearanceAsync.asData?.value ?? AppearanceSettings.defaults;
    final selectedPreset = AppThemeCatalog.resolve(appearance.presetId);
    final appTheme = context.appTheme;
    final colorScheme = theme.colorScheme;
    final serverUrlAsync = ref.watch(syncServerUrlProvider);
    final defaultsAsync = ref.watch(globalBackupDefaultsProvider);
    final repositoriesAsync = ref.watch(repositoriesProvider);
    final selectedRepositoryId = ref.watch(selectedRepositoryIdProvider);
    final compression = normalizeBackupCompression(
      defaultsAsync.asData?.value.compression,
    );

    return Scaffold(
      appBar: AppBar(title: const Text('Global Settings')),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 840),
          child: ListView(
            padding: const EdgeInsets.symmetric(vertical: 8),
            children: [
              // ─── Account Section ───
              _buildSectionHeader(context, 'Account', Icons.person_outline),

              if (user == null)
                Card(
                  margin: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 4,
                  ),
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
                          builder: (context) => const LoginScreen(),
                        ),
                      );
                    },
                  ),
                )
              else ...[
                Card(
                  margin: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 4,
                  ),
                  child: Column(
                    children: [
                      ListTile(
                        leading: CircleAvatar(
                          backgroundColor: colorScheme.primaryContainer,
                          child: Text(
                            user.email[0].toUpperCase(),
                            style: TextStyle(
                              color: colorScheme.primary,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        title: Text(user.email),
                        subtitle: const Text('Logged in'),
                        trailing: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: appTheme.successSurface,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.check_circle,
                                color: appTheme.success,
                                size: 14,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                'Connected',
                                style: TextStyle(
                                  color: appTheme.success,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const Divider(height: 1),
                      ListTile(
                        leading: const Icon(Icons.sync),
                        title: const Text('Sync Server'),
                        subtitle: Text(switch (serverUrlAsync) {
                          AsyncData(:final value) => value,
                          AsyncError() => 'Sync server unavailable',
                          _ => 'Loading sync server…',
                        }),
                        trailing: IconButton(
                          tooltip: 'Edit sync server',
                          icon: const Icon(Icons.edit_outlined),
                          onPressed: () => _showSyncServerDialog(context, ref),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              const SizedBox(height: 16),

              _buildSectionHeader(context, 'Sync', Icons.sync_rounded),
              _buildSyncSettingsCard(context, ref, user != null),

              const SizedBox(height: 16),

              _buildSectionHeader(
                context,
                'Appearance',
                Icons.palette_outlined,
              ),
              _buildAppearanceCard(context, ref, appearance, selectedPreset),

              const SizedBox(height: 16),

              // ─── Repositories ───
              _buildSectionHeader(
                context,
                'Repositories',
                Icons.folder_outlined,
              ),

              Card(
                margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Column(
                  children: [
                    ListTile(
                      leading: Icon(
                        Icons.tune_rounded,
                        color: colorScheme.primary,
                      ),
                      title: const Text('Global repository preferences'),
                      subtitle: const Text(
                        'Choose an active repository and open per-repository settings.',
                      ),
                    ),
                    ListTile(
                      leading: const Icon(Icons.compress_rounded),
                      title: const Text('Default backup compression'),
                      subtitle: Text(
                        '${backupCompressionLabel(compression)} for new backup runs unless a repository override is set.',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => _showGlobalCompressionDialog(context, ref),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 8),

              _buildRepositoryList(
                context,
                ref,
                repositoriesAsync,
                selectedRepositoryId,
              ),

              const SizedBox(height: 16),

              _buildSectionHeader(
                context,
                'Snapshot Browsing',
                Icons.folder_copy_rounded,
              ),
              defaultsAsync.when(
                data: (defaults) => Card(
                  margin: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 4,
                  ),
                  child: Column(
                    children: [
                      ListTile(
                        leading: const Icon(Icons.memory_rounded),
                        title: const Text('Browse Cache Memory'),
                        subtitle: Text(
                          '${defaults.browseCacheMemoryCapMB} MB memory cap for rclone directory listing cache.',
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded),
                        onTap: () => _showMemoryCapDialog(
                          context,
                          ref,
                          defaults.browseCacheMemoryCapMB,
                        ),
                      ),
                    ],
                  ),
                ),
                loading: () => const Center(
                  child: Padding(
                    padding: EdgeInsets.all(16.0),
                    child: CircularProgressIndicator(),
                  ),
                ),
                error: (e, stack) =>
                    ListTile(title: Text('Error loading cloud settings: $e')),
              ),

              const SizedBox(height: 16),

              // ─── Session ───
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
                    icon: Icon(Icons.logout, color: colorScheme.error),
                    label: Text(
                      'Logout',
                      style: TextStyle(color: appTheme.danger),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: appTheme.danger),
                      foregroundColor: appTheme.danger,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAppearanceCard(
    BuildContext context,
    WidgetRef ref,
    AppearanceSettings appearance,
    AppThemePreset selectedPreset,
  ) {
    final appTheme = context.appTheme;
    final colorScheme = Theme.of(context).colorScheme;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: colorScheme.surfaceContainer,
                  borderRadius: BorderRadius.circular(
                    appTheme.iconContainerRadius,
                  ),
                ),
                child: Icon(
                  Icons.auto_awesome_rounded,
                  color: colorScheme.onPrimaryContainer,
                ),
              ),
              title: Text(selectedPreset.label),
              subtitle: Text(
                '${selectedPreset.description}\n'
                'Fonts: ${selectedPreset.typography.displayFontFamily} / '
                '${selectedPreset.typography.bodyFontFamily} / '
                '${selectedPreset.typography.codeFontFamily}',
              ),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: AppThemeCatalog.presets
                  .map(
                    (preset) => ChoiceChip(
                      label: Text(preset.label),
                      selected: appearance.presetId == preset.id,
                      onSelected: (_) => ref
                          .read(appearanceSettingsControllerProvider.notifier)
                          .updatePreset(preset.id),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 16),
            Text(
              'Theme mode',
              style: Theme.of(
                context,
              ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: ThemeMode.values
                  .map(
                    (mode) => ChoiceChip(
                      label: Text(_themeModeLabel(mode)),
                      selected: appearance.themeMode == mode,
                      onSelected: (_) => ref
                          .read(appearanceSettingsControllerProvider.notifier)
                          .updateThemeMode(mode),
                    ),
                  )
                  .toList(),
            ),
          ],
        ),
      ),
    );
  }

  String _themeModeLabel(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.system:
        return 'System';
      case ThemeMode.light:
        return 'Light';
      case ThemeMode.dark:
        return 'Dark';
    }
  }

  Widget _buildSyncSettingsCard(
    BuildContext context,
    WidgetRef ref,
    bool hasAccount,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    final syncPreferencesAsync = ref.watch(syncPreferencesControllerProvider);
    final conflictCountAsync = ref.watch(totalSyncConflictCountProvider);

    return syncPreferencesAsync.when(
      data: (settings) {
        final notifier = ref.read(syncPreferencesControllerProvider.notifier);

        Future<void> update(
          SyncPreferences Function(SyncPreferences current) transform,
        ) {
          return notifier.updateWith(transform);
        }

        return Card(
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Column(
            children: [
              ListTile(
                leading: CircleAvatar(
                  backgroundColor: colorScheme.primaryContainer,
                  child: Icon(
                    hasAccount
                        ? Icons.sync_rounded
                        : Icons.sync_disabled_rounded,
                    color: colorScheme.primary,
                  ),
                ),
                title: const Text('Sync timing and conflict policy'),
                subtitle: Text(
                  hasAccount
                      ? 'Choose when settings, metadata, and encrypted credential state should sync with the backend.'
                      : 'These preferences are stored locally now and will apply once a sync account is connected.',
                ),
              ),
              const Divider(height: 1),
              SwitchListTile(
                value: settings.syncOnLaunch,
                onChanged: (value) =>
                    update((current) => current.copyWith(syncOnLaunch: value)),
                title: const Text('Sync on app launch'),
                subtitle: const Text('Run a sync pass when the app starts.'),
              ),
              const Divider(height: 1),
              SwitchListTile(
                value: settings.syncOnResume,
                onChanged: (value) =>
                    update((current) => current.copyWith(syncOnResume: value)),
                title: const Text('Sync when returning to foreground'),
                subtitle: const Text(
                  'Refresh state after the app becomes active again.',
                ),
              ),
              const Divider(height: 1),
              SwitchListTile(
                value: settings.syncAfterBackup,
                onChanged: (value) => update(
                  (current) => current.copyWith(syncAfterBackup: value),
                ),
                title: const Text('Sync after backup completes'),
                subtitle: const Text(
                  'Push snapshot and repository metadata right after a successful backup.',
                ),
              ),
              const Divider(height: 1),
              SwitchListTile(
                value: settings.syncOnConfigurationChange,
                onChanged: (value) => update(
                  (current) =>
                      current.copyWith(syncOnConfigurationChange: value),
                ),
                title: const Text('Sync after repository or OAuth changes'),
                subtitle: const Text(
                  'Apply configuration edits to other devices sooner.',
                ),
              ),
              const Divider(height: 1),
              SwitchListTile(
                value: settings.periodicSyncEnabled,
                onChanged: (value) => update(
                  (current) => current.copyWith(periodicSyncEnabled: value),
                ),
                title: const Text('Enable periodic sync'),
                subtitle: const Text(
                  'Keep devices converging even when no manual action occurs.',
                ),
              ),
              if (settings.periodicSyncEnabled) ...[
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.timer_outlined),
                  title: const Text('Periodic interval'),
                  subtitle: Text(
                    'Run every ${syncIntervalLabel(settings.periodicIntervalMinutes)}',
                  ),
                  trailing: DropdownButtonHideUnderline(
                    child: DropdownButton<int>(
                      value: settings.periodicIntervalMinutes,
                      items: syncIntervalOptions
                          .map(
                            (minutes) => DropdownMenuItem<int>(
                              value: minutes,
                              child: Text(syncIntervalLabel(minutes)),
                            ),
                          )
                          .toList(),
                      onChanged: (value) {
                        if (value == null) return;
                        update(
                          (current) =>
                              current.copyWith(periodicIntervalMinutes: value),
                        );
                      },
                    ),
                  ),
                ),
              ],
              const Divider(height: 1),
              SwitchListTile(
                value: settings.requireConflictReview,
                onChanged: (value) => update(
                  (current) => current.copyWith(requireConflictReview: value),
                ),
                title: const Text('Require conflict review before applying'),
                subtitle: const Text(
                  'Keep future conflict-resolution flows backup-wise and explicit.',
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: Icon(
                  Icons.sync_alt_rounded,
                  color: hasAccount ? colorScheme.primary : colorScheme.outline,
                ),
                title: const Text('Sync mirrored repositories now'),
                subtitle: Text(
                  hasAccount
                      ? 'Sync appearance, app preferences, and mirrored repositories with conflict detection.'
                      : 'Connect an account first to run synced settings and repository sync.',
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: hasAccount ? () => _runMirroredSync(context) : null,
              ),
              const Divider(height: 1),
              ListTile(
                leading: Icon(
                  Icons.rule_folder_rounded,
                  color: conflictCountAsync.asData?.value == 0
                      ? colorScheme.outline
                      : colorScheme.primary,
                ),
                title: const Text('Conflict center'),
                subtitle: Text(switch (conflictCountAsync) {
                  AsyncData(:final value) when value > 0 =>
                    '$value sync conflicts need review.',
                  AsyncData() => 'No sync conflicts are waiting.',
                  AsyncError(:final error) => '$error',
                  _ => 'Loading sync conflicts...',
                }),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const SyncConflictsScreen(),
                    ),
                  );
                },
              ),
            ],
          ),
        );
      },
      loading: () => const Card(
        margin: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: Padding(
          padding: EdgeInsets.all(20),
          child: Center(child: CircularProgressIndicator()),
        ),
      ),
      error: (error, _) => Card(
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        child: ListTile(
          leading: const Icon(Icons.error_outline_rounded),
          title: const Text('Sync preferences unavailable'),
          subtitle: Text('$error'),
        ),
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

  Widget _buildRepositoryList(
    BuildContext context,
    WidgetRef ref,
    AsyncValue<List<RepositoryConfig>> repositoriesAsync,
    String? selectedRepositoryId,
  ) {
    return repositoriesAsync.when(
      data: (repos) {
        if (repos.isEmpty) return const SizedBox.shrink();
        return Card(
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Column(
            children: repos.map((repo) {
              final isSelected = selectedRepositoryId == repo.id;
              return ListTile(
                leading: Icon(
                  repo.type == 'local'
                      ? Icons.folder_outlined
                      : Icons.cloud_outlined,
                ),
                title: Text(repo.name),
                subtitle: Text(
                  isSelected ? 'Active • ${repo.path}' : repo.path,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => _openRepositorySettings(context, ref, repo),
                trailing: IconButton(
                  tooltip: 'Open ${repo.name} settings',
                  icon: const Icon(Icons.chevron_right_rounded),
                  onPressed: () => _openRepositorySettings(context, ref, repo),
                ),
              );
            }).toList(),
          ),
        );
      },
      loading: () => const Padding(
        padding: EdgeInsets.all(20),
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (error, _) => ListTile(
        leading: const Icon(Icons.error_outline_rounded),
        title: const Text('Repositories unavailable'),
        subtitle: Text('$error'),
      ),
    );
  }

  Future<void> _showSyncServerDialog(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final currentUrl = await ref.read(syncClientServiceProvider).getServerUrl();
    if (!context.mounted) return;

    final controller = TextEditingController(text: currentUrl);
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
                  ref.invalidate(syncServerUrlProvider);
                  Navigator.pop(context);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Server URL updated')),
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

  Future<void> _openRepositorySettings(
    BuildContext context,
    WidgetRef ref,
    RepositoryConfig repository,
  ) async {
    ref.read(selectedRepositoryIdProvider.notifier).set(repository.id);
    await ref
        .read(repositoryConfigServiceProvider)
        .setSelectedRepositoryId(repository.id);
    ref.invalidate(repositoriesProvider);

    if (!context.mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RepositorySettingsScreen(repository: repository),
      ),
    );
  }

  Future<void> _showGlobalCompressionDialog(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final current = await ref
        .read(backupDefaultsServiceProvider)
        .getGlobalCompression();
    if (!context.mounted) return;

    var selected = normalizeBackupCompression(current);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Default Backup Compression'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: backupCompressionModes
                        .map(
                          (mode) => ChoiceChip(
                            label: Text(backupCompressionLabel(mode)),
                            selected: selected == mode,
                            onSelected: (_) {
                              setDialogState(() => selected = mode);
                            },
                          ),
                        )
                        .toList(),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    selected,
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
                    await ref
                        .read(backupDefaultsServiceProvider)
                        .setGlobalCompression(selected);
                    if (dialogContext.mounted) {
                      Navigator.pop(dialogContext);
                    }
                    if (mounted) {
                      ref.invalidate(globalBackupDefaultsProvider);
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

  Future<void> _showMemoryCapDialog(
    BuildContext context,
    WidgetRef ref,
    int currentCap,
  ) async {
    final controller = TextEditingController(text: currentCap.toString());
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final colorScheme = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          title: const Text('Browse Cache Memory'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Maximum memory budget for the snapshot-browser LRUs in the Go backend. '
                'Higher values keep more snapshot trees hot and make repeat navigation faster.',
                style: TextStyle(
                  fontSize: 13,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: controller,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Cache Memory (MB)',
                  border: OutlineInputBorder(),
                  suffixText: 'MB',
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
                final val = int.tryParse(controller.text);
                if (val != null && val > 0) {
                  await ref
                      .read(backupDefaultsServiceProvider)
                      .setBrowseCacheMemoryCap(val);
                  ref.invalidate(globalBackupDefaultsProvider);
                  if (dialogContext.mounted) {
                    Navigator.pop(dialogContext);
                  }
                }
              },
              child: const Text('Save'),
            ),
          ],
        );
      },
    );
  }
}
