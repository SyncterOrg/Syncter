import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/quiet_ui.dart';
import '../../backup/presentation/backup_screen.dart';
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
        title: 'Files',
        emptyTitle: "Couldn't load your backup",
        emptyBody: 'Choose a backup again and try once more.',
        action: QuietLink(
          label: 'Try again',
          onTap: () => ref.invalidate(repositoriesProvider),
        ),
      ),
      data: (repository) {
        if (repository == null) {
          return _FilesMessage(
            title: 'Files',
            emptyTitle: 'No backups yet',
            emptyBody: 'Create your first backup to see files here.',
            action: SizedBox(
              width: 216,
              child: QuietPrimaryButton(
                label: 'New backup',
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const ConnectScreen(),
                  ),
                ),
              ),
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
        title: 'Files',
        emptyTitle: "Couldn't load this backup",
        emptyBody: 'Check the connection and try again.',
        action: QuietLink(
          label: 'Try again',
          onTap: () =>
              ref.invalidate(repositorySnapshotsProvider(widget.repository)),
        ),
      ),
      data: (snapshots) {
        if (snapshots.isEmpty) {
          return _FilesMessage(
            title: 'Files',
            emptyTitle: 'No files yet',
            emptyBody: 'Back up this device to see its files here.',
            action: SizedBox(
              width: 216,
              child: QuietPrimaryButton(
                label: 'Back up now',
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => BackupScreen(repository: widget.repository),
                  ),
                ),
              ),
            ),
          );
        }

        final selected = snapshots.firstWhere(
          (snapshot) => snapshot.id == _selectedSnapshotId,
          orElse: () => snapshots.first,
        );
        final isLatest = selected.id == snapshots.first.id;
        final label = isLatest
            ? 'Latest version'
            : _versionLabel(context, selected.time);

        return SnapshotBrowserScreen(
          key: ValueKey(selected.id),
          snapshotID: selected.id,
          password: widget.repository.password,
          snapshotLabel: _shortId(selected.id),
          repository: widget.repository,
          consumerMode: true,
          headerSubtitle: '${widget.repository.name} · $label',
          onChangeVersion: () => _chooseVersion(
            snapshots,
            selected.id,
            repositoriesAsync.value ?? const <RepositoryConfig>[],
          ),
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
        await showModalBottomSheet<
          ({String? snapshotId, String? repositoryId})
        >(
          context: context,
          showDragHandle: true,
          backgroundColor: context.quietCanvas,
          builder: (sheetContext) {
            return SafeArea(
              child: SizedBox(
                height: MediaQuery.sizeOf(sheetContext).height * 0.6,
                child: ListView(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 4, 24, 12),
                      child: Text(
                        repositories.length > 1
                            ? 'Choose a backup or version'
                            : 'Choose a version',
                        style: sheetContext.quietTitle.copyWith(fontSize: 18),
                      ),
                    ),
                    if (repositories.length > 1) ...[
                      const Padding(
                        padding: EdgeInsets.fromLTRB(24, 8, 24, 4),
                        child: QuietSectionLabel('Backup'),
                      ),
                      for (final repository in repositories)
                        QuietRow(
                          title: repository.name,
                          subtitle: repository.id == widget.repository.id
                              ? 'Current'
                              : null,
                          trailing: repository.id == widget.repository.id
                              ? Icon(
                                  Icons.check_rounded,
                                  size: 18,
                                  color: sheetContext.quietInk,
                                )
                              : null,
                          onTap: () => Navigator.of(sheetContext).pop((
                            snapshotId: null,
                            repositoryId: repository.id,
                          )),
                        ),
                      const Padding(
                        padding: EdgeInsets.fromLTRB(24, 20, 24, 4),
                        child: QuietSectionLabel('Version'),
                      ),
                    ],
                    for (var index = 0; index < snapshots.length; index++)
                      QuietRow(
                        title: index == 0
                            ? 'Latest version'
                            : _versionLabel(
                                sheetContext,
                                snapshots[index].time,
                              ),
                        subtitle: index == 0
                            ? _dateLabel(snapshots[index].time)
                            : null,
                        trailing: snapshots[index].id == selectedId
                            ? Icon(
                                Icons.check_rounded,
                                size: 18,
                                color: sheetContext.quietInk,
                              )
                            : null,
                        onTap: () => Navigator.of(sheetContext).pop((
                          snapshotId: snapshots[index].id,
                          repositoryId: null,
                        )),
                      ),
                  ],
                ),
              ),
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
    return QuietPage(
      maxWidth: 880,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Files', style: context.quietDisplay),
          const SizedBox(height: 8),
          Text('Loading this backup…', style: context.quietBodySm),
          const SizedBox(height: 32),
          for (var row = 0; row < 3; row++) ...[
            Row(
              children: [
                for (var column = 0; column < 2; column++) ...[
                  if (column > 0) const SizedBox(width: 12),
                  Expanded(
                    child: Container(
                      height: 122,
                      decoration: BoxDecoration(
                        border: Border.all(color: context.quietHair),
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 12),
          ],
        ],
      ),
    );
  }
}

class _FilesMessage extends StatelessWidget {
  const _FilesMessage({
    required this.title,
    required this.emptyTitle,
    required this.emptyBody,
    this.action,
  });

  final String title;
  final String emptyTitle;
  final String emptyBody;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return QuietPage(
      maxWidth: 880,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: context.quietDisplay),
          const SizedBox(height: 32),
          QuietEmptyState(title: emptyTitle, body: emptyBody, action: action),
        ],
      ),
    );
  }
}

String _shortId(String id) => id.length >= 8 ? id.substring(0, 8) : id;

String _versionLabel(BuildContext context, DateTime time) {
  final localizations = MaterialLocalizations.of(context);
  return '${localizations.formatMediumDate(time)}, '
      '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(time))}';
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
