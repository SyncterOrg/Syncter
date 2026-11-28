import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/repository_capabilities.dart';
import '../../../core/utils/transfer_formatters.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/app_test_keys.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../backup/application/backup_plan_provider.dart';
import '../../backup/domain/backup_plan.dart';
import '../../backup/presentation/backup_plan_screen.dart';
import '../../backup/presentation/backup_queue_panel.dart';
import '../../backup/presentation/backup_screen.dart';
import '../../setup/presentation/setup_screen.dart';
import '../../restore/presentation/restore_screen.dart';
import '../../sync/application/sync_job_queue.dart';
import '../../sync/domain/sync_types.dart';
import '../../sync/presentation/sync_home_screen.dart';
import '../../snapshot_browser/presentation/files_screen.dart';
import '../../snapshot_browser/presentation/snapshot_browser_screen.dart';
import '../application/recent_files_controller.dart';
import '../application/repository_browser_controller.dart';
import '../data/repository_config_service.dart';
import '../domain/recent_file.dart';
import '../domain/repository_config.dart';
import '../domain/snapshot_summary.dart';
import 'activity_screen.dart';
import 'repository_detail_screen.dart';

/// Consumer home: one status card, one primary action, recent files, and the
/// list of backups. No quick-action grid, queue, protocol names or repository
/// vocabulary.
class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key, this.embedded = false});

  /// When true, the page is rendered inside the three-tab shell's Backup tab.
  final bool embedded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repositoriesAsync = ref.watch(repositoriesProvider);
    final storedSelectedRepositoryIdAsync = ref.watch(
      storedSelectedRepositoryIdProvider,
    );
    final selectedRepositoryId = ref.watch(selectedRepositoryIdProvider);
    final selectedAsync = ref.watch(selectedRepositoryProvider);
    final selected = selectedAsync.value;

    repositoriesAsync.whenData((repositories) {
      if (repositories.isEmpty) return;

      final storedSelectedRepositoryId = storedSelectedRepositoryIdAsync.value;
      final nextRepositoryId = _resolveRepositorySelection(
        repositories,
        selectedRepositoryId,
        storedSelectedRepositoryId,
      );
      if (nextRepositoryId == selectedRepositoryId) {
        return;
      }

      WidgetsBinding.instance.addPostFrameCallback((_) async {
        ref.read(selectedRepositoryIdProvider.notifier).set(nextRepositoryId);
        await ref
            .read(repositoryConfigServiceProvider)
            .setSelectedRepositoryId(nextRepositoryId);
      });
    });

    final repositories = repositoriesAsync.value ?? const <RepositoryConfig>[];
    final statsAsync = selected == null
        ? null
        : ref.watch(repositoryStatsProvider(selected));
    final recentAsync = selected == null
        ? null
        : ref.watch(recentFilesProvider(selected));
    // A failed load must not read as "No backups yet".
    final subtitle = repositoriesAsync.hasError
        ? "Couldn't check backups"
        : repositories.isEmpty
        ? null
        : _headerSubtitle(
            repositories,
            statsAsync,
            selectedIsAvailable:
                selected != null &&
                RepositoryCapabilities.describe(selected).isAvailable,
          );

    void openAddBackup() {
      Navigator.of(context)
          // This device, cloud or an existing backup; the cloud list alone
          // left no way to add a second local backup after first run.
          .push(MaterialPageRoute(builder: (_) => const SetupScreen()))
          .then((_) => ref.invalidate(repositoriesProvider));
    }

    void refresh() {
      ref.invalidate(repositoriesProvider);
      if (selected != null) {
        ref.invalidate(repositoryStatsProvider(selected));
        ref.invalidate(recentFilesProvider(selected));
      }
    }

    final page = QuietPage(
      maxWidth: 880,
      vertical: 40,
      scrollable: false,
      child: RefreshIndicator(
        onRefresh: () async => refresh(),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            if (embedded)
              QuietHeader(
                title: 'Backup',
                subtitle: subtitle ?? 'No backups yet',
                actions: [
                  QuietLink(label: 'Add location', onTap: openAddBackup),
                ],
              )
            else
              _HomeGreeting(
                hasBackups: repositories.isNotEmpty,
                subtitle: subtitle ?? 'Get started',
                onAddBackup: openAddBackup,
              ),
            const SizedBox(height: 22),
            if (repositoriesAsync.isLoading)
              const _DashboardSkeleton()
            else if (repositoriesAsync.hasError)
              QuietEmptyState(
                title: "Couldn't load backups",
                body: uiErrorMessage(
                  repositoriesAsync.error!,
                  fallback: 'Your backups could not be loaded. Try again.',
                ),
                action: QuietLink(label: 'Try again', onTap: refresh),
              )
            else if (repositories.isEmpty)
              QuietEmptyState(
                title: 'No backups yet',
                body: 'Create your first backup to protect your files.',
                action: SizedBox(
                  width: 216,
                  child: QuietPrimaryButton(
                    label: 'New backup',
                    onPressed: openAddBackup,
                  ),
                ),
              )
            else ...[
              if (embedded && selected != null) ...[
                _ActivityRail(repository: selected),
                const SizedBox(height: 22),
              ],
              if (selected != null)
                _BackupStatusCard(
                  repository: selected,
                  statsAsync: statsAsync,
                  onRetry: refresh,
                ),
              if (selected != null) ...[
                const SizedBox(height: 12),
                _BackupActions(
                  repository: selected,
                  hasVersions:
                      (statsAsync?.asData?.value.totalSnapshots ?? 0) > 0,
                  embedded: embedded,
                ),
              ],
              if (!embedded && selected != null && recentAsync != null) ...[
                const SizedBox(height: 30),
                _RecentFilesSection(
                  filesAsync: recentAsync,
                  repository: selected,
                  onSeeAll: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const FilesScreen(),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 30),
              _SectionHeading(title: 'Your backups'),
              const SizedBox(height: 4),
              _RepositoryList(
                repositories: repositories,
                onOpen: (repository) =>
                    _openRepository(context, ref, repository),
              ),
            ],
            const SizedBox(height: 40),
          ],
        ),
      ),
    );
    return page;
  }

  Future<void> _openRepository(
    BuildContext context,
    WidgetRef ref,
    RepositoryConfig repository,
  ) async {
    ref.read(selectedRepositoryIdProvider.notifier).set(repository.id);
    await ref
        .read(repositoryConfigServiceProvider)
        .setSelectedRepositoryId(repository.id);
    if (!context.mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RepositoryDetailScreen(repository: repository),
      ),
    );
  }
}

