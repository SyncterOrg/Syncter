import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/notifications/root_navigator_key.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../account/application/workspace_admin_providers.dart';
import '../../account/data/workspace_admin_models.dart';
import '../../account/presentation/restore_approval_screens.dart';
import '../application/backup_places.dart';
import '../application/file_actions_controller.dart';
import '../application/files_clock.dart';
import '../application/files_providers.dart';
import '../domain/backup_versions.dart';
import '../domain/file_actions.dart';
import '../domain/folder_path.dart';
import '../domain/location_models.dart';
import '../../dashboard/domain/repository_config.dart';
import 'destination_picker.dart';
import 'files_errors.dart';
import 'files_file_actions.dart';
import 'files_format.dart';

/// What the restore sheet hands back: the choice and where it goes.
typedef _RestorePick = ({RestoreChoice choice, String dest, String? current});

/// Asks what to do with one backup item, then queues the restore. When the
/// item is live on this device, "Next to the current file" and "Replace the
/// current file" (or folder) are offered; otherwise only "Choose a folder" can
/// be picked.
Future<void> showRestoreVersionDialog(
  BuildContext context,
  WidgetRef ref, {
  required RepositoryConfig repository,
  required FileEntry entry,
  DateTime? versionTime,
}) async {
  final live = await ref.read(backupLiveItemProvider(entry.id).future);
  if (!context.mounted) return;
  final pick = await showToneSheet<_RestorePick>(
    context,
    title: 'Restore “${entry.name}”',
    subtitle: versionTime == null
        ? 'From ${repository.name} backup'
        : 'From ${dayMonth(versionTime)} · ${repository.name} backup',
    builder: (sheetContext) =>
        _RestoreChoices(entry: entry, versionTime: versionTime, live: live),
  );
  if (pick == null || !context.mounted) return;
  // From here on the restore is asked for. It also starts, or says why not, when
  // the person goes on to another folder meanwhile.
  final container = ProviderScope.containerOf(context, listen: false);
  try {
    // Refused before the approval is asked for: a one-time approval is spent
    // when it is given.
    await container
        .read(fileActionsControllerProvider.notifier)
        .checkTransfer(entry: entry, destFolderId: pick.dest, move: false);
    final workspaceId = await container.read(
      backupWorkspaceIdProvider(repository.id).future,
    );
    final transfers = container.read(transfersServiceProvider);
    if (workspaceId.isNotEmpty) {
      await transfers.checkRestore(
        id: entry.id,
        dest: pick.dest,
        choice: pick.choice,
        current: pick.current,
      );
      // The approval has its own page, which opens from this one.
      if (!context.mounted) throw const LocationsException('PAGE_LEFT', '');
      final approved = await requireRestoreApproval(
        context,
        ref,
        workspaceId: workspaceId,
        details: RestoreRequestDetails(
          backupId: repository.id,
          backupName: repository.name,
          scope: 'restore',
          versionAt: versionTime,
          paths: [snapshotItemPath(entry.id)],
          itemCount: 1,
        ),
      );
      if (!approved) {
        if (context.mounted) return;
        throw const LocationsException('PAGE_LEFT', '');
      }
    }
    await transfers.addRestore(
      id: entry.id,
      dest: pick.dest,
      choice: pick.choice,
      current: pick.current,
    );
    final place = context.mounted ? context : rootToastAnchorKey.currentContext;
    if (place != null && place.mounted) {
      showToneToast(
        place,
        message: 'Restore added to Transfers',
        sub: entry.name,
      );
    }
  } catch (error) {
    debugPrint('[BackupRestore] failed: ${error.runtimeType}');
    showFilesError(context.mounted ? context : null, error);
  }
}

class _RestoreChoices extends ConsumerStatefulWidget {
  const _RestoreChoices({
    required this.entry,
    required this.versionTime,
    required this.live,
  });

  final FileEntry entry;
  final DateTime? versionTime;
  final LiveItem? live;

  @override
  ConsumerState<_RestoreChoices> createState() => _RestoreChoicesState();
}

class _RestoreChoicesState extends ConsumerState<_RestoreChoices> {
  late final LiveItem? _live = widget.live;
  late RestoreChoice _choice = _live == null
      ? RestoreChoice.folder
      : RestoreChoice.next;
  FolderPath? _folder;

  /// The name a restore next to the current file gets: "name (date).ext".
  String get _savedAs {
    final name = widget.entry.name;
    final dot = name.lastIndexOf('.');
    final stem = dot > 0 ? name.substring(0, dot) : name;
    final ext = dot > 0 ? name.substring(dot) : '';
    final now = ref.read(filesClockProvider)();
    final when = widget.versionTime ?? now;
    return '$stem (${restoreDate(when, now)})$ext';
  }

