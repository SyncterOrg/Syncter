import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/appearance_settings.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../settings/data/backup_defaults_service.dart';
import '../../settings/data/sync_preferences_service.dart';
import '../data/mirrored_repository_sync_service.dart';
import '../data/synced_settings_sync_service.dart';

class SyncConflictsScreen extends ConsumerWidget {
  const SyncConflictsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repositoryConflictsAsync = ref.watch(
      mirroredRepositoryConflictsProvider,
    );
    final settingsConflictsAsync = ref.watch(syncedSettingsConflictsProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Sync Conflicts')),
      body: repositoryConflictsAsync.when(
        data: (repositoryConflicts) => settingsConflictsAsync.when(
          data: (settingsConflicts) {
            if (repositoryConflicts.isEmpty && settingsConflicts.isEmpty) {
              return const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'No sync conflicts are waiting for review.',
                    textAlign: TextAlign.center,
                  ),
                ),
              );
            }

            final children = <Widget>[];
            if (settingsConflicts.isNotEmpty) {
              children.add(const _ConflictSectionHeader(title: 'Settings'));
              for (final conflict in settingsConflicts) {
                children.add(_SettingsConflictCard(conflict: conflict));
                children.add(const SizedBox(height: 12));
              }
            }
            if (repositoryConflicts.isNotEmpty) {
              children.add(const _ConflictSectionHeader(title: 'Repositories'));
              for (final conflict in repositoryConflicts) {
                children.add(_ConflictCard(conflict: conflict));
                children.add(const SizedBox(height: 12));
              }
            }

            if (children.isNotEmpty) {
              children.removeLast();
            }

            return ListView(
              padding: const EdgeInsets.all(16),
              children: children,
            );
          },
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, _) => Center(child: Text('$error')),
        ),
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(child: Text('$error')),
      ),
    );
  }
}

class _ConflictSectionHeader extends StatelessWidget {
  final String title;

  const _ConflictSectionHeader({required this.title});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Text(
        title,
        style: Theme.of(
          context,
        ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
      ),
    );
  }
}

class _ConflictCard extends ConsumerWidget {
  final MirroredRepositoryConflict conflict;