class _ActivityRail extends ConsumerWidget {
  const _ActivityRail({required this.repository});

  final RepositoryConfig repository;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final feed = ref.watch(activityFeedProvider(repository));
    final latest = feed.value?.firstOrNull;
    final latestText = latest == null
        ? 'No activity yet'
        : '${latest.title} · ${_relativeDate(latest.time)}';
    return Row(
      children: [
        QuietIcon(
          latest == null
              ? 'history'
              : latest.bad
              ? 'circle-alert'
              : 'circle-check',
          size: 14,
          color: latest == null
              ? context.quietFaint
              : latest.bad
              ? Theme.of(context).colorScheme.error
              : context.quietInk,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            latestText,
            style: context.quietBodySm,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        QuietLink(
          label: 'Activity',
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => ActivityScreen(repository: repository),
            ),
          ),
        ),
      ],
    );
  }

  static String _relativeDate(DateTime value) {
    final local = value.toLocal();
    final now = DateTime.now();
    final sameDay =
        local.year == now.year &&
        local.month == now.month &&
        local.day == now.day;
    final time =
        '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
    return sameDay
        ? 'today $time'
        : '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
  }
}

class _HomeGreeting extends StatelessWidget {
  const _HomeGreeting({
    required this.hasBackups,
    required this.subtitle,
    required this.onAddBackup,
  });

