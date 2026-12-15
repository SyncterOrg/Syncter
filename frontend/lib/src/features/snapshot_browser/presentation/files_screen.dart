import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/three_tab_shell.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_skeleton.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../connections/presentation/connect_screen.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../dashboard/domain/snapshot_summary.dart';
import 'snapshot_browser_screen.dart';

/// Shell-level Files destination.
///
/// Resolves the selected backup's latest version and hands the actual tree to
/// [SnapshotBrowserScreen] in consumer mode. That keeps one file browser and
/// one set of download/extract behaviours instead of forking them.
class FilesScreen extends ConsumerWidget {
  const FilesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repositoryAsync = ref.watch(selectedRepositoryProvider);
    return repositoryAsync.when(
      loading: () => const _FilesLoading(),
      error: (error, _) => _FilesMessage(
        emptyTitle: "Couldn't load your backup",
        emptyBody: 'Choose a backup again and try once more.',
        subject: ToneIllustrationSubject.error,
        actionLabel: 'Try again',
        onAction: () => ref.invalidate(repositoriesProvider),
      ),
      data: (repository) {
        if (repository == null) {
          return _FilesMessage(
            emptyTitle: 'No backups yet',
            emptyBody: 'Set up a backup to see your files here.',
            subject: ToneIllustrationSubject.files,
            actionLabel: 'Set up a backup',
            onAction: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const ConnectScreen()),
            ),
          );
        }
        return _FilesForRepository(
          key: ValueKey(repository.id),
          repository: repository,
        );
      },
    );
  }
}

class _FilesForRepository extends ConsumerStatefulWidget {
  const _FilesForRepository({super.key, required this.repository});

  final RepositoryConfig repository;

  @override
  ConsumerState<_FilesForRepository> createState() =>
      _FilesForRepositoryState();
}

class _FilesForRepositoryState extends ConsumerState<_FilesForRepository> {
  String? _selectedSnapshotId;

  @override
  Widget build(BuildContext context) {
    final snapshotsAsync = ref.watch(
      repositorySnapshotsProvider(widget.repository),
    );
    final repositoriesAsync = ref.watch(repositoriesProvider);

    return snapshotsAsync.when(
      loading: () => const _FilesLoading(),
      error: (error, _) => _FilesMessage(
        emptyTitle: "Couldn't load this backup",
        emptyBody: 'Check the connection and try again.',
        subject: ToneIllustrationSubject.error,
        actionLabel: 'Try again',
        onAction: () =>
            ref.invalidate(repositorySnapshotsProvider(widget.repository)),
      ),
      data: (snapshots) {
        if (snapshots.isEmpty) {
          return _FilesMessage(
            emptyTitle: 'No files yet',
            emptyBody: 'Your files show up here after the first backup.',
            subject: ToneIllustrationSubject.files,
            actionLabel: 'Go to Backup',
            // The Backup tab knows whether to ask what to back up first.
            onAction: () => ref.read(threeTabIndexProvider).value = 1,
          );
        }

        final selected = snapshots.firstWhere(
          (snapshot) => snapshot.id == _selectedSnapshotId,
          orElse: () => snapshots.first,
        );
        final isLatest = selected.id == snapshots.first.id;
        final label = isLatest
            ? 'Latest version'
            : formatVersionTime(context, selected.time);
        final repositories =
            repositoriesAsync.value ?? const <RepositoryConfig>[];

        return SnapshotBrowserScreen(
          key: ValueKey(selected.id),
          snapshotID: selected.id,
          password: widget.repository.password,
          snapshotLabel: formatVersionTime(context, selected.time),
          repository: widget.repository,
          consumerMode: true,
          headerSubtitle: '${widget.repository.name} · $label',
          changeVersionLabel: repositories.length > 1
              ? 'Change version or backup'
              : 'Change version',
          onChangeVersion: () =>
              _chooseVersion(snapshots, selected.id, repositories),
        );
      },
    );
  }