  const _ConflictCard({required this.conflict});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final updatedAt = conflict.updatedAt > 0
        ? DateTime.fromMillisecondsSinceEpoch(
            conflict.updatedAt * 1000,
            isUtc: true,
          ).toLocal()
        : null;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.merge_type_rounded, color: colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    conflict.serverRepository.name,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '${conflict.provider} • ${conflict.remoteName} • v${conflict.serverVersion}',
              style: TextStyle(
                color: colorScheme.onSurface.withValues(alpha: 0.7),
              ),
            ),
            if (updatedAt != null) ...[
              const SizedBox(height: 4),
              Text(
                'Synced ${updatedAt.toString()}',
                style: TextStyle(
                  color: colorScheme.onSurface.withValues(alpha: 0.6),
                  fontSize: 12,
                ),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _RepositorySummary(
                    title: 'This device',
                    repository: conflict.localRepository,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _RepositorySummary(
                    title: 'Synced version',
                    repository: conflict.serverRepository,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonal(
                  onPressed: () => _resolve(
                    context,
                    ref,
                    action: () => ref
                        .read(mirroredRepositorySyncServiceProvider)
                        .keepLocalVersion(conflict.id),
                    message:
                        'Kept the local repository version and pushed it to the sync backend.',
                  ),
                  child: const Text('Use this device'),
                ),
                FilledButton(
                  onPressed: () => _resolve(
                    context,
                    ref,
                    action: () => ref
                        .read(mirroredRepositorySyncServiceProvider)
                        .applySyncedVersion(conflict.id),
                    message: 'Applied the synced repository version locally.',
                  ),
                  child: const Text('Use synced version'),
                ),
                TextButton(
                  onPressed: () => _resolve(
                    context,
                    ref,
                    action: () => ref
                        .read(mirroredRepositorySyncServiceProvider)
                        .dismissConflict(conflict.id),
                    message: 'Conflict dismissed for now.',
                  ),
                  child: const Text('Dismiss'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _resolve(
    BuildContext context,
    WidgetRef ref, {
    required Future<void> Function() action,
    required String message,
  }) async {
    try {
      await action();
      ref.invalidate(mirroredRepositoryConflictsProvider);
      ref.invalidate(mirroredRepositoryConflictCountProvider);
      ref.invalidate(totalSyncConflictCountProvider);
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(uiErrorMessage(error))));
      }
    }
  }
}

class _SettingsConflictCard extends ConsumerWidget {
  final SyncedSettingsConflict conflict;

  const _SettingsConflictCard({required this.conflict});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final updatedAt = conflict.updatedAt > 0
        ? DateTime.fromMillisecondsSinceEpoch(
            conflict.updatedAt * 1000,
            isUtc: true,
          ).toLocal()
        : null;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.tune_rounded, color: colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    conflict.title,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '${conflict.kind} • v${conflict.serverVersion}',
              style: TextStyle(
                color: colorScheme.onSurface.withValues(alpha: 0.7),
              ),
            ),
            if (updatedAt != null) ...[
              const SizedBox(height: 4),
              Text(
                'Synced ${updatedAt.toString()}',
                style: TextStyle(
                  color: colorScheme.onSurface.withValues(alpha: 0.6),
                  fontSize: 12,
                ),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _SettingsSummary(
                    title: 'This device',
                    lines: _summarizeSettingsPayload(
                      conflict.kind,
                      conflict.localPayload,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _SettingsSummary(
                    title: 'Synced version',
                    lines: _summarizeSettingsPayload(
                      conflict.kind,
                      conflict.serverPayload,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonal(
                  onPressed: () => _resolve(
                    context,
                    ref,
                    action: () => ref
                        .read(syncedSettingsSyncServiceProvider)
                        .keepLocalVersion(conflict.id),
                    message:
                        'Kept the local settings version and pushed it to the sync backend.',
                  ),
                  child: const Text('Use this device'),
                ),
                FilledButton(
                  onPressed: () => _resolve(
                    context,
                    ref,
                    action: () => ref
                        .read(syncedSettingsSyncServiceProvider)
                        .applySyncedVersion(conflict.id),
                    message: 'Applied the synced settings version locally.',
                  ),
                  child: const Text('Use synced version'),
                ),
                TextButton(
                  onPressed: () => _resolve(
                    context,
                    ref,
                    action: () => ref
                        .read(syncedSettingsSyncServiceProvider)
                        .dismissConflict(conflict.id),
                    message: 'Settings conflict dismissed for now.',
                  ),
                  child: const Text('Dismiss'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _resolve(
    BuildContext context,
    WidgetRef ref, {
    required Future<void> Function() action,
    required String message,
  }) async {
    try {
      await action();
      ref.invalidate(syncedSettingsConflictsProvider);
      ref.invalidate(syncedSettingsConflictCountProvider);
      ref.invalidate(totalSyncConflictCountProvider);
      ref.invalidate(syncPreferencesControllerProvider);
      ref.invalidate(appearanceSettingsControllerProvider);
      ref.invalidate(globalBackupDefaultsProvider);
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(uiErrorMessage(error))));
      }
    }
  }
}

class _SettingsSummary extends StatelessWidget {
  final String title;
  final List<String> lines;

  const _SettingsSummary({required this.title, required this.lines});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: Theme.of(
              context,
            ).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          for (final line in lines) Text(line),
        ],
      ),
    );
  }
}

List<String> _summarizeSettingsPayload(
  String kind,
  Map<String, dynamic> payload,
) {
  if (kind == 'appearance_settings') {
    final presetId = (payload['presetId'] as String?)?.trim() ?? 'default';
    final themeMode = (payload['themeMode'] as String?)?.trim() ?? 'system';
    return ['Preset: $presetId', 'Theme mode: $themeMode'];
  }

  if (kind == 'sync_preferences') {
    return [
      'Launch sync: ${payload['syncOnLaunch'] == true ? 'On' : 'Off'}',
      'Resume sync: ${payload['syncOnResume'] == true ? 'On' : 'Off'}',
      'After backup: ${payload['syncAfterBackup'] == true ? 'On' : 'Off'}',
      'Config changes: ${payload['syncOnConfigurationChange'] == true ? 'On' : 'Off'}',
      'Periodic sync: ${payload['periodicSyncEnabled'] == true ? 'On' : 'Off'}',
      'Interval: ${payload['periodicIntervalMinutes'] ?? 15} min',
      'Conflict review: ${payload['requireConflictReview'] == true ? 'On' : 'Off'}',
    ];
  }

  if (kind == 'global_backup_defaults') {
    return [
      'Compression: ${payload['compression'] ?? kBackupCompressionAuto}',
      'Browse cache memory: ${payload['browseCacheMemoryCapMB'] ?? 512} MB',
    ];
  }

  final lines = <String>[];
  final keys = payload.keys.toList()..sort();
  for (final key in keys) {
    lines.add('$key: ${payload[key]}');
  }
  return lines;
}

class _RepositorySummary extends StatelessWidget {
  final String title;
  final RepositoryConfig repository;

  const _RepositorySummary({required this.title, required this.repository});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: Theme.of(
              context,
            ).textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Text('Name: ${repository.name}'),
          Text('Path: ${repository.path}'),
          Text('Remote: ${repository.remoteName}'),
          Text('Type: ${repository.type}'),
        ],
      ),
    );
  }
}