  final bool hasBackups;
  final String subtitle;
  final VoidCallback onAddBackup;

  @override
  Widget build(BuildContext context) {
    final hour = DateTime.now().hour;
    final greeting = hour < 12
        ? 'Good morning'
        : hour < 18
        ? 'Good afternoon'
        : 'Good evening';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: context.quietInk,
                shape: BoxShape.circle,
              ),
              child: QuietIcon('user', size: 20, color: context.quietCanvas),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(greeting, style: context.quietBodySm),
                  const SizedBox(height: 2),
                  Text('Your files are protected', style: context.quietHint),
                ],
              ),
            ),
            IconButton(
              key: AppTestKeys.addRepository,
              tooltip: 'New backup',
              onPressed: onAddBackup,
              icon: const QuietIcon('plus', size: 22),
            ),
          ],
        ),
        const SizedBox(height: 22),
        Text('Backups', style: context.quietDisplay),
        const SizedBox(height: 6),
        Text(subtitle, style: context.quietBodySm),
      ],
    );
  }
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({required this.title, this.onSeeAll});

  final String title;
  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Text(title, style: context.quietTitle.copyWith(fontSize: 16)),
        ),
        if (onSeeAll != null) QuietLink(label: 'See all', onTap: onSeeAll),
      ],
    );
  }
}

class _BackupStatusCard extends StatelessWidget {
  const _BackupStatusCard({
    required this.repository,
    required this.statsAsync,
    required this.onRetry,
  });

  final RepositoryConfig repository;
  final AsyncValue<DashboardStats>? statsAsync;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final availability = RepositoryCapabilities.describe(repository);
    final stats = statsAsync?.value;
    final count = stats?.totalSnapshots;
    final hasVersions = count != null && count > 0;
    final loading = statsAsync?.isLoading ?? false;
    final failed = statsAsync?.hasError ?? false;
    final size = stats?.totalSizeBytes ?? 0;
    final status = !availability.isAvailable
        ? 'Unavailable in this app'
        : failed
        ? 'Status unavailable'
        : loading
        ? 'Checking backup…'
        : hasVersions
        ? 'All backed up'
        : 'No versions yet';
    final detail = !availability.isAvailable
        ? (availability.reason ?? 'Open this on the device that created it.')
        : failed
        ? 'Pull to refresh, or try again.'
        : loading
        ? 'Reading this backup…'
        : hasVersions
        ? _lastBackupLabel(stats?.daysSinceLastBackup)
        : 'Run a backup to create your first version.';
    final statusColor = !availability.isAvailable || failed
        ? Theme.of(context).colorScheme.error
        : hasVersions
        ? context.quietInk
        : context.quietFaint;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        border: Border.all(color: context.quietHair),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      repository.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.quietTitle.copyWith(fontSize: 13.5),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: statusColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 7),
                        Flexible(
                          child: Text(status, style: context.quietBodySm),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(detail, style: context.quietHint),
                    if (failed) ...[
                      const SizedBox(height: 4),
                      QuietLink(label: 'Try again', onTap: onRetry),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    count == null ? '—' : '$count',
                    style: context.quietDisplay.copyWith(
                      fontSize: 30,
                      height: 1,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    count == 1 ? 'version' : 'versions',
                    style: context.quietHint,
                  ),
                ],
              ),
            ],
          ),
          // An unknown size says nothing useful, so it is left out.
          if (size > 0) ...[
            const SizedBox(height: 14),
            Text(
              '${TransferFormatters.formatBytes(size)} protected',
              style: context.quietHint,
            ),
          ],
        ],
      ),
    );
  }
}

class _RecentFilesSection extends StatelessWidget {
  const _RecentFilesSection({
    required this.filesAsync,
    required this.repository,
    required this.onSeeAll,
  });

  final AsyncValue<List<RecentFile>> filesAsync;
  final RepositoryConfig repository;
  final VoidCallback onSeeAll;

