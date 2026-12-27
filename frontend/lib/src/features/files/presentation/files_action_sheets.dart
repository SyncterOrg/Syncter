import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/platform/folder_access.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_button.dart';
import '../../../core/widgets/tone/tone_field.dart';
import '../../../core/widgets/tone/tone_hold_button.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_toast.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../application/file_actions_controller.dart';
import '../application/files_place_roots.dart';
import '../application/files_preferences.dart';
import '../application/files_providers.dart';
import '../application/place_sections.dart';
import '../domain/file_actions.dart';
import '../domain/folder_path.dart';
import '../domain/location_models.dart';
import '../domain/places.dart';
import 'files_batch.dart';
import 'files_errors.dart';
import 'files_file_actions.dart';

/// Key of the name sheet's field (tests).
const filesNameFieldKey = ValueKey<String>('files.name-field');

/// Adds a folder on this device as a place. The folder itself is never
/// changed.
Future<void> addFolderOnDevice(BuildContext context, WidgetRef ref) async {
  if (!await fileAccessAllowed(context, ref)) return;
  final path = await ref.read(folderPickerProvider)();
  if (path == null || path.trim().isEmpty || !context.mounted) return;
  await _addPickedFolder(context, ref, path);
}

/// Opens a standard folder that the system keeps closed, once the person picks
/// it. Another folder picked there is added as a place.
Future<void> openClosedPlace(
  BuildContext context,
  WidgetRef ref, {
  required PlaceItem item,
  required ValueChanged<FolderPath> onOpenFolder,
}) async {
  final target = item.target;
  if (target is! ClosedTarget) return;
  final picked = await ref.read(closedFolderPickerProvider)(target.root);
  if (picked == null || picked.trim().isEmpty || !context.mounted) return;
  if (!p.equals(picked, target.root)) {
    return _addPickedFolder(context, ref, picked);
  }
  unawaited(ref.read(folderAccessServiceProvider).remember(picked));
  unawaited(ref.read(continueTransfersProvider)());
  ref.invalidate(placeSectionsProvider);
  ref.invalidate(localPlaceRootsProvider);
  onOpenFolder(FolderPath([FolderRef(id: item.key, title: item.title)]));
}

Future<void> _addPickedFolder(
  BuildContext context,
  WidgetRef ref,
  String path,
) async {
  unawaited(ref.read(folderAccessServiceProvider).remember(path));
  unawaited(ref.read(continueTransfersProvider)());
  try {
    final prefs = ref.read(filesPreferencesProvider.notifier);
    final location = await ref.read(locationsServiceProvider).addLocal(path);
    await prefs.setFolderName(location.id, p.basename(path));
    if (!context.mounted) return;
    ref.invalidate(placeSectionsProvider);
    ref.invalidate(localPlaceRootsProvider);
  } catch (error) {
    debugPrint('[FilesAddFolder] failed: ${error.runtimeType}');
    showFilesError(context.mounted ? context : null, error);
  }
}

/// Whether a row of the places list has a menu: a favourite, and a folder the
/// person added on this device.
bool placeHasMenu(PlaceItem item, PlaceGroup group) =>
    item.target is FolderTarget &&
    (group == PlaceGroup.favourites ||
        group == PlaceGroup.thisDevice && isAddedFolder(item.key));

/// The menu of a place row, for one that [placeHasMenu]. It works for a folder
/// that is gone too. Next to [anchor], or as a sheet without one.
Future<void> placeMenuFlow(
  BuildContext context,
  WidgetRef ref, {
  required PlaceItem item,
  required PlaceGroup group,
  Offset? anchor,
}) async {
  final target = item.target;
  if (target is! FolderTarget) return;
  final favourite = group == PlaceGroup.favourites;
  final label = favourite ? 'Remove from Favourites' : 'Remove from Files';
  final bool? remove;
  if (anchor != null) {
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    remove = await showMenu<bool>(
      context: context,
      position: RelativeRect.fromRect(
        anchor & Size.zero,
        Offset.zero & overlay.size,
      ),
      items: [PopupMenuItem<bool>(value: true, child: Text(label))],
    );
  } else {
    remove = await showToneSheet<bool>(
      context,
      title: item.title,
      builder: (sheetContext) => ToneListRow(
        title: label,
        leading: const ToneRowGlyph('x'),
        trailingChevron: false,
        onTap: () => Navigator.of(sheetContext).pop(true),
      ),
    );
  }
  if (remove != true || !context.mounted) return;
  final prefs = ref.read(filesPreferencesProvider.notifier);
  if (favourite) return prefs.toggleFavourite(target.path);
  try {
    await ref.read(locationsServiceProvider).removeLocal(item.key);
    await prefs.forgetPlace(item.key);
    if (!context.mounted) return;
    ref.invalidate(placeSectionsProvider);
    ref.invalidate(localPlaceRootsProvider);
    showToneToast(
      context,
      message: 'Removed from Files. The folder itself was not changed.',
      type: ToneToastType.success,
    );
  } catch (error) {
    debugPrint('[FilesRemoveFolder] failed: ${error.runtimeType}');
    showFilesError(context.mounted ? context : null, error);
  }
}

