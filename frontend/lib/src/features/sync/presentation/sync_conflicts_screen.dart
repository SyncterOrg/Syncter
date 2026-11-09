import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/appearance_settings.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/accessible_modal.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../settings/data/backup_defaults_service.dart';
import '../../settings/data/sync_preferences_service.dart';
import '../data/mirrored_repository_sync_service.dart';
import '../data/synced_settings_sync_service.dart';

class SyncConflictsScreen extends ConsumerWidget {
  const SyncConflictsScreen({super.key});

  void _refresh(WidgetRef ref) {
    ref.invalidate(mirroredRepositoryConflictsProvider);
    ref.invalidate(syncedSettingsConflictsProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repositoryConflictsAsync = ref.watch(
      mirroredRepositoryConflictsProvider,
    );
    final settingsConflictsAsync = ref.watch(syncedSettingsConflictsProvider);

    return QuietPage(
      maxWidth: 720,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          QuietHeader(
            title: 'Sync conflicts',
            subtitle: 'Choose which version to keep.',
            onBack: () => Navigator.of(context).maybePop(),
            actions: [
              Semantics(
                button: true,
                label: 'Refresh conflicts',
                excludeSemantics: true,
                onTap: () => _refresh(ref),
                child: QuietLink(label: 'Refresh', onTap: () => _refresh(ref)),
              ),
            ],
          ),
          const SizedBox(height: 32),
          repositoryConflictsAsync.when(
            data: (repositoryConflicts) => settingsConflictsAsync.when(
              data: (settingsConflicts) => _buildContent(
                context,
                ref,
                repositoryConflicts: repositoryConflicts,
                settingsConflicts: settingsConflicts,
              ),
              loading: () => _loading('Loading settings conflicts'),
              error: (error, _) => _loadError(context, ref, error),
            ),
            loading: () => _loading('Loading repository conflicts'),
            error: (error, _) => _loadError(context, ref, error),
          ),
        ],
      ),
    );
  }

  Widget _loading(String message) {
    return AccessibleStatus(
      message: message,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Center(
          child: CircularProgressIndicator(semanticsLabel: message),
        ),
      ),
    );
  }

  Widget _loadError(BuildContext context, WidgetRef ref, Object error) {
    final message = uiErrorMessage(
      error,
      fallback: 'Sync conflicts could not be loaded. Check your connection and try again.',
    );

    return AccessibleStatus(
      message: 'Could not load sync conflicts. $message',
      child: QuietEmptyState(
        title: 'Could not load sync conflicts',
        body: message,
        action: QuietLink(label: 'Retry', onTap: () => _refresh(ref)),
      ),
    );
  }

  Widget _buildContent(
    BuildContext context,
    WidgetRef ref, {
    required List<MirroredRepositoryConflict> repositoryConflicts,
    required List<SyncedSettingsConflict> settingsConflicts,
  }) {
    if (repositoryConflicts.isEmpty && settingsConflicts.isEmpty) {
      return QuietEmptyState(
        title: 'No conflicts waiting',
        body: 'A conflict appears when the same backup location or setting was changed on two devices before they synced.',
        action: QuietLink(label: 'Check again', onTap: () => _refresh(ref)),
      );
    }

    final children = <Widget>[];

    if (settingsConflicts.isNotEmpty) {
      children.add(const QuietSectionLabel('Settings'));
      for (final conflict in settingsConflicts) {
        children.add(_SettingsConflictRow(conflict: conflict));
      }
    }
    if (repositoryConflicts.isNotEmpty) {
      if (children.isNotEmpty) {
        children.add(const SizedBox(height: 40));
      }
      children.add(const QuietSectionLabel('Repositories'));
      for (final conflict in repositoryConflicts) {
        children.add(_RepositoryConflictRow(conflict: conflict));
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }
}

DateTime? _syncedAt(int seconds) {
  if (seconds <= 0) return null;
  return DateTime.fromMillisecondsSinceEpoch(
    seconds * 1000,
    isUtc: true,
  ).toLocal();
}

class _RepositoryConflictRow extends ConsumerWidget {
  final MirroredRepositoryConflict conflict;

  const _RepositoryConflictRow({required this.conflict});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final updatedAt = _syncedAt(conflict.updatedAt);

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 20),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: context.quietHair)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(conflict.serverRepository.name, style: context.quietTitle),
          const SizedBox(height: 5),
          Text(
            '${conflict.provider} · ${conflict.remoteName} · '
            'v${conflict.serverVersion}',
            style: context.quietBodySm,
          ),
          if (updatedAt != null) ...[
            const SizedBox(height: 3),
            Text('Synced $updatedAt', style: context.quietHint),
          ],
          const SizedBox(height: 16),
          _VersionCompare(
            local: _RepositorySummary(
              title: 'This device',
              repository: conflict.localRepository,
            ),
            synced: _RepositorySummary(
              title: 'Synced version',
              repository: conflict.serverRepository,
            ),
          ),
          const SizedBox(height: 12),
          _ConflictActions(
            onResolved: () {
              ref.invalidate(mirroredRepositoryConflictsProvider);
              ref.invalidate(mirroredRepositoryConflictCountProvider);
              ref.invalidate(totalSyncConflictCountProvider);
            },
            choices: [
              _ConflictChoice(
                label: 'Use this device',
                action: () => ref
                    .read(mirroredRepositorySyncServiceProvider)
                    .keepLocalVersion(conflict.id),
                successMessage: 'Kept the local repository version and pushed it to the sync backend.',
                confirmTitle: "Use this device's version?",
                confirmBody:
                    'This replaces the synced copy of "${conflict.serverRepository.name}" with the details on this device. Other devices will receive these details the next time they sync.',
                confirmLabel: 'Use this device',
              ),
              _ConflictChoice(
                label: 'Use synced version',
                action: () => ref
                    .read(mirroredRepositorySyncServiceProvider)
                    .applySyncedVersion(conflict.id),
                successMessage:
                    'Applied the synced repository version locally.',
                confirmTitle: 'Use the synced version?',
                confirmBody: 'This replaces the backup location details stored on this device with the synced version. Changes made on this device will be lost.',
                confirmLabel: 'Use synced version',
              ),
              _ConflictChoice(
                label: 'Dismiss',
                action: () => ref
                    .read(mirroredRepositorySyncServiceProvider)
                    .dismissConflict(conflict.id),
                successMessage: 'Conflict dismissed for now.',
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SettingsConflictRow extends ConsumerWidget {
  final SyncedSettingsConflict conflict;

  const _SettingsConflictRow({required this.conflict});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final updatedAt = _syncedAt(conflict.updatedAt);

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 20),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: context.quietHair)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(conflict.title, style: context.quietTitle),
          const SizedBox(height: 5),
          Text(
            '${conflict.kind} · v${conflict.serverVersion}',
            style: context.quietBodySm,
          ),
          if (updatedAt != null) ...[
            const SizedBox(height: 3),
            Text('Synced $updatedAt', style: context.quietHint),
          ],
          const SizedBox(height: 16),
          _VersionCompare(
            local: _SettingsSummary(
              title: 'This device',
              lines: _summarizeSettingsPayload(
                conflict.kind,
                conflict.localPayload,
              ),
            ),
            synced: _SettingsSummary(
              title: 'Synced version',
              lines: _summarizeSettingsPayload(
                conflict.kind,
                conflict.serverPayload,
              ),
            ),
          ),
          const SizedBox(height: 12),
          _ConflictActions(
            onResolved: () {
              ref.invalidate(syncedSettingsConflictsProvider);
              ref.invalidate(syncedSettingsConflictCountProvider);
              ref.invalidate(totalSyncConflictCountProvider);
              ref.invalidate(syncPreferencesControllerProvider);
              ref.invalidate(appearanceSettingsControllerProvider);
              ref.invalidate(globalBackupDefaultsProvider);
            },
            choices: [
              _ConflictChoice(
                label: 'Use this device',
                action: () => ref
                    .read(syncedSettingsSyncServiceProvider)
                    .keepLocalVersion(conflict.id),
                successMessage: 'Kept the local settings version and pushed it to the sync backend.',
                confirmTitle: "Keep this device's settings?",
                confirmBody:
                    'This replaces the synced copy of "${conflict.title}" so other devices pick up these settings the next time they sync.',
                confirmLabel: 'Keep this device',
              ),
              _ConflictChoice(
                label: 'Use synced version',
                action: () => ref
                    .read(syncedSettingsSyncServiceProvider)
                    .applySyncedVersion(conflict.id),
                successMessage: 'Applied the synced settings version locally.',
                confirmTitle: 'Use the synced settings?',
                confirmBody:
                    'This applies the synced "${conflict.title}" settings on this device. Current settings on this device will be replaced.',
                confirmLabel: 'Use synced settings',
              ),
              _ConflictChoice(
                label: 'Dismiss',
                action: () => ref
                    .read(syncedSettingsSyncServiceProvider)
                    .dismissConflict(conflict.id),
                successMessage: 'Settings conflict dismissed for now.',
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ConflictChoice {
  final String label;
  final Future<void> Function() action;
  final String successMessage;
  final String? confirmTitle;
  final String? confirmBody;
  final String? confirmLabel;

  const _ConflictChoice({
    required this.label,
    required this.action,
    required this.successMessage,
    this.confirmTitle,
    this.confirmBody,
    this.confirmLabel,
  });
}

/// Runs conflict resolution actions, confirms anything that overwrites a
/// version, and keeps failures inline in a live region instead of a snackbar.
class _ConflictActions extends StatefulWidget {
  final List<_ConflictChoice> choices;
  final VoidCallback onResolved;

  const _ConflictActions({required this.choices, required this.onResolved});

  @override
  State<_ConflictActions> createState() => _ConflictActionsState();
}

class _ConflictActionsState extends State<_ConflictActions> {
  bool _busy = false;
  String? _error;
  _ConflictChoice? _lastChoice;

  Future<void> _run(
    _ConflictChoice choice, {
    bool askForConfirmation = true,
  }) async {
    if (_busy) return;

    if (askForConfirmation && choice.confirmTitle != null) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(choice.confirmTitle!),
          content: Text(choice.confirmBody ?? ''),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(choice.confirmLabel ?? 'Continue'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }

    setState(() {
      _busy = true;
      _error = null;
      _lastChoice = choice;
    });

    try {
      await choice.action();
      widget.onResolved();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(choice.successMessage)));
    } catch (error) {
      debugPrint('[SyncConflicts] action failed: $error');
      if (!mounted) return;
      setState(() {
        _error = uiErrorMessage(
          error,
          fallback: 'That change could not be completed. Please try again.',
        );
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 20,
          runSpacing: 0,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final choice in widget.choices)
              QuietLink(
                label: choice.label,
                onTap: _busy ? null : () => _run(choice),
              ),
            if (_busy) ...[
              const SizedBox(width: 4),
              Semantics(
                liveRegion: true,
                label: 'Applying conflict resolution',
                child: const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    semanticsLabel: 'Applying conflict resolution',
                  ),
                ),
              ),
            ],
          ],
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          AccessibleStatus(
            message: 'Could not complete that action. $_error',
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    _error!,
                    style: context.quietBodySm.copyWith(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                QuietLink(
                  label: 'Try again',
                  onTap: _busy
                      ? null
                      : () {
                          final lastChoice = _lastChoice;
                          if (lastChoice != null) {
                            _run(lastChoice, askForConfirmation: false);
                          }
                        },
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _VersionCompare extends StatelessWidget {
  const _VersionCompare({required this.local, required this.synced});

  final Widget local;
  final Widget synced;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 520) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [local, const SizedBox(height: 16), synced],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: local),
            const SizedBox(width: 28),
            Expanded(child: synced),
          ],
        );
      },
    );
  }
}

class _SettingsSummary extends StatelessWidget {
  final String title;
  final List<String> lines;

  const _SettingsSummary({required this.title, required this.lines});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: context.quietLabel),
        const SizedBox(height: 6),
        for (final line in lines)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text(line, style: context.quietBodySm),
          ),
      ],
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: context.quietLabel),
        const SizedBox(height: 6),
        Text('Name: ${repository.name}', style: context.quietBodySm),
        Text('Path: ${repository.path}', style: context.quietBodySm),
        Text('Remote: ${repository.remoteName}', style: context.quietBodySm),
        Text('Type: ${repository.type}', style: context.quietBodySm),
      ],
    );
  }
}