  @override
  Widget build(BuildContext context) {
    final files = filesAsync.value ?? const <RecentFile>[];
    final showSkeleton = filesAsync.isLoading && files.isEmpty;
    if (!showSkeleton && files.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeading(
          title: 'Recent files',
          onSeeAll: files.isEmpty ? null : onSeeAll,
        ),
        const SizedBox(height: 8),
        if (showSkeleton)
          // Matches the card height, sized for the 12.5 / 11.5 px card text
          // when the file name wraps to two lines.
          const SizedBox(height: 112, child: _RecentFilesSkeleton())
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final cardWidth = constraints.maxWidth > 600
                  ? (constraints.maxWidth - 24) / 3
                  : 108.0;
              return SizedBox(
                height: 112,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: files.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 9),
                  itemBuilder: (context, index) => SizedBox(
                    width: cardWidth,
                    child: _RecentFileCard(
                      file: files[index],
                      repository: repository,
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}

class _RecentFileCard extends StatelessWidget {
  const _RecentFileCard({required this.file, required this.repository});

  final RecentFile file;
  final RepositoryConfig repository;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Open ${file.name}',
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => SnapshotBrowserScreen(
              snapshotID: file.snapshotId,
              password: repository.password,
              snapshotLabel: file.snapshotTime == null
                  ? _shortId(file.snapshotId)
                  : formatVersionTime(context, file.snapshotTime!),
              repository: repository,
            ),
          ),
        ),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            border: Border.all(color: context.quietHair),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: context.quietInk.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: QuietIcon(
                  _fileIcon(file.name),
                  size: 17,
                  color: context.quietMuted,
                ),
              ),
              const Spacer(),
              Text(
                file.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: context.quietLabel,
              ),
              const SizedBox(height: 3),
              Text(
                _recentMeta(file),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.quietHint,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RecentFilesSkeleton extends StatelessWidget {
  const _RecentFilesSkeleton();

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (var index = 0; index < 3; index++) ...[
          if (index > 0) const SizedBox(width: 9),
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                border: Border.all(color: context.quietHair),
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _DashboardSkeleton extends StatelessWidget {
  const _DashboardSkeleton();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          height: 142,
          decoration: BoxDecoration(
            border: Border.all(color: context.quietHair),
            borderRadius: BorderRadius.circular(16),
          ),
        ),
        const SizedBox(height: 30),
        const _RepositoryListSkeleton(),
      ],
    );
  }
}

String? _backupKind(RepositoryConfig repository) {
  switch (repository.type) {
    case 'local':
      return 'This device';
    case 'google':
      return 'Google Drive';
    case 'onedrive':
      return 'OneDrive';
    case 'sftp':
    case 'smb':
    case 'webdav':
      return 'Network folder';
    case 's3':
    case 'b2':
      return 'Cloud storage';
    default:
      return repository.remoteName.isEmpty ? 'Backup' : 'Cloud storage';
  }
}

String _rowSubtitle(
  RepositoryConfig repository,
  AsyncValue<DashboardStats>? statsAsync, {
  required bool isAvailable,
}) {
  if (!isAvailable) return 'Unavailable in this app';
  final kind = _backupKind(repository);
  if (statsAsync == null) return '$kind · Checking status…';
  return statsAsync.when(
    data: (stats) => '$kind · ${_statsSummary(stats)}',
    loading: () => '$kind · Checking status…',
    error: (_, _) => '$kind · Status unavailable',
  );
}

/// One plain status sentence for the Backup home header, built only from
/// data this screen already watches: repository availability and the selected
/// backup's stats.
String _headerSubtitle(
  List<RepositoryConfig> repositories,
  AsyncValue<DashboardStats>? statsAsync, {
  required bool selectedIsAvailable,
}) {
  var attention = repositories
      .where(
        (repository) =>
            !RepositoryCapabilities.describe(repository).isAvailable,
      )
      .length;
  if (selectedIsAvailable && (statsAsync?.hasError ?? false)) attention++;
  if (attention > 0) {
    return '$attention ${attention == 1 ? 'backup needs' : 'backups need'} '
        'attention';
  }
  // Healthy: just the count. The status card below says how the selected
  // backup is doing; repeating it here said the same thing three times.
  final count = repositories.length;
  return '$count ${count == 1 ? 'backup' : 'backups'}';
}

String _statsSummary(DashboardStats stats) {
  if (stats.totalSnapshots == 0) return 'No versions yet';
  final count = stats.totalSnapshots;
  return '$count ${count == 1 ? 'version' : 'versions'} · '
      '${_lastBackupLabel(stats.daysSinceLastBackup)}';
}

String _lastBackupLabel(int? days) {
  if (days == null || days < 0) return 'No backups yet';
  if (days == 0) return 'Today';
  if (days == 1) return 'Yesterday';
  return '${days}d ago';
}

String _shortId(String id) => id.length >= 8 ? id.substring(0, 8) : id;

String _recentMeta(RecentFile file) {
  final size = TransferFormatters.formatBytes(file.sizeBytes);
  final date = file.modifiedAt;
  if (date == null) return size;
  final days = DateTime.now().difference(date).inDays;
  final when = days <= 0
      ? 'Today'
      : days == 1
      ? 'Yesterday'
      : '${days}d ago';
  return '$size · $when';
}

String _fileIcon(String name) {
  final ext = name.contains('.')
      ? name.substring(name.lastIndexOf('.') + 1).toLowerCase()
      : '';
  if (const {'png', 'jpg', 'jpeg', 'gif', 'webp', 'heic'}.contains(ext)) {
    return 'image';
  }
  if (const {'zip', 'tar', 'gz', 'bz2', 'xz', '7z', 'rar'}.contains(ext)) {
    return 'folder-archive';
  }
  if (const {
    'txt',
    'md',
    'log',
    'csv',
    'json',
    'yaml',
    'yml',
    'xml',
    'pdf',
  }.contains(ext)) {
    return 'file-text';
  }
  return 'file';
}

String? _resolveRepositorySelection(
  List<RepositoryConfig> repositories,
  String? currentId,
  String? storedId,
) {
  RepositoryConfig? resolveUsable(String? id) {
    if (id == null || id.trim().isEmpty) return null;
    for (final repository in repositories) {
      final availability = RepositoryCapabilities.describe(repository);
      if (repository.id == id && availability.isAvailable) {
        return repository;
      }
    }
    return null;
  }

  final currentRepository = resolveUsable(currentId);
  if (currentRepository != null) return currentRepository.id;

  final storedRepository = resolveUsable(storedId);
  if (storedRepository != null) return storedRepository.id;

  return RepositoryCapabilities.firstUsableRepository(repositories)?.id;
}

class _RepositoryList extends StatelessWidget {
  const _RepositoryList({required this.repositories, required this.onOpen});