/// Asks for a name, then creates the folder in [parentId].
Future<void> newFolderFlow(
  BuildContext context,
  WidgetRef ref, {
  required String parentId,
}) async {
  final name = await showToneSheet<String>(
    context,
    title: 'New folder',
    builder: (_) => const _NameBody(
      label: 'Folder name',
      action: 'Create folder',
      initial: '',
    ),
  );
  if (name == null || !context.mounted) return;
  try {
    await ref
        .read(fileActionsControllerProvider.notifier)
        .newFolder(parentId: parentId, name: name);
  } catch (error) {
    debugPrint('[FilesNewFolder] failed: ${error.runtimeType}');
    showFilesError(context.mounted ? context : null, error);
  }
}

/// Asks for a new name, then renames [entry] in place.
Future<void> renameFlow(
  BuildContext context,
  WidgetRef ref, {
  required FileEntry entry,
  required String parentId,
}) async {
  final name = await showToneSheet<String>(
    context,
    title: 'Rename',
    builder: (_) =>
        _NameBody(label: 'Name', action: 'Rename', initial: entry.name),
  );
  if (name == null || name == entry.name || !context.mounted) return;
  try {
    await ref
        .read(fileActionsControllerProvider.notifier)
        .rename(entry: entry, parentId: parentId, name: name);
  } catch (error) {
    debugPrint('[FilesRename] failed: ${error.runtimeType}');
    showFilesError(context.mounted ? context : null, error);
  }
}

/// Confirms, then deletes [entries] from one folder. The wording follows the
/// place's delete style.
Future<void> deleteFlow(
  BuildContext context,
  WidgetRef ref, {
  required List<FileEntry> entries,
  required String parentId,
  required String placeTitle,
}) async {
  final location = await _resolve(context, ref, entries.first.id);
  if (location == null || !context.mounted) return;
  final confirmed = await showToneSheet<bool>(
    context,
    builder: (_) => DeleteConfirmBody(
      name: entries.length == 1
          ? entries.first.name
          : '${entries.length} items',
      placeTitle: placeTitle,
      style: deleteStyleFor(location.capabilities),
    ),
  );
  if (confirmed != true || !context.mounted) return;
  final controller = ref.read(fileActionsControllerProvider.notifier);
  await runForEach(
    context,
    entries,
    nameOf: (entry) => entry.name,
    done: 'deleted',
    work: (entry) => controller.delete(entry: entry, parentId: parentId),
  );
}

/// The action an entry's menu offers. [pinned] says whether a folder is in
/// Favourites, which sets its pin label. Null when the person closes the menu.
Future<FileAction?> showEntryMenu(
  BuildContext context,
  WidgetRef ref, {
  required FileEntry entry,
  Rect? anchor,
  bool pinned = false,
  bool kept = false,
}) => _showActionMenu(
  context,
  ref,
  entries: [entry],
  anchor: anchor,
  pinned: pinned,
  kept: kept,
);

/// The action a selection's menu offers. Acts on every selected entry.
Future<FileAction?> showSelectionMenu(
  BuildContext context,
  WidgetRef ref, {
  required List<FileEntry> entries,
  Rect? anchor,
  bool pinned = false,
  bool kept = false,
}) => _showActionMenu(
  context,
  ref,
  entries: entries,
  anchor: anchor,
  pinned: pinned,
  kept: kept,
);

Future<FileAction?> _showActionMenu(
  BuildContext context,
  WidgetRef ref, {
  required List<FileEntry> entries,
  Rect? anchor,
  bool pinned = false,
  bool kept = false,
}) async {
  final overlay = anchor == null
      ? null
      : Overlay.of(context).context.findRenderObject()! as RenderBox;
  final location = await _resolve(context, ref, entries.first.id);
  if (location == null || !context.mounted) return null;
  final single = entries.length == 1 ? entries.first : null;
  // Rename needs one entry; open needs one folder.
  final actions = [
    for (final action in entryActions(
      location,
      isFolder: single?.isFolder ?? false,
    ))
      if (single != null || action != FileAction.rename) action,
    ...fileMenuActions(location, entries),
    if (single != null && single.isFolder) FileAction.favourite,
  ]..sort((a, b) => _menuOrder(a).compareTo(_menuOrder(b)));
  final style = deleteStyleFor(location.capabilities);
  if (actions.isEmpty) return null;

  if (anchor != null && overlay != null) {
    return showMenu<FileAction>(
      context: context,
      position: RelativeRect.fromRect(anchor, Offset.zero & overlay.size),
      items: [
        for (final action in actions)
          PopupMenuItem<FileAction>(
            value: action,
            child: Text(
              actionLabel(action, style: style, pinned: pinned, kept: kept),
            ),
          ),
      ],
    );
  }
  return showToneSheet<FileAction>(
    context,
    title: single?.name ?? '${entries.length} items',
    builder: (sheetContext) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final action in actions)
          ToneListRow(
            title: actionLabel(
              action,
              style: style,
              pinned: pinned,
              kept: kept,
            ),
            leading: ToneRowGlyph(actionIcon(action)),
            danger: action == FileAction.delete,
            trailingChevron: false,
            onTap: () => Navigator.of(sheetContext).pop(action),
          ),
      ],
    ),
  );
}

