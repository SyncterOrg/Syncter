import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../account/application/space_repositories_provider.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/three_tab_shell.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_skeleton.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/data/repository_config_service.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../dashboard/domain/snapshot_summary.dart';
import '../../files/presentation/files_browser_screen.dart';
import 'snapshot_browser_screen.dart';
import 'version_rows.dart';

/// Files tab root: places, live browsing, and the desktop tabs.
class FilesScreen extends StatelessWidget {
  const FilesScreen({super.key});

  @override
  Widget build(BuildContext context) => const FilesBrowserScreen();
}

/// One backup's latest version in the snapshot browser. Opened from the
/// Backups place.
class BackupFilesScreen extends ConsumerStatefulWidget {
  const BackupFilesScreen({super.key, required this.repository});

  final RepositoryConfig repository;

  @override
  ConsumerState<BackupFilesScreen> createState() => _BackupFilesScreenState();
}

class _BackupFilesScreenState extends ConsumerState<BackupFilesScreen> {
  late RepositoryConfig _repository = widget.repository;

  /// Kept from the first list on, so a backup that ends while someone browses
  /// does not take them to another version.
  String? _selectedSnapshotId;

  @override
  Widget build(BuildContext context) {
    final snapshotsAsync = ref.watch(repositorySnapshotsProvider(_repository));
    final repositoriesAsync = ref.watch(spaceRepositoriesProvider);

    return snapshotsAsync.when(
      loading: () => const _FilesLoading(),
      error: (error, _) => _FilesMessage(
        emptyTitle: "Couldn't load this backup",
        emptyBody: 'Choose a backup again and try once more.',
        subject: ToneIllustrationSubject.error,
        actionLabel: 'Try again',
        onAction: () =>
            ref.invalidate(repositorySnapshotsProvider(_repository)),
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
        _selectedSnapshotId = selected.id;
        final isLatest = selected.id == snapshots.first.id;
        final label = isLatest
            ? 'Latest version'
            : formatVersionTime(context, selected.time);
        final repositories =
            repositoriesAsync.value ?? const <RepositoryConfig>[];

        return SnapshotBrowserScreen(
          key: ValueKey((_repository.id, selected.id)),
          snapshotID: selected.id,
          snapshotLabel: formatVersionTime(context, selected.time),
          repository: _repository,
          consumerMode: true,
          headerSubtitle: '${_repository.name} · $label',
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
        await showToneSheet<
          ({String? snapshotId, RepositoryConfig? repository})
        >(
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
                          subtitle: repository.id == _repository.id
                              ? 'Current'
                              : null,
                          minHeight: 56,
                          titleWeight: repository.id == _repository.id
                              ? FontWeight.w600
                              : FontWeight.w500,
                          trailing: repository.id == _repository.id
                              ? const ToneRowCheck()
                              : null,
                          onTap: () => Navigator.of(sheetContext)
                              .pop((snapshotId: null, repository: repository)),
                        ),
                    ],
                  ),
                  const SizedBox(height: 20),
                ],
                Text('VERSION', style: sheetContext.toneSectionLabel),
                const SizedBox(height: 6),
                VersionRows(
                  itemCount: snapshots.length,
                  itemBuilder: (context, index) => ToneListRow(
                    title: index == 0
                        ? 'Latest version'
                        : formatVersionTime(context, snapshots[index].time),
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
                    onTap: () => Navigator.of(
                      sheetContext,
                    ).pop((snapshotId: snapshots[index].id, repository: null)),
                  ),
                ),
              ],
            );
          },
        );
    if (chosen == null || !mounted) return;
    if (chosen.repository case final repository?) {
      await _selectBackup(repository);
      return;
    }
    if (chosen.snapshotId == null) return;
    setState(() => _selectedSnapshotId = chosen.snapshotId);
  }

  Future<void> _selectBackup(RepositoryConfig repository) async {
    if (repository.id == _repository.id) return;
    setState(() {
      _repository = repository;
      _selectedSnapshotId = null;
    });
    final service = ref.read(repositoryConfigServiceProvider);
    ref.read(selectedRepositoryIdProvider.notifier).set(repository.id);
    await service.setSelectedRepositoryId(repository.id);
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
          Padding(
            padding: EdgeInsets.only(top: wide ? 0 : 6),
            child: Text('Files', style: context.toneTabTitle),
          ),
          SizedBox(height: wide ? 10 : 8),
          Text(
            'Loading this backup…',
            style: context.toneBody.copyWith(fontSize: 13),
          ),
          SizedBox(height: wide ? 28 : 15),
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
