import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HardwareKeyboard;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../application/files_clock.dart';
import '../application/folder_entries.dart';
import '../domain/dragged_entry.dart';
import '../domain/folder_path.dart';
import '../domain/file_selection.dart';
import '../domain/file_view.dart';
import '../domain/location_models.dart';
import 'files_drag.dart';
import 'files_errors.dart';
import 'files_format.dart';
import 'files_thumbnail.dart';

/// Mosaic and Gallery: a grid of tiles. Gallery tiles are larger.
class FilesTileGrid extends ConsumerWidget {
  const FilesTileGrid({
    super.key,
    required this.entries,
    required this.large,
    required this.selection,
    required this.onTap,
    required this.onLongPress,
    required this.onOpen,
    required this.onMenu,
  });

  final List<FileEntry> entries;
  final bool large;
  final FileSelection selection;
  final ValueChanged<FileEntry> onTap;
  final ValueChanged<FileEntry> onLongPress;
  final ValueChanged<FileEntry> onOpen;
  final void Function(FileEntry entry, Offset at) onMenu;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 104),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: large ? 220 : 140,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        childAspectRatio: large ? 1.1 : 1,
      ),
      // Only visible tiles build, so only they fetch thumbnails.
      scrollCacheExtent: const ScrollCacheExtent.pixels(0),
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final entry = entries[index];
        final selected = selection.contains(entry.id);
        return GestureDetector(
          onSecondaryTapUp: (details) => onMenu(entry, details.globalPosition),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => onTap(entry),
            onLongPress: () => onLongPress(entry),
            onDoubleTap: () => onOpen(entry),
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: selected
                    ? context.mono.accentSoft
                    : context.mono.surface,
                border: Border.all(color: context.quietHair),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: FileThumbnail(
                      entry: entry,
                      iconSize: large ? 40 : 28,
                    ),
                  ),
                  Text(
                    entry.name,
                    style: context.toneRowTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    entry.isFolder
                        ? formatEntryDate(
                            entry.modified,
                            now: ref.read(filesClockProvider)(),
                          )
                        : formatFileSize(entry.size),
                    style: context.toneCaption,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Columns (desktop): each open folder gets its own column to the right.
/// Column 0 lists the open folder ([root]); a folder row opens the next
/// column. Click selects, Shift and Cmd/Ctrl-click extend; a plain click on a
/// folder also opens its column.
class FilesColumnsView extends ConsumerStatefulWidget {
  const FilesColumnsView({
    super.key,
    required this.root,
    required this.items,
    required this.options,
    required this.nameQuery,
    required this.selection,
    required this.onSelect,
    required this.onMenu,
    required this.dragOf,
  });

  final FolderPath root;
  final List<FileEntry> items;
  final FileViewOptions options;
  final String nameQuery;
  final FileSelection selection;

  /// Selects [entry] in the column of [parent]; [visible] is that column's
  /// rows, which a range is taken from.
  final void Function(
    FileEntry entry,
    FolderPath parent,
    List<FileEntry> visible, {
    required bool toggle,
    required bool range,
  })
  onSelect;
  final void Function(FileEntry entry, FolderPath parent, Rect anchor) onMenu;

  /// What dragging a row of the column of [parent] carries, or null when it
  /// does not drag.
  final DraggedEntry? Function(FileEntry entry, FolderPath parent) dragOf;

  @override
  ConsumerState<FilesColumnsView> createState() => _FilesColumnsViewState();
}

class _FilesColumnsViewState extends ConsumerState<FilesColumnsView> {
  /// Folders opened so far, one per column after the first.
  List<FileEntry> _opened = const [];

  /// One per column, by its folder.
  final Map<String, VisibleEntriesCache> _sorted = {};

  static const _columnWidth = 240.0;

  /// The folder a column lists: column 0 is the root, each later column the
  /// folder opened before it.
  FolderPath _pathAt(int index) {
    var path = widget.root;
    for (final folder in _opened.take(index)) {
      path = path.child(FolderRef(id: folder.id, title: folder.name));
    }
    return path;
  }

  void _tap(
    FileEntry entry,
    int index,
    FolderPath parent,
    List<FileEntry> visible,
  ) {
    final keys = HardwareKeyboard.instance;
    final extend =
        keys.isMetaPressed || keys.isControlPressed || keys.isShiftPressed;
    widget.onSelect(
      entry,
      parent,
      visible,
      toggle: keys.isMetaPressed || keys.isControlPressed,
      range: keys.isShiftPressed,
    );
    if (extend) return;
    setState(() {
      _opened = [..._opened.take(index), if (entry.isFolder) entry];
    });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => _columns(context, constraints.maxWidth),
  );

  Widget _columns(BuildContext context, double width) {
    final options = widget.options;
    final columns = <Widget>[];
    // The last column takes the rest of the width, so a drop beside its rows
    // lands in its folder too.
    final rest = width - _opened.length * (_columnWidth + 1) - 1;
    for (var index = 0; index <= _opened.length; index++) {
      final listing = index == 0
          ? null
          : ref.watch(folderEntriesProvider(_opened[index - 1].id));
      final items = listing == null
          ? widget.items
          : listing.value?.items ?? const <FileEntry>[];
      final failure = items.isEmpty ? listing?.error : null;
      final parent = _pathAt(index);
      final visible = _sorted
          .putIfAbsent(parent.locationId, VisibleEntriesCache.new)
          .of(
            items,
            sort: options.sort,
            type: options.type,
            nameQuery: widget.nameQuery,
          );
      final last = index == _opened.length;
      columns.add(
        SizedBox(
          width: last && rest > _columnWidth ? rest : _columnWidth,
          child: FilesDropZone(
            dest: parent,
            onDrop: (drag, effect) =>
                unawaited(dropEntry(context, ref, drag, parent, effect)),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: _columnWidth,
                  child: failure != null
                      ? Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(
                            filesErrorMessage(failure),
                            style: context.toneCaption,
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          itemCount: visible.length,
                          itemBuilder: (context, row) {
                            final entry = visible[row];
                            return _ColumnRow(
                              entry: entry,
                              drag: widget.dragOf(entry, parent),
                              selected: widget.selection.contains(entry.id),
                              opened: !last && _opened[index].id == entry.id,
                              onTap: () => _tap(entry, index, parent, visible),
                              onMenu: (anchor) =>
                                  widget.onMenu(entry, parent, anchor),
                            );
                          },
                        ),
                ),
                if (last) VerticalDivider(width: 1, color: context.quietHair),
              ],
            ),
          ),
        ),
      );
      if (!last) {
        columns.add(VerticalDivider(width: 1, color: context.quietHair));
      }
    }
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: columns,
      ),
    );
  }
}