/// Menu order: open, preview and download first, then pin, transfers, rename
/// and delete.
int _menuOrder(FileAction action) => switch (action) {
  FileAction.open => 0,
  FileAction.preview => 1,
  FileAction.download => 2,
  FileAction.favourite => 3,
  FileAction.keepOnDevice => 3,
  FileAction.copyTo => 4,
  FileAction.moveTo => 5,
  FileAction.rename => 6,
  FileAction.findVersions => 7,
  FileAction.restore => 8,
  FileAction.newFolder => 9,
  FileAction.delete => 10,
};

/// The place's capabilities, or null after telling the person why the item
/// cannot be used.
Future<FileLocation?> _resolve(
  BuildContext context,
  WidgetRef ref,
  String id,
) async {
  try {
    return await ref.read(locationsServiceProvider).resolve(id);
  } catch (error) {
    debugPrint('[FilesResolve] failed: ${error.runtimeType}');
    if (context.mounted) showFilesError(context, error);
    return null;
  }
}

/// Text of the delete confirmation for each delete style.
class DeleteConfirmBody extends StatelessWidget {
  const DeleteConfirmBody({
    super.key,
    required this.name,
    required this.placeTitle,
    required this.style,
  });

  final String name;
  final String placeTitle;
  final DeleteStyle style;

  @override
  Widget build(BuildContext context) {
    final forever = style == DeleteStyle.forever;
    final title = switch (style) {
      DeleteStyle.systemTrash => 'Move “$name” to Trash?',
      DeleteStyle.forever => 'Delete “$name” forever?',
      _ => 'Delete “$name”?',
    };
    final body = switch (style) {
      DeleteStyle.systemTrash => 'Goes to the system Trash / Recycle Bin.',
      DeleteStyle.ownTrash => '$placeTitle keeps it in its own trash.',
      DeleteStyle.versioned => '$placeTitle keeps old versions.',
      DeleteStyle.forever => null,
    };
    final buttonLabel = switch (style) {
      DeleteStyle.systemTrash => 'Move to Trash',
      DeleteStyle.forever => 'Delete forever',
      _ => 'Delete',
    };
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: context.toneSheetTitle),
        if (body != null) ...[
          const SizedBox(height: 8),
          Text(body, style: context.toneCaption),
        ],
        if (forever) ...[
          const SizedBox(height: 12),
          ToneBanner(
            role: ToneRole.rose,
            title: '$placeTitle has no trash',
            body: "It can't be recovered after this.",
          ),
        ],
        const SizedBox(height: 20),
        if (forever)
          ToneHoldButton(
            label: buttonLabel,
            icon: 'trash',
            onConfirmed: () => Navigator.of(context).pop(true),
          )
        else
          ToneButton(
            label: buttonLabel,
            kind: ToneButtonKind.danger,
            icon: 'trash',
            expand: true,
            onPressed: () => Navigator.of(context).pop(true),
          ),
        const SizedBox(height: 8),
        ToneButton(
          label: 'Not now',
          kind: ToneButtonKind.quiet,
          height: 44,
          expand: true,
          onPressed: () => Navigator.of(context).pop(false),
        ),
      ],
    );
  }
}

class _NameBody extends StatefulWidget {
  const _NameBody({
    required this.label,
    required this.action,
    required this.initial,
  });

  final String label;
  final String action;
  final String initial;

  @override
  State<_NameBody> createState() => _NameBodyState();
}

class _NameBodyState extends State<_NameBody> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );

  @override
  void initState() {
    super.initState();
    _controller.addListener(_changed);
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_changed)
      ..dispose();
    super.dispose();
  }

  void _changed() => setState(() {});

  bool get _canSubmit => _controller.text.trim().isNotEmpty;

  void _submit() {
    if (!_canSubmit) return;
    Navigator.of(context).pop(_controller.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneField(
          key: filesNameFieldKey,
          label: widget.label,
          controller: _controller,
          autofocus: true,
          textInputAction: TextInputAction.done,
          onFieldSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: 20),
        ToneButton(
          label: widget.action,
          expand: true,
          onPressed: _canSubmit ? _submit : null,
        ),
        const SizedBox(height: 8),
        ToneButton(
          label: 'Cancel',
          kind: ToneButtonKind.quiet,
          height: 44,
          expand: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}