  final List<RepositoryConfig> repositories;
  final ValueChanged<RepositoryConfig> onOpen;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (final repository in repositories)
          _RepositoryRow(
            repository: repository,
            onOpen: () => onOpen(repository),
          ),
        // QuietRow draws the hairline above each row; close the list with one
        // bottom hairline so it reads as a single group.
        Container(height: 1, color: context.quietHair),
      ],
    );
  }
}

class _RepositoryRow extends ConsumerWidget {
  const _RepositoryRow({required this.repository, required this.onOpen});

  final RepositoryConfig repository;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final availability = RepositoryCapabilities.describe(repository);
    final isAvailable = availability.isAvailable;
    final isRouteCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    final statsAsync = isRouteCurrent && isAvailable
        ? ref.watch(repositoryStatsProvider(repository))
        : null;
    final isLocal = repository.type == 'local';
    final unavailableReason = availability.reason;
    final kind = _backupKind(repository);

    void handleTap() {
      if (isAvailable) {
        onOpen();
        return;
      }
      if (unavailableReason == null || unavailableReason.isEmpty) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(unavailableReason)));
    }

    final semanticsLabel = isAvailable
        ? 'Open ${repository.name}, $kind'
        : '${repository.name}, unavailable. '
              '${unavailableReason ?? 'Tap for availability details.'}';

    return Semantics(
      button: true,
      excludeSemantics: true,
      label: semanticsLabel,
      onTap: handleTap,
      child: Opacity(
        opacity: isAvailable ? 1 : 0.74,
        child: QuietRow(
          title: repository.name,
          subtitle: _rowSubtitle(
            repository,
            statsAsync,
            isAvailable: isAvailable,
          ),
          leading: RoleIcon(
            isLocal ? QuietRole.device : QuietRole.cloud,
            size: 22,
          ),
          onTap: handleTap,
        ),
      ),
    );
  }
}