class _ColumnRow extends StatelessWidget {
  const _ColumnRow({
    required this.entry,
    required this.drag,
    required this.selected,
    required this.opened,
    required this.onTap,
    required this.onMenu,
  });

  final FileEntry entry;
  final DraggedEntry? drag;
  final bool selected;
  final bool opened;
  final VoidCallback onTap;
  final ValueChanged<Rect> onMenu;

  @override
  Widget build(BuildContext context) {
    final row = InkWell(
      onTap: onTap,
      child: Container(
        color: selected
            ? context.mono.accentSoft
            : opened
            ? context.mono.soft
            : null,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Row(
          children: [
            QuietIcon(entry.isFolder ? 'folder' : 'file', size: 16),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                entry.name,
                style: context.toneRowTitle,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (entry.isFolder) QuietIcon('chevron-right', size: 12),
          ],
        ),
      ),
    );
    final target = GestureDetector(
      onSecondaryTapUp: (details) => onMenu(
        Rect.fromLTWH(
          details.globalPosition.dx,
          details.globalPosition.dy,
          0,
          0,
        ),
      ),
      child: row,
    );
    // A row drags like a table row; each column is a drop zone of its own.
    final drag = this.drag;
    if (drag == null) return target;
    return Draggable<DraggedEntry>(
      data: drag,
      feedback: DragFeedback(drag: drag),
      child: target,
    );
  }
}