  Future<void> _chooseVersion(
    List<SnapshotSummary> snapshots,
    String selectedId,
    List<RepositoryConfig> repositories,
  ) async {
    final chosen =
        await showToneSheet<({String? snapshotId, String? repositoryId})>(
          context,
          title: repositories.length > 1
              ? 'Choose a backup or version'
              : 'Choose a version',
          builder: (sheetContext) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (repositories.length > 1) ...[
                  Text('BACKUP', style: sheetContext.toneSectionLabel),
                  const SizedBox(height: 6),
                  ToneGroupCard(
                    children: [
                      for (final repository in repositories)
                        ToneListRow(
                          title: repository.name,
                          subtitle: repository.id == widget.repository.id
                              ? 'Current'
                              : null,
                          minHeight: 56,
                          titleWeight: repository.id == widget.repository.id
                              ? FontWeight.w600
                              : FontWeight.w500,
                          trailing: repository.id == widget.repository.id
                              ? const ToneRowCheck()
                              : null,
                          onTap: () => Navigator.of(sheetContext).pop((
                            snapshotId: null,
                            repositoryId: repository.id,
                          )),
                        ),
                    ],
                  ),
                  const SizedBox(height: 20),
                ],
                Text('VERSION', style: sheetContext.toneSectionLabel),
                const SizedBox(height: 6),
                ToneGroupCard(
                  children: [
                    for (var index = 0; index < snapshots.length; index++)
                      ToneListRow(
                        title: index == 0
                            ? 'Latest version'
                            : formatVersionTime(
                                sheetContext,
                                snapshots[index].time,
                              ),
                        subtitle: index == 0
                            ? _dateLabel(snapshots[index].time)
                            : null,
                        minHeight: 56,
                        titleWeight: snapshots[index].id == selectedId
                            ? FontWeight.w600
                            : FontWeight.w500,
                        trailing: snapshots[index].id == selectedId
                            ? const ToneRowCheck()
                            : null,
                        onTap: () => Navigator.of(sheetContext).pop((
                          snapshotId: snapshots[index].id,
                          repositoryId: null,
                        )),
                      ),
                  ],
                ),
              ],
            );
          },
        );
    if (chosen == null || !mounted) return;
    if (chosen.repositoryId != null) {
      await _selectBackup(chosen.repositoryId!);
      return;
    }
    if (chosen.snapshotId == null) return;
    setState(() => _selectedSnapshotId = chosen.snapshotId);
  }

  Future<void> _selectBackup(String id) async {
    if (id == widget.repository.id) return;
    final service = ref.read(repositoryConfigServiceProvider);
    ref.read(selectedRepositoryIdProvider.notifier).set(id);
    await service.setSelectedRepositoryId(id);
  }
}

class _FilesLoading extends StatelessWidget {
  const _FilesLoading();

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 760;
    return QuietPage(
      maxWidth: 1200,
      vertical: 40,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Files', style: context.toneTabTitle),
          const SizedBox(height: 8),
          Text(
            'Loading this backup…',
            style: context.toneBody.copyWith(fontSize: 13),
          ),
          const SizedBox(height: 14),
          ToneSkeleton(rows: wide ? 8 : 4, rowHeight: wide ? 72 : 64),
          SizedBox(height: wide ? 24 : 88),
        ],
      ),
    );
  }
}

class _FilesMessage extends StatelessWidget {
  const _FilesMessage({
    required this.emptyTitle,
    required this.emptyBody,
    required this.subject,
    required this.actionLabel,
    required this.onAction,
  });

  final String emptyTitle;
  final String emptyBody;
  final ToneIllustrationSubject subject;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 760;
    return QuietPage(
      maxWidth: 1200,
      vertical: 40,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Files', style: context.toneTabTitle),
          SizedBox(height: wide ? 110 : 28),
          ToneEmptyState(
            subject: subject,
            title: emptyTitle,
            body: emptyBody,
            actionLabel: actionLabel,
            onAction: onAction,
            maxArtWidth: wide ? 320 : 220,
          ),
          SizedBox(height: wide ? 24 : 88),
        ],
      ),
    );
  }
}

String _dateLabel(DateTime time) {
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final hour = time.hour == 0
      ? 12
      : time.hour > 12
      ? time.hour - 12
      : time.hour;
  final minute = time.minute.toString().padLeft(2, '0');
  final suffix = time.hour >= 12 ? 'PM' : 'AM';
  return '${months[time.month - 1]} ${time.day}, $hour:$minute $suffix';
}