class _RepositoryListSkeleton extends StatelessWidget {
  const _RepositoryListSkeleton();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (var index = 0; index < 3; index++)
          Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(vertical: 14),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: context.quietHair)),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 26,
                  child: Center(
                    child: Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        color: context.quietHair,
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _SkeletonBar(width: index.isEven ? 184 : 148),
                      const SizedBox(height: 8),
                      const _SkeletonBar(width: 116, height: 10),
                    ],
                  ),
                ),
              ],
            ),
          ),
        Container(height: 1, color: context.quietHair),
      ],
    );
  }
}

class _SkeletonBar extends StatelessWidget {
  const _SkeletonBar({required this.width, this.height = 12});

  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: context.quietHair,
        borderRadius: BorderRadius.circular(4),
      ),
    );
  }
}

/// "Back up now", the plan, and the per-location rows on the Backup tab.
///
/// With a plan, "Back up now" backs up its folders in one tap. Without one,
/// it asks what to back up first. Recover only appears once a version exists.
class _BackupActions extends ConsumerWidget {
  const _BackupActions({
    required this.repository,
    required this.hasVersions,
    required this.embedded,
  });

  final RepositoryConfig repository;
  final bool hasVersions;
  final bool embedded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final policy = ref.watch(backupPolicyProvider(repository.id)).asData?.value;
    final hasPlan = policy != null && hasBackupPlan(policy);
    final available = RepositoryCapabilities.describe(repository).isAvailable;

    void push(Widget screen) =>
        Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => screen));

    Future<void> backUpNow() async {
      if (!hasPlan) {
        push(BackupPlanScreen(repository: repository, backUpWhenSaved: true));
        return;
      }
      final messenger = ScaffoldMessenger.of(context);
      final queue = ref.read(syncJobQueueProvider);
      await queue.triggerManualJob(
        repositoryId: repository.id,
        mode: SyncMode.backup,
      );
      final latest = (await queue.getJobHistory(limit: 1)).firstOrNull;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            latest?.errorMessage == null
                ? 'Backup started.'
                : "The backup didn't start. Check the backup plan.",
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        QuietPrimaryButton(
          label: hasPlan || hasVersions
              ? 'Back up now'
              : 'Choose what to back up',
          onPressed: available ? backUpNow : null,
        ),
        BackupQueuePanel(compact: true, repositoryId: repository.id),
        if (embedded) ...[
          const SizedBox(height: 22),
          // Name it: "This backup" is ambiguous once there are several.
          QuietSectionLabel(repository.name),
          QuietRow(
            title: 'Backup plan',
            subtitle: policy == null
                ? null
                : backupPlanSummary(policy) ??
                      'Choose what to back up and how often',
            onTap: () => push(BackupPlanScreen(repository: repository)),
          ),
          QuietRow(
            title: 'One-time backup',
            subtitle: 'Pick folders and options for a single run',
            onTap: available
                ? () => push(BackupScreen(repository: repository))
                : null,
          ),
          if (hasVersions)
            QuietRow(
              title: 'Recover files',
              subtitle: 'Choose a version and a destination',
              onTap: () => push(RestoreScreen(repository: repository)),
            ),
          QuietRow(
            title: 'Sync',
            subtitle: 'Folder sync, conflicts and activity',
            onTap: () => push(SyncHomeScreen(repository: repository)),
          ),
        ],
      ],
    );
  }
}