  Future<void> _chooseFolder() async {
    final folder = await pickDestinationFolder(context, title: 'Restore to');
    if (folder != null && mounted) {
      setState(() {
        _folder = folder;
        _choice = RestoreChoice.folder;
      });
    }
  }

  void _restore() {
    final pick = switch (_choice) {
      RestoreChoice.next => (
        choice: RestoreChoice.next,
        dest: parentLocationId(_live!.id),
        current: null,
      ),
      RestoreChoice.replace => (
        choice: RestoreChoice.replace,
        dest: parentLocationId(_live!.id),
        current: _live.id,
      ),
      RestoreChoice.folder => (
        choice: RestoreChoice.folder,
        dest: _folder!.locationId,
        current: null,
      ),
    };
    Navigator.of(context).pop<_RestorePick>(pick);
  }

  @override
  Widget build(BuildContext context) {
    final canRestore = _choice != RestoreChoice.folder || _folder != null;
    final current = (_live?.isFolder ?? widget.entry.isFolder)
        ? 'folder'
        : 'file';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneGroupCard(
          children: [
            _ChoiceRow(
              title: 'Next to the current $current',
              subtitle: 'Saved as “$_savedAs”. Nothing overwritten.',
              selected: _choice == RestoreChoice.next,
              enabled: _live != null,
              onTap: () => setState(() => _choice = RestoreChoice.next),
            ),
            _ChoiceRow(
              title: 'Replace the current $current',
              subtitle: 'The current $current goes to the Trash first.',
              selected: _choice == RestoreChoice.replace,
              enabled: _live != null,
              onTap: () => setState(() => _choice = RestoreChoice.replace),
            ),
            _ChoiceRow(
              title: 'Choose a folder…',
              selected: _choice == RestoreChoice.folder,
              enabled: true,
              onTap: _chooseFolder,
            ),
          ],
        ),
        if (_folder != null) ...[
          const SizedBox(height: 8),
          ToneListRow(
            title: _folder!.crumbs.map((c) => c.title).join(' > '),
            leading: const ToneRowGlyph('folder'),
            trailingChevron: true,
            onTap: _chooseFolder,
          ),
        ],
        const SizedBox(height: 16),
        ToneButton(
          label: 'Restore',
          expand: true,
          onPressed: canRestore ? _restore : null,
        ),
        const SizedBox(height: 8),
        ToneButton(
          label: 'Not now',
          kind: ToneButtonKind.secondary,
          expand: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({
    required this.title,
    required this.selected,
    required this.enabled,
    required this.onTap,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ToneListRow(
      title: title,
      subtitle: subtitle,
      titleColor: enabled ? null : context.mono.subtle,
      leading: Icon(
        selected ? Icons.radio_button_checked : Icons.radio_button_off,
        size: 18,
        color: enabled ? context.mono.accent : context.mono.subtle,
      ),
      trailingChevron: false,
      onTap: enabled ? onTap : null,
    );
  }
}

/// The Find all versions list of one item, opened as a sheet. [onOpenFolder]
/// opens a folder at a version.
Future<void> showFindVersions(
  BuildContext context,
  WidgetRef ref, {
  required FileEntry entry,
  required RepositoryConfig repository,
  required FolderPath parent,
  required ValueChanged<FolderPath> onOpenFolder,
  required bool desktop,
}) {
  return showToneSheet<void>(
    context,
    title: 'Find all versions',
    subtitle: entry.name,
    builder: (_) => _FindVersions(
      entry: entry,
      repository: repository,
      parent: parent,
      onOpenFolder: onOpenFolder,
      desktop: desktop,
    ),
  );
}

enum _VersionAction { preview, browse, restore }

class _FindVersions extends ConsumerStatefulWidget {
  const _FindVersions({
    required this.entry,
    required this.repository,
    required this.parent,
    required this.onOpenFolder,
    required this.desktop,
  });

  final FileEntry entry;
  final RepositoryConfig repository;
  final FolderPath parent;
  final ValueChanged<FolderPath> onOpenFolder;
  final bool desktop;

  @override
  ConsumerState<_FindVersions> createState() => _FindVersionsState();
}

class _FindVersionsState extends ConsumerState<_FindVersions> {
  late final String _requestId =
      'versions-${DateTime.now().microsecondsSinceEpoch}';
  late final Future<FoundVersions> _versions;
  Timer? _poll;
  VersionsProgress _progress = const VersionsProgress();

  @override
  void initState() {
    super.initState();
    final service = ref.read(backupVersionsServiceProvider);
    _versions = service.versions(id: widget.entry.id, requestId: _requestId);
    _poll = Timer.periodic(const Duration(milliseconds: 300), (_) {
      service
          .progress()
          .then((progress) {
            if (mounted) setState(() => _progress = progress);
          })
          .catchError((Object error) {
            debugPrint(
              '[BackupVersions] progress failed: ${error.runtimeType}',
            );
          });
    });
    _versions.whenComplete(() {
      _poll?.cancel();
      _poll = null;
    }).ignore();
    _stop = () =>
        unawaited(service.cancel(_requestId).catchError((Object _) {}));
  }

  @override
  void dispose() {
    // Still polling means still scanning; nobody waits for the answer now.
    if (_poll != null) _stop();
    _poll?.cancel();
    super.dispose();
  }

  /// Ends the scan. Also runs while the sheet goes away, when `ref` is gone.
  late final VoidCallback _stop;

  /// Shows a file: a picture here, any other type in the system app.
  void _view(FileEntry entry) {
    final show = isPreviewable(entry.name) ? previewFileFlow : openFileFlow;
    unawaited(show(context, ref, entry, placeTitle: widget.parent.place.title));
  }

  void _run(BackupVersion version, _VersionAction action) {
    final name = widget.entry.name;
    switch (action) {
      case _VersionAction.preview when !version.isFolder:
        _view(
          FileEntry(
            id: version.id,
            name: name,
            path: '',
            isFolder: false,
            size: version.size,
            modified: version.modified,
          ),
        );
      case _VersionAction.preview:
      case _VersionAction.browse:
        final at = pathAtSnapshot(widget.parent, version.snapshot);
        widget.onOpenFolder(
          version.isFolder
              ? at.child(FolderRef(id: version.id, title: name))
              : at,
        );
        if (Navigator.of(context).canPop()) Navigator.of(context).pop();
      case _VersionAction.restore:
        unawaited(
          showRestoreVersionDialog(
            context,
            ref,
            repository: widget.repository,
            entry: FileEntry(
              id: version.id,
              name: name,
              path: '',
              isFolder: version.isFolder,
              size: version.size,
              modified: version.modified,
            ),
            versionTime: version.time,
          ),
        );
    }
  }

  Future<void> _showActions(
    BackupVersion version,
    List<BackupVersion> all,
    int index,
  ) async {
    final action = await showToneSheet<_VersionAction>(
      context,
      title: _versionTitle(context, version, ref.read(filesClockProvider)()),
      subtitle: _versionSubtitle(version, index, all.length),
      builder: (sheetContext) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ToneListRow(
            title: 'Preview',
            leading: const ToneRowGlyph('eye'),
            trailingChevron: false,
            onTap: () => Navigator.of(sheetContext).pop(_VersionAction.preview),
          ),
          ToneListRow(
            title: 'Browse this version',
            leading: const ToneRowGlyph('folder-open'),
            trailingChevron: false,
            onTap: () => Navigator.of(sheetContext).pop(_VersionAction.browse),
          ),
          ToneListRow(
            title: 'Restore',
            leading: const ToneRowGlyph('rotate-ccw'),
            trailingChevron: false,
            onTap: () => Navigator.of(sheetContext).pop(_VersionAction.restore),
          ),
        ],
      ),
    );
    if (action != null && mounted) _run(version, action);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<FoundVersions>(
      future: _versions,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return _scanning(context);
        }
        final error = snapshot.error;
        if (error != null) {
          final stopped =
              error is LocationsException && error.code == 'CANCELLED';
          return Text(
            stopped
                ? 'Scan stopped.'
                : "Couldn't find the versions of this item.",
            style: context.toneBody,
          );
        }
        final (:versions, :unreadable) = snapshot.requireData;
        final unreadableNote = switch (unreadable) {
          0 => null,
          1 => "1 version of this backup can't be read, so it is not listed.",
          _ =>
            "$unreadable versions of this backup can't be read, so they are "
                'not listed.',
        };
        final live = ref
            .watch(backupLiveItemProvider(widget.entry.id))
            .asData
            ?.value;
        if (versions.isEmpty && live == null) {
          return Text(
            ['No versions found.', ?unreadableNote].join(' '),
            style: context.toneBody,
          );
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ToneGroupCard(
              children: [
                if (live != null) _currentRow(context, live),
                for (var i = 0; i < versions.length; i++)
                  _versionRow(context, versions, i),
              ],
            ),
            if (unreadableNote != null) ...[
              const SizedBox(height: 12),
              Text(unreadableNote, style: context.toneCaption),
            ],
            if (widget.desktop) ...[
              const SizedBox(height: 12),
              Text(
                'Preview opens that version read-only. Browse this version '
                'opens its folder at that point in time.',
                style: context.toneCaption,
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _scanning(BuildContext context) {
    final progress = _progress.total > 0
        ? 'Scanning versions · ${_progress.scanned} of ${_progress.total}'
        : 'Scanning versions…';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(progress, style: context.toneBody),
        const SizedBox(height: 12),
        ToneButton(
          label: 'Stop',
          kind: ToneButtonKind.secondary,
          onPressed: _stop,
        ),
      ],
    );
  }

  /// The "Today · Current" row: the live file on this device, with its time
  /// and size. It offers no restore, since it is the file itself.
  Widget _currentRow(BuildContext context, LiveItem live) {
    final name = widget.entry.name;
    final isFolder = live.isFolder;
    void preview() => _view(
      FileEntry(
        id: live.id,
        name: name,
        path: '',
        isFolder: false,
        size: live.size,
        modified: live.modified,
      ),
    );
    // A file opens the folder that holds it; a folder opens itself.
    void browse() {
      widget.onOpenFolder(
        FolderPath([
          isFolder
              ? FolderRef(id: live.id, title: name)
              : FolderRef(
                  id: parentLocationId(live.id),
                  title: widget.parent.place.title,
                ),
        ]),
      );
      if (Navigator.of(context).canPop()) Navigator.of(context).pop();
    }

    final modified = live.modified;
    final title = ToneListRow(
      title: modified == null
          ? 'Today · Current'
          : _timeTitle(context, modified, ref.read(filesClockProvider)()),
      subtitle: isFolder ? 'Current' : '${formatFileSize(live.size)} · Current',
      leading: const ToneRowGlyph('history'),
      trailingChevron: !widget.desktop,
      onTap: widget.desktop ? null : (isFolder ? browse : preview),
    );
    if (!widget.desktop) return title;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        title,
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (!isFolder)
                ToneButton(
                  label: 'Preview',
                  kind: ToneButtonKind.secondary,
                  compact: true,
                  onPressed: preview,
                ),
              ToneButton(
                label: 'Browse this version',
                kind: ToneButtonKind.secondary,
                compact: true,
                onPressed: browse,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _versionRow(
    BuildContext context,
    List<BackupVersion> versions,
    int index,
  ) {
    final version = versions[index];
    final title = ToneListRow(
      title: _versionTitle(context, version, ref.read(filesClockProvider)()),
      subtitle: _versionSubtitle(version, index, versions.length),
      leading: const ToneRowGlyph('history'),
      trailingChevron: !widget.desktop,
      onTap: widget.desktop
          ? null
          : () => _showActions(version, versions, index),
    );
    if (!widget.desktop) return title;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        title,
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ToneButton(
                label: 'Preview',
                kind: ToneButtonKind.secondary,
                compact: true,
                onPressed: () => _run(version, _VersionAction.preview),
              ),
              ToneButton(
                label: 'Browse this version',
                kind: ToneButtonKind.secondary,
                compact: true,
                onPressed: () => _run(version, _VersionAction.browse),
              ),
              ToneButton(
                label: 'Restore',
                kind: ToneButtonKind.secondary,
                compact: true,
                onPressed: () => _run(version, _VersionAction.restore),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

const _months = [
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

/// "2 Nov", the day and month the restore copy uses.
String dayMonth(DateTime time) {
  final local = time.toLocal();
  return '${local.day} ${_months[local.month - 1]}';
}

/// The date in a restored item's name: "28 Nov", with the year added when the
/// version is not from [now]'s year ("28 Nov 2025").
String restoreDate(DateTime time, DateTime now) {
  final local = time.toLocal();
  final day = dayMonth(local);
  return local.year == now.year ? day : '$day ${local.year}';
}

String _versionTitle(
  BuildContext context,
  BackupVersion version,
  DateTime now,
) => _timeTitle(context, version.time, now);

/// "Today, 09:41": the day relative to [now], then the time of day.
String _timeTitle(BuildContext context, DateTime time, DateTime now) {
  final local = time.toLocal();
  final day = formatEntryDate(local, now: now);
  final clock = MaterialLocalizations.of(context)
      .formatTimeOfDay(TimeOfDay.fromDateTime(local));
  return '$day, $clock';
}

String _versionSubtitle(BackupVersion version, int index, int count) {
  final status = versionStatus(index, count);
  final size = version.isFolder ? 'Folder' : formatFileSize(version.size);
  return '$size · $status';
}
