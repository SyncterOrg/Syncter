import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/appearance_settings.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/accessible_modal.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_link.dart';
import '../../../core/widgets/tone/tone_section_header.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../activity/presentation/desktop_sidebar.dart';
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

    final wide = MediaQuery.sizeOf(context).width >= 760;
    final repository = wide ? sidebarSelectedRepository(ref) : null;
    final main = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        QuietHeader(
          title: 'Sync conflicts',
          subtitle: 'Choose which version to keep.',
          onBack: () => Navigator.of(context).maybePop(),
          actions: [
            ToneLink(
              color: context.mono.ink,
              label: 'Refresh',
              semanticLabel: 'Refresh conflicts',
              onTap: () => _refresh(ref),
            ),
          ],
        ),
        const SizedBox(height: 24),
        repositoryConflictsAsync.when(
          data: (repositoryConflicts) => settingsConflictsAsync.when(
            data: (settingsConflicts) => _buildContent(
              context,
              ref,
              repositoryConflicts: repositoryConflicts,
              settingsConflicts: settingsConflicts,
            ),
            loading: () => _loading(context, 'Loading settings conflicts'),
            error: (error, _) => _loadError(context, ref, error),
          ),
          loading: () => _loading(context, 'Loading backup conflicts'),
          error: (error, _) => _loadError(context, ref, error),
        ),
      ],
    );
    if (!wide) return QuietPage(maxWidth: 760, child: main);

    return QuietPage(
      maxWidth: 1200,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: main),
          const SizedBox(width: 40),
          SizedBox(
            width: 400,
            child: repository == null
                ? const SizedBox.shrink()
                : DesktopSidebarColumn(
                    children: [
                      SidebarActivitySection(repository: repository),
                      SidebarBackupSettingsSection(repository: repository),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _loading(BuildContext context, String message) {
    return AccessibleStatus(
      message: message,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Center(
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: context.mono.muted,
            semanticsLabel: message,
          ),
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
      child: ToneEmptyState(
        subject: ToneIllustrationSubject.error,
        title: 'Could not load sync conflicts',
        body: message,
        actionLabel: 'Retry',
        onAction: () => _refresh(ref),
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
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: ToneEmptyState(
          subject: ToneIllustrationSubject.done,
          title: 'No conflicts waiting',
          body: 'A conflict appears when the same backup location or setting was changed on two devices before they synced.',
          actionLabel: 'Check again',
          onAction: () => _refresh(ref),
        ),
      );
    }

    final children = <Widget>[];

    if (settingsConflicts.isNotEmpty) {
      children.add(const ToneSectionLabel('Settings'));
      for (var i = 0; i < settingsConflicts.length; i++) {
        if (i > 0) children.add(const SizedBox(height: 12));
        children.add(_SettingsConflictRow(conflict: settingsConflicts[i]));
      }
    }
    if (repositoryConflicts.isNotEmpty) {
      if (children.isNotEmpty) {
        children.add(const SizedBox(height: 28));
      }
      children.add(const ToneSectionLabel('Backups'));
      for (var i = 0; i < repositoryConflicts.length; i++) {
        if (i > 0) children.add(const SizedBox(height: 12));
        children.add(_RepositoryConflictRow(conflict: repositoryConflicts[i]));
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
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

/// `Synced 2026-12-14 09:12` — minute precision, matching the design copy.
String _formatSyncedAt(DateTime value) {
  String two(int number) => number.toString().padLeft(2, '0');
  return 'Synced ${value.year}-${two(value.month)}-${two(value.day)} '
      '${two(value.hour)}:${two(value.minute)}';
}

class _ConflictCard extends StatelessWidget {
  const _ConflictCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: mono.surface,
        border: Border.all(color: mono.line),
        borderRadius: BorderRadius.circular(ToneRadius.card),
      ),
      child: child,
    );
  }
}

class _RepositoryConflictRow extends ConsumerWidget {
  final MirroredRepositoryConflict conflict;

  const _RepositoryConflictRow({required this.conflict});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final updatedAt = _syncedAt(conflict.updatedAt);
    final reviewRows = [
      ToneReviewRow('This device', conflict.localRepository.name),
      ToneReviewRow(
        'Synced version',
        '${conflict.serverRepository.name} · v${conflict.serverVersion}',
      ),
    ];

    return _ConflictCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(conflict.serverRepository.name, style: context.toneRowTitle),
          const SizedBox(height: 2),
          Text(
            '${conflict.provider} · ${conflict.remoteName} · '
            'v${conflict.serverVersion}',
            style: context.toneBody.copyWith(fontSize: 12.5),
          ),
          if (updatedAt != null) ...[
            const SizedBox(height: 2),
            Text(
              _formatSyncedAt(updatedAt),
              style: context.toneBody.copyWith(
                fontSize: 11.5,
                height: 16 / 11.5,
                color: context.mono.faint,
              ),
            ),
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
          const SizedBox(height: 14),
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
                successMessage:
                    'Kept the local backup details and pushed them to sync.',
                confirmTitle: "Use this device's version?",
                confirmBody:
                    'This replaces the synced backup "${conflict.serverRepository.name}" with the details on this device. Other devices will receive these details next time they sync.',
                confirmLabel: 'Use this device',
                reviewRows: reviewRows,
              ),
              _ConflictChoice(
                label: 'Use synced version',
                action: () => ref
                    .read(mirroredRepositorySyncServiceProvider)
                    .applySyncedVersion(conflict.id),
                successMessage: 'Applied the synced backup details locally.',
                confirmTitle: 'Use the synced version?',
                confirmBody: 'This replaces the backup location details stored on this device with the synced version. Changes made on this device will be lost.',
                confirmLabel: 'Use synced version',
                reviewRows: reviewRows,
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
    final reviewRows = [
      ToneReviewRow('This device', conflict.title),
      ToneReviewRow(
        'Synced version',
        '${conflict.title} · v${conflict.serverVersion}',
      ),
    ];

    return _ConflictCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(conflict.title, style: context.toneRowTitle),
          const SizedBox(height: 2),
          Text(
            '${conflict.kind} · v${conflict.serverVersion}',
            style: context.toneBody.copyWith(fontSize: 12.5),
          ),
          if (updatedAt != null) ...[
            const SizedBox(height: 2),
            Text(
              _formatSyncedAt(updatedAt),
              style: context.toneBody.copyWith(
                fontSize: 11.5,
                height: 16 / 11.5,
                color: context.mono.faint,
              ),
            ),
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
          const SizedBox(height: 14),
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
                reviewRows: reviewRows,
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
                reviewRows: reviewRows,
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
  final List<ToneReviewRow> reviewRows;

  const _ConflictChoice({
    required this.label,
    required this.action,
    required this.successMessage,
    this.confirmTitle,
    this.confirmBody,
    this.confirmLabel,
    this.reviewRows = const [],
  });
}

/// Runs conflict resolution actions, reviews anything that overwrites a
/// version in a review sheet, and keeps failures inline in a live region
/// instead of a toast.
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
      final confirmed = await showReviewSheet(
        context,
        title: choice.confirmTitle!,
        subtitle: choice.confirmBody,
        rows: choice.reviewRows,
        commitLabel: choice.confirmLabel ?? 'Continue',
        cancelLabel: 'Cancel',
      );
      if (!mounted || !confirmed) return;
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
      showToneToast(
        context,
        message: choice.successMessage,
        type: ToneToastType.success,
      );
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
    final mono = context.mono;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 14,
          runSpacing: 2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final choice in widget.choices)
              _ConflictActionButton(
                label: choice.label,
                onTap: _busy ? null : () => _run(choice),
              ),
            if (_busy) ...[
              const SizedBox(width: 4),
              Semantics(
                liveRegion: true,
                label: 'Applying conflict resolution',
                child: SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: mono.muted,
                    semanticsLabel: 'Applying conflict resolution',
                  ),
                ),
              ),
            ],
          ],
        ),
        if (_error != null) ...[
          const SizedBox(height: 10),
          AccessibleStatus(
            message: 'Could not complete that action. $_error',
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    _error!,
                    style: context.toneBody.copyWith(
                      fontSize: 12.5,
                      color: mono.danger,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                ToneLink(
                  color: context.mono.ink,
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

class _ConflictActionButton extends StatelessWidget {
  const _ConflictActionButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text(
            label,
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: 13,
              height: 18 / 13,
              fontWeight: FontWeight.w600,
              color: onTap == null ? mono.faint : mono.ink,
            ),
          ),
        ),
      ),
    );
  }
}

