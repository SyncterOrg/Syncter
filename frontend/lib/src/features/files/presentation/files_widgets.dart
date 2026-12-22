import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../snapshot_browser/presentation/files_screen.dart';
import '../application/backup_places.dart';
import '../domain/backup_versions.dart';
import '../domain/folder_path.dart';
import '../domain/places.dart';
import 'files_action_sheets.dart';
import 'files_errors.dart';

/// A place row. Backups open in Files at their newest version, sync pairs
/// open as merged folders, and folders go to [onOpenFolder].
class PlaceRow extends ConsumerWidget {
  const PlaceRow({
    super.key,
    required this.item,
    required this.group,
    required this.onOpenFolder,
    this.compact = false,
    this.selected = false,
  });

  final PlaceItem item;
  final PlaceGroup group;
  final ValueChanged<FolderPath> onOpenFolder;
  final bool compact;
  final bool selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final target = item.target;
    final row = _row(
      context,
      onTap: () {
        switch (target) {
          case FolderTarget(:final path):
            onOpenFolder(path);
          case BackupTarget(:final repository):
            unawaited(_openBackup(context, ref, repository, onOpenFolder));
          case ClosedTarget():
            unawaited(
              openClosedPlace(
                context,
                ref,
                item: item,
                onOpenFolder: onOpenFolder,
              ),
            );
          case UnbrowsableTarget():
            onOpenFolder(
              FolderPath([
                FolderRef(id: 'unavailable:${item.key}', title: item.title),
              ]),
            );
        }
      },
    );
    if (!placeHasMenu(item, group)) return row;
    void menu([Offset? at]) => unawaited(
      placeMenuFlow(context, ref, item: item, group: group, anchor: at),
    );
    return GestureDetector(
      onLongPress: menu,
      onSecondaryTapUp: (details) => menu(details.globalPosition),
      child: row,
    );
  }

  /// Opens a backup in Files at its newest version. The web has no engine
  /// versions, so it keeps the snapshot browser.
  Future<void> _openBackup(
    BuildContext context,
    WidgetRef ref,
    RepositoryConfig repository,
    ValueChanged<FolderPath> onOpenFolder,
  ) async {
    if (kIsWeb) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => BackupFilesScreen(repository: repository),
        ),
      );
      return;
    }
    try {
      final snapshots = await ref.read(
        repositorySnapshotsProvider(repository).future,
      );
      if (!context.mounted) return;
      if (snapshots.isEmpty) {
        showToneToast(context, message: 'No versions found.');
        return;
      }
      final token = await ref
          .read(backupVersionsServiceProvider)
          .backupToken(repository.id);
      if (!context.mounted) return;
      if (token.isEmpty) {
        showToneToast(context, message: "Couldn't open this backup in Files.");
        return;
      }
      onOpenFolder(
        FolderPath([
          FolderRef(
            id: snapshotRootId(token, snapshots.first.id),
            title: repository.name,
          ),
        ]),
      );
    } catch (error) {
      debugPrint('[FilesBackups] open in Files failed: ${error.runtimeType}');
      showFilesError(context, error);
    }
  }

  Widget _row(BuildContext context, {required VoidCallback onTap}) {
    if (compact) {
      return InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? context.mono.soft : null,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              QuietIcon(_iconName, size: 16),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  item.title,
                  style: context.toneBody,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      );
    }
    return ToneListRow(
      title: item.title,
      subtitle: item.subtitle,
      leading: ToneRowGlyph(_iconName),
      onTap: onTap,
    );
  }

  String get _iconName => switch (group) {
    PlaceGroup.connections => 'cloud',
    PlaceGroup.backups => 'laptop',
    PlaceGroup.syncPairs => 'arrow-left-right',
    _ => 'folder',
  };
}

/// Empty and error states shared by the places list and folder pages.
class FilesMessage extends StatelessWidget {
  const FilesMessage({
    super.key,
    required this.subject,
    required this.title,
    required this.body,
    this.actionLabel,
    this.onAction,
  });

  final ToneIllustrationSubject subject;
  final String title;
  final String body;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: ToneEmptyState(
          subject: subject,
          title: title,
          body: body,
          actionLabel: actionLabel,
          onAction: onAction,
        ),
      ),
    );
  }
}

/// "Open in the desktop or mobile app": the web fallback for places the web
/// cannot browse.
class FilesWebFallback extends StatelessWidget {
  const FilesWebFallback({super.key, required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    return FilesMessage(
      subject: ToneIllustrationSubject.files,
      title: 'Open in the desktop or mobile app',
      body: 'Browsing $name needs the Syncter desktop or mobile app.',
    );
  }
}
