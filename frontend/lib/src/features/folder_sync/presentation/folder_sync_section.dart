import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../folder_sync/application/folder_sync_runner.dart';
import '../data/sync_pair_service.dart';
import '../domain/sync_endpoint.dart';
import '../domain/sync_enums.dart';
import '../domain/sync_pair.dart';
import 'folder_sync_pair_detail_screen.dart';
import 'folder_sync_pair_edit_screen.dart';

class FolderSyncSection extends ConsumerWidget {
  const FolderSyncSection({super.key, required this.repository});

  final RepositoryConfig repository;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (kIsWeb) {
      return const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          QuietSectionLabel('Folder sync'),
          QuietEmptyState(
            title: 'Available in the native app',
            body:
                'Folder sync needs a direct FFI backend connection. The browser '
                'build can browse and restore, but cannot run a sync pair yet.',
          ),
        ],
      );
    }
    final service = ref.watch(syncPairServiceProvider);

    return StreamBuilder<List<SyncPair>>(
      stream: service.watchForRepository(repository.id),
      builder: (context, snapshot) {
        final pairs = snapshot.data ?? const <SyncPair>[];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(child: QuietSectionLabel('Folder sync')),
                QuietLink(
                  label: 'New pair',
                  onTap: () => _openEditor(context, ref),
                ),
              ],
            ),
            if (pairs.isEmpty)
              const QuietEmptyState(
                title: 'No folder sync pairs',
                body:
                    'Mirror a working folder to this repository\'s backend '
                    'without sending file data through Syncter cloud.',
              )
            else
              for (final pair in pairs)
                _PairRow(
                  pair: pair,
                  onTap: () => _openDetail(context, ref, pair),
                  onRun: () => _run(context, ref, pair),
                  onCancel: () => _cancel(context, ref, pair),
                ),
          ],
        );
      },
    );
  }

  Future<void> _openEditor(BuildContext context, WidgetRef ref) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FolderSyncPairEditScreen(repository: repository),
      ),
    );
  }

  Future<void> _openDetail(
    BuildContext context,
    WidgetRef ref,
    SyncPair pair,
  ) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            FolderSyncPairDetailScreen(pair: pair, repository: repository),
      ),
    );
  }

  Future<void> _run(BuildContext context, WidgetRef ref, SyncPair pair) async {
    try {
      await ref.read(folderSyncRunnerProvider).start(pair.id);
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Sync started.')));
      }
    } on FolderSyncException catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    }
  }

  Future<void> _cancel(
    BuildContext context,
    WidgetRef ref,
    SyncPair pair,
  ) async {
    try {
      await ref.read(folderSyncRunnerProvider).cancel(pair.id);
    } on Object catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }
}

class _PairRow extends StatelessWidget {
  const _PairRow({
    required this.pair,
    required this.onTap,
    required this.onRun,
    required this.onCancel,
  });

  final SyncPair pair;
  final VoidCallback onTap;
  final VoidCallback onRun;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final running =
        pair.status == SyncPairStatus.syncing ||
        pair.status == SyncPairStatus.scanning;
    final source = pair.sources.isEmpty
        ? '—'
        : _endpointLabel(pair.sources.first);
    final destination = pair.destinations.isEmpty
        ? '—'
        : _endpointLabel(pair.destinations.first);

    return QuietRow(
      title: pair.name,
      subtitle:
          '$source → $destination\n${pair.mode.label} · ${_statusLabel(pair)}',
      leading: Icon(
        Icons.sync_alt_rounded,
        size: 18,
        color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.55),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: running ? 'Cancel' : 'Run now',
            onPressed: running ? onCancel : onRun,
            icon: Icon(
              running ? Icons.stop_rounded : Icons.play_arrow_rounded,
              size: 20,
            ),
          ),
          const QuietGlyph('chevron-right', size: 15),
        ],
      ),
      onTap: onTap,
    );
  }

  static String _endpointLabel(SyncEndpoint endpoint) {
    final path = endpoint.localPath ?? endpoint.path;
    return endpoint.kind == 'local' ? path : 'backend: $path';
  }

  static String _statusLabel(SyncPair pair) {
    return switch (pair.status) {
      SyncPairStatus.idle => 'Up to date',
      SyncPairStatus.scanning => 'Scanning',
      SyncPairStatus.syncing => 'Syncing',
      SyncPairStatus.verifying => 'Verifying',
      SyncPairStatus.paused => 'Paused',
      SyncPairStatus.offline => 'Offline',
      SyncPairStatus.conflict => 'Conflict',
      SyncPairStatus.needsResync => 'Needs resync',
      SyncPairStatus.error => 'Error',
      SyncPairStatus.disabled => 'Disabled',
    };
  }
}

extension on SyncMode {
  String get label => switch (this) {
    SyncMode.copy => 'Copy',
    SyncMode.mirror => 'Mirror',
    SyncMode.move => 'Move',
    SyncMode.twoWay => 'Two-way',
  };
}
