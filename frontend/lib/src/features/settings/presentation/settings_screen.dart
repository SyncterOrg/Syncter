import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/notifications/local_notification_service.dart';
import '../../../core/theme/appearance_settings.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../auth/application/auth_controller.dart';
import '../../connections/presentation/connect_screen.dart';
import '../../auth/data/sync_client_service.dart';
import '../../account/presentation/vault_security_screen.dart';
import '../../auth/presentation/login_screen.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../sync/data/mirrored_repository_sync_service.dart';
import '../../sync/data/synced_settings_sync_service.dart';
import '../../recovery/presentation/cloud_recovery_screen.dart';
import '../../sync/presentation/sync_conflicts_screen.dart';
import '../data/backup_defaults_service.dart';
import '../data/sync_preferences_service.dart';
import 'repository_settings_screen.dart';
import 'security_screen.dart';

/// Shown in About. Keep in sync with the `version` in `pubspec.yaml`.
const _appVersion = '1.0.0';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key, this.rootTab = false});

  final bool rootTab;

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool _showHowItWorks = false;
  bool _showPrivacy = false;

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
      final changeCount =
          settingsResult.pushedCount +
          settingsResult.pulledCount +
          result.importedCount +
          result.updatedCount;
      final String message;
      if (skipped) {
        message = 'Sign in to the sync service before running sync.';
      } else if (totalConflicts > 0) {
        message =
            'Sync complete. $changeCount ${_plural(changeCount, 'change')} '
            'applied; $totalConflicts ${_plural(totalConflicts, 'conflict')} '
            'to review.';
      } else if (changeCount == 0) {
        message = 'Sync complete. Everything is up to date.';
      } else {
        message =
            'Sync complete. $changeCount '
            '${_plural(changeCount, 'change')} applied.';
      }
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } catch (error) {
      if (!context.mounted) {
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            uiErrorMessage(
              error,
              fallback: 'Sync could not finish. Please try again.',
            ),
          ),
        ),
      );
    }
  }

  /// Asks once (the OS only prompts the first time); on iOS also opens the
  /// app's page in Settings, where a past "Don't Allow" can be changed.
  Future<void> _openNotificationSettings(
    LocalNotificationService notifications,
  ) async {
    await notifications.requestPermission();
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      await launchUrl(Uri.parse('app-settings:'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final userAsync = ref.watch(authControllerProvider);
    final user = userAsync.value;
    final appearanceAsync = ref.watch(appearanceSettingsControllerProvider);
    final appearance =
        appearanceAsync.asData?.value ?? AppearanceSettings.defaults;
    final serverUrlAsync = ref.watch(syncServerUrlProvider);
    final defaultsAsync = ref.watch(globalBackupDefaultsProvider);
    final repositoriesAsync = ref.watch(repositoriesProvider);
    final selectedRepositoryId = ref.watch(selectedRepositoryIdProvider);
    final compression = normalizeBackupCompression(
      defaultsAsync.asData?.value.compression,
    );
    final hasAccount = user != null;
    final notifications = ref.read(localNotificationServiceProvider);

    return QuietPage(
      maxWidth: 720,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          QuietHeader(
            title: 'Settings',
            onBack: widget.rootTab
                ? null
                : () => Navigator.of(context).maybePop(),
          ),
          const SizedBox(height: 44),
          if (!widget.rootTab) ...[
            const QuietSectionLabel('Backup & storage'),
            ..._buildRepositoryRows(
              context,
              repositoriesAsync,
              selectedRepositoryId,
            ),
            const SizedBox(height: 40),
          ],
          const QuietSectionLabel('Password & recovery'),
          _SettingsRow(
            title: 'Syncter password',
            subtitle: 'Change it, get a recovery code, or lock now',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const VaultSecurityScreen(),
              ),
            ),
          ),
          _SettingsRow(
            title: 'Cloud Recovery',
            subtitle: 'Optional provider-assisted recovery',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const CloudRecoveryScreen(),
              ),
            ),
          ),
          const SizedBox(height: 40),
          const QuietSectionLabel('Sync across devices'),
          ..._buildAccountRows(context, user?.email, serverUrlAsync),
          // Sync timing only matters once signed in.
          if (hasAccount) ...[
            const SizedBox(height: 40),
            const QuietSectionLabel('When Syncter syncs'),
            ..._buildSyncRows(context, hasAccount: hasAccount),
          ],
          const SizedBox(height: 40),
          const QuietSectionLabel('Appearance'),
          ..._buildThemeRows(context, appearance),
          if (notifications.isSupported) ...[
            const SizedBox(height: 40),
            const QuietSectionLabel('Notifications'),
            _SettingsRow(
              title: 'Backup notifications',
              subtitle: defaultTargetPlatform == TargetPlatform.iOS
                  ? 'Progress and results. Turn them on or off in iOS Settings.'
                  : 'Progress and results while backups run.',
              onTap: () => _openNotificationSettings(notifications),
            ),
          ],
          const SizedBox(height: 40),
          const QuietSectionLabel('Advanced'),
          _SettingsRow(
            title: 'Default backup compression',
            subtitle: '${backupCompressionLabel(compression)} for new backups.',
            onTap: () => _showGlobalCompressionDialog(context, ref),
          ),
          ..._buildBrowseCacheRows(context, defaultsAsync),
          const SizedBox(height: 40),
          const QuietSectionLabel('About & help'),
          _SettingsRow(
            title: 'Syncter',
            subtitle: 'Version $_appVersion',
            trailingChevron: false,
          ),
          _SettingsRow(
            title: 'How Syncter works',
            trailing: _showHowItWorks
                ? QuietGlyph(
                    'chevron-down',
                    size: 15,
                    color: context.quietFaint,
                  )
                : null,
            onTap: () => setState(() => _showHowItWorks = !_showHowItWorks),
          ),
          if (_showHowItWorks) _buildHowItWorks(context),
          _SettingsRow(
            title: 'Privacy',
            trailing: _showPrivacy
                ? QuietGlyph(
                    'chevron-down',
                    size: 15,
                    color: context.quietFaint,
                  )
                : null,
            onTap: () => setState(() => _showPrivacy = !_showPrivacy),
          ),
          if (_showPrivacy) _buildPrivacy(context),
          if (hasAccount) ...[
            const SizedBox(height: 40),
            const QuietSectionLabel('Session'),
            _QuietDangerRow(label: 'Sign out', onTap: () => _signOut(context)),
          ],
          const SizedBox(height: 48),
        ],
      ),
    );
  }

  List<Widget> _buildRepositoryRows(
    BuildContext context,
    AsyncValue<List<RepositoryConfig>> repositoriesAsync,
    String? selectedRepositoryId,
  ) {
    return repositoriesAsync.when(
      data: (repositories) {
        if (repositories.isEmpty) {
          return [
            QuietEmptyState(
              title: 'No backups yet',
              body: 'Create your first backup to protect your files.',
              action: QuietLink(
                label: 'New backup',
                onTap: () async {
                  // Account and setup flows cover the shell, so they push
                  // above it rather than inside the Settings tab.
                  await Navigator.of(context, rootNavigator: true).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const ConnectScreen(),
                    ),
                  );
                  if (!mounted) return;
                  ref.invalidate(repositoriesProvider);
                },
              ),
            ),
          ];
        }
        return [
          for (final repository in repositories)
            _SettingsRow(
              title: repository.name,
              subtitle: selectedRepositoryId == repository.id
                  ? 'Active · ${repository.path}'
                  : repository.path,
              leading: RoleIcon(_repositoryRole(repository), size: 20),
              onTap: () => _openRepositorySettings(context, ref, repository),
            ),
        ];
      },
      loading: () => const [_QuietLoading(label: 'Loading backups')],
      error: (error, _) => [
        _QuietInlineError(
          message: uiErrorMessage(
            error,
            fallback:
                'Your backup locations could not be loaded. '
                'Please try again.',
          ),
          onRetry: () => ref.invalidate(repositoriesProvider),
        ),
      ],
    );
  }

  List<Widget> _buildBrowseCacheRows(
    BuildContext context,
    AsyncValue<GlobalBackupDefaults> defaultsAsync,
  ) {
    return defaultsAsync.when(
      data: (defaults) => [
        _SettingsRow(
          title: 'Browse cache',
          subtitle:
              'Up to ${defaults.browseCacheMemoryCapMB} MB kept in memory.',
          onTap: () => _showMemoryCapDialog(
            context,
            ref,
            defaults.browseCacheMemoryCapMB,
          ),
        ),
      ],
      loading: () => const [
        _QuietLoading(label: 'Loading browse cache settings'),
      ],
      error: (error, _) => [
        _QuietInlineError(
          message: uiErrorMessage(
            error,
            fallback:
                'The browse cache setting could not be loaded. '
                'Please try again.',
          ),
          onRetry: () => ref.invalidate(globalBackupDefaultsProvider),
        ),
      ],
    );
  }

  List<Widget> _buildThemeRows(
    BuildContext context,
    AppearanceSettings appearance,
  ) {
    return [
      for (final mode in ThemeMode.values)
        _SettingsRow(
          selected: appearance.themeMode == mode,
          title: _themeModeLabel(mode),
          trailingChevron: false,
          trailing: appearance.themeMode == mode
              ? QuietIcon('check', size: 16, color: context.quietInk)
              : null,
          onTap: () => ref
              .read(appearanceSettingsControllerProvider.notifier)
              .updateThemeMode(mode),
        ),
    ];
  }

  List<Widget> _buildAccountRows(
    BuildContext context,
    String? email,
    AsyncValue<String> serverUrlAsync,
  ) {
    if (email == null) {
      return [
        _SettingsRow(
          title: 'Sign in to sync',
          subtitle:
              'Optional. Keeps settings and backup locations the same on '
              'all your devices. Separate from your Syncter password.',
          onTap: () {
            // Signing in is a full-screen flow; keep it above the tab bar.
            Navigator.of(context, rootNavigator: true).push(
              MaterialPageRoute(builder: (context) => const LoginScreen()),
            );
          },
        ),
      ];
    }

    return [
      _SettingsRow(title: email, trailingChevron: false),
      _SettingsRow(
        title: 'Sync server',
        subtitle: switch (serverUrlAsync) {
          AsyncData(:final value) => value,
          AsyncError() => 'Sync server is unavailable.',
          _ => 'Loading sync server…',
        },
        trailingChevron: false,
        trailing: Semantics(
          button: true,
          label: 'Edit sync server address',
          excludeSemantics: true,
          onTap: () => _showSyncServerDialog(context, ref),
          child: QuietLink(
            label: 'Edit',
            onTap: () => _showSyncServerDialog(context, ref),
          ),
        ),
      ),
      _SettingsRow(
        title: 'Account security',
        subtitle: 'Two-factor authentication and email verification',
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const SecurityScreen())),
      ),
    ];
  }

  List<Widget> _buildSyncRows(
    BuildContext context, {
    required bool hasAccount,
  }) {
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

        return [
          _QuietToggleRow(
            title: 'Sync on app launch',
            value: settings.syncOnLaunch,
            onChanged: (value) =>
                update((current) => current.copyWith(syncOnLaunch: value)),
          ),
          _QuietToggleRow(
            title: 'Sync when you return to Syncter',
            value: settings.syncOnResume,
            onChanged: (value) =>
                update((current) => current.copyWith(syncOnResume: value)),
          ),
          _QuietToggleRow(
            title: 'Sync after backup completes',
            value: settings.syncAfterBackup,
            onChanged: (value) =>
                update((current) => current.copyWith(syncAfterBackup: value)),
          ),
          _QuietToggleRow(
            title: 'Sync after storage changes',
            value: settings.syncOnConfigurationChange,
            onChanged: (value) => update(
              (current) => current.copyWith(syncOnConfigurationChange: value),
            ),
          ),
          _QuietToggleRow(
            title: 'Sync on a schedule',
            value: settings.periodicSyncEnabled,
            onChanged: (value) => update(
              (current) => current.copyWith(periodicSyncEnabled: value),
            ),
          ),
          if (settings.periodicSyncEnabled)
            _SettingsRow(
              title: 'Sync interval',
              trailingChevron: false,
              trailing: Semantics(
                label: 'Sync interval',
                child: DropdownButtonHideUnderline(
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
            ),
          _QuietToggleRow(
            title: 'Review changes before applying',
            description: 'Ask before overwriting a newer version.',
            value: settings.requireConflictReview,
            onChanged: (value) => update(
              (current) => current.copyWith(requireConflictReview: value),
            ),
          ),
          _SettingsRow(
            title: 'Sync now',
            subtitle: hasAccount ? null : 'Sign in first.',
            onTap: hasAccount ? () => _runMirroredSync(context) : null,
          ),
          _SettingsRow(
            title: 'Review sync conflicts',
            subtitle: switch (conflictCountAsync) {
              AsyncData(:final value) when value > 0 =>
                '$value ${_plural(value, 'conflict')} to review.',
              AsyncData() => 'No conflicts to review.',
              AsyncError() => "Sync conflicts couldn't be checked.",
              _ => 'Checking for sync conflicts…',
            },
            onTap: () {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const SyncConflictsScreen()),
              );
            },
          ),
        ];
      },
      loading: () => const [_QuietLoading(label: 'Loading sync settings')],
      error: (error, _) => [
        _QuietInlineError(
          message: uiErrorMessage(
            error,
            fallback:
                'Your sync settings could not be loaded. Please try again.',
          ),
          onRetry: () => ref.invalidate(syncPreferencesControllerProvider),
        ),
      ],
    );
  }

  Widget _buildHowItWorks(BuildContext context) {
    const entries = [
      ('Backup', 'A copy of your files saved at a specific time.'),
      (
        'Backup location',
        'Where your backups are stored. It can be a folder on this device '
            'or storage you connect, such as Google Drive.',
      ),
      (
        'Version',
        'A saved version of your files at a specific time. Choose one when '
            'you recover.',
      ),
      ('Recover', 'Copy files from a version back to this device.'),
      ('Encryption', 'Your files are encrypted before they are uploaded.'),
    ];

    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final entry in entries) ...[
            Text(entry.$1, style: context.quietTitleSm),
            const SizedBox(height: 3),
            Text(entry.$2, style: context.quietBodySm),
            const SizedBox(height: 14),
          ],
        ],
      ),
    );
  }

  Widget _buildPrivacy(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Text(
        'Your backups go only to the backup location you choose. '
        "Syncter's sync service handles sign-in and mirrors the settings and "
        'backup location details you choose to sync between your devices. '
        'It does not run backups or store your backed-up files.',
        style: context.quietBodySm,
      ),
    );
  }

  Future<void> _signOut(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          scrollable: true,
          title: const Text('Sign out?'),
          content: Text(
            'Backups on this device keep working. Settings stop syncing until '
            'you sign in again.',
            style: context.quietBodySm,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Sign out'),
            ),
          ],
        );
      },
    );
    if (!context.mounted) return;
    if (confirmed != true) return;
    await ref.read(authControllerProvider.notifier).logout();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Signed out')));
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

  String _compressionDescription(String compression) {
    switch (normalizeBackupCompression(compression)) {
      case kBackupCompressionOff:
        return 'No compression. Backups may be larger but faster to create.';
      case kBackupCompressionFastest:
        return 'Fastest backups with larger files.';
      case kBackupCompressionBetter:
        return 'A balance between backup size and speed.';
      case kBackupCompressionMax:
        return 'Smallest backups, but slower to create.';
      case kBackupCompressionAuto:
        return 'Chooses a level automatically.';
    }

    return 'Chooses a level automatically.';
  }

  Future<void> _showSyncServerDialog(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final String currentUrl;
    try {
      currentUrl = await ref.read(syncClientServiceProvider).getServerUrl();
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            uiErrorMessage(
              error,
              fallback:
                  'Could not load the sync server address. Please try again.',
            ),
          ),
        ),
      );
      return;
    }
    if (!context.mounted) return;

    final controller = TextEditingController(text: currentUrl);
    await showDialog(
      context: context,
      builder: (context) {
        final navigator = Navigator.of(context);
        final messenger = ScaffoldMessenger.of(context);

        return AlertDialog(
          scrollable: true,
          title: const Text('Sync server address'),
          content: TextField(
            controller: controller,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.done,
            decoration: const InputDecoration(
              labelText: 'Sync server address',
              hintText: 'https://example.com',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => navigator.pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                try {
                  await ref
                      .read(syncClientServiceProvider)
                      .setServerUrl(controller.text);
                } catch (error) {
                  if (!context.mounted) return;
                  messenger.showSnackBar(
                    SnackBar(
                      content: Text(
                        uiErrorMessage(
                          error,
                          fallback:
                              'Could not save the sync server address. '
                              'Please try again.',
                        ),
                      ),
                    ),
                  );
                  return;
                }
                if (!context.mounted) return;
                ref.invalidate(syncServerUrlProvider);
                navigator.pop();
                messenger.showSnackBar(
                  const SnackBar(content: Text('Sync server address updated')),
                );
              },
              child: const Text('Save'),
            ),
          ],
        );
      },
    );
    controller.dispose();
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
              scrollable: true,
              title: const Text('Default backup compression'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final mode in backupCompressionModes)
                    _DialogChoiceRow(
                      label: backupCompressionLabel(mode),
                      selected: selected == mode,
                      onTap: () {
                        setDialogState(() => selected = mode);
                      },
                    ),
                  const SizedBox(height: 14),
                  Text(
                    _compressionDescription(selected),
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
        return AlertDialog(
          scrollable: true,
          title: const Text('Browse cache'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Syncter can keep recently viewed folders in memory so repeat '
                'browsing is faster. Higher limits use more memory but reduce '
                'loading.',
                style: context.quietBodySm,
              ),
              const SizedBox(height: 16),
              TextField(
                controller: controller,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                decoration: const InputDecoration(
                  labelText: 'Memory limit',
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
                  if (dialogContext.mounted) {
                    ref.invalidate(globalBackupDefaultsProvider);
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

QuietRole _repositoryRole(RepositoryConfig repository) {
  switch (repository.type) {
    case 'local':
      return QuietRole.device;
    case 'sftp':
      return QuietRole.sftp;
    case 'smb':
      return QuietRole.smb;
    case 'webdav':
      return QuietRole.webdav;
    default:
      return QuietRole.cloud;
  }
}

class _QuietToggleRow extends StatelessWidget {
  const _QuietToggleRow({
    required this.title,
    this.description,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String? description;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final label = description == null ? title : '$title. $description';
    return Semantics(
      container: true,
      excludeSemantics: true,
      label: label,
      toggled: value,
      onTap: () => onChanged(!value),
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: context.quietHair)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: context.quietTitle),
                  if (description != null) ...[
                    const SizedBox(height: 4),
                    Text(description!, style: context.quietBodySm),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            Switch(value: value, onChanged: onChanged),
          ],
        ),
      ),
    );
  }
}

class _QuietDangerRow extends StatelessWidget {
  const _QuietDangerRow({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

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

class _QuietInlineError extends StatelessWidget {
  const _QuietInlineError({required this.message, this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      container: true,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: context.quietHair)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                message,
                style: context.quietBodySm.copyWith(
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ),
            if (onRetry != null) ...[
              const SizedBox(width: 12),
              QuietLink(label: 'Try again', onTap: onRetry),
            ],
          ],
        ),
      ),
    );
  }
}

class _QuietLoading extends StatelessWidget {
  const _QuietLoading({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Center(
        child: SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            semanticsLabel: label,
          ),
        ),
      ),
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
                QuietIcon('check', size: 16, color: context.quietInk),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

String _plural(int count, String singular) {
  return count == 1 ? singular : '${singular}s';
}

class _SettingsRow extends StatelessWidget {
  const _SettingsRow({
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.onTap,
    this.trailingChevron = true,
    this.selected,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool trailingChevron;
  final bool? selected;

  @override
  Widget build(BuildContext context) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(
        children: [
          if (leading != null) ...[
            SizedBox(width: 26, child: Center(child: leading)),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: context.quietDisplay.copyWith(
                    fontSize: 19,
                    fontWeight: FontWeight.w400,
                    letterSpacing: -0.3,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 3),
                  Text(subtitle!, style: context.quietBodySm),
                ],
              ],
            ),
          ),
          if (trailing != null)
            trailing!
          else if (trailingChevron && onTap != null)
            QuietGlyph('chevron-right', size: 15, color: context.quietFaint),
        ],
      ),
    );
    if (onTap == null) return row;
    return quietTappable(onTap: onTap, selected: selected, child: row);
  }
}