class _VersionCompare extends StatelessWidget {
  const _VersionCompare({required this.local, required this.synced});

  final Widget local;
  final Widget synced;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: local),
        const SizedBox(width: 24),
        Expanded(child: synced),
      ],
    );
  }
}

class _SettingsSummary extends StatelessWidget {
  final String title;
  final List<String> lines;

  const _SettingsSummary({required this.title, required this.lines});

  @override
  Widget build(BuildContext context) {
    final mono = context.mono;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 12,
            height: 16 / 12,
            fontWeight: FontWeight.w600,
            color: mono.ink,
          ),
        ),
        const SizedBox(height: 6),
        for (final line in lines)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text(
              line,
              style: TextStyle(
                fontFamily: 'Inter',
                fontSize: 12,
                height: 17 / 12,
                color: mono.muted,
              ),
            ),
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
    final mono = context.mono;
    TextStyle lineStyle() => TextStyle(
      fontFamily: 'Inter',
      fontSize: 12,
      height: 17 / 12,
      color: mono.muted,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 12,
            height: 16 / 12,
            fontWeight: FontWeight.w600,
            color: mono.ink,
          ),
        ),
        const SizedBox(height: 6),
        Text('Name: ${repository.name}', style: lineStyle()),
        Text('Path: ${repository.path}', style: lineStyle()),
        Text('Remote: ${repository.remoteName}', style: lineStyle()),
        Text('Type: ${repository.type}', style: lineStyle()),
      ],
    );
  }
}
