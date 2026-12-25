import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:flutter/services.dart'
    show HardwareKeyboard, KeyDownEvent, KeyEvent, LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/user_facing_errors.dart';
import '../../../core/widgets/app_icons.dart';
import '../../../core/widgets/quiet_ui.dart';
import '../../../core/widgets/tone/tone_card.dart';
import '../../../core/widgets/tone/tone_icon_button.dart';
import '../../../core/widgets/tone/tone_banner.dart';
import '../../../core/widgets/tone/tone_illustration.dart';
import '../../../core/widgets/tone/tone_progress.dart';
import '../../../core/widgets/tone/tone_row.dart';
import '../../../core/widgets/tone/tone_sheet.dart';
import '../../../core/widgets/tone/tone_toggle_row.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../application/files_clipboard.dart';
import '../application/files_clock.dart';
import '../application/files_preferences.dart';
import '../application/files_providers.dart';
import '../application/files_view_options.dart';
import '../application/pair_storage_name.dart';
import '../application/backup_places.dart';
import '../application/file_actions_controller.dart' show ActionDenied;
import '../application/folder_entries.dart';
import '../application/kept_pins.dart';
import '../application/place_sections.dart';
import '../application/sync_pair_place.dart';
import '../../dashboard/application/repository_browser_controller.dart';
import '../../dashboard/domain/repository_config.dart';
import '../../folder_sync/presentation/folder_sync_pair_detail_screen.dart';
import '../domain/backup_versions.dart';
import '../domain/dragged_entry.dart';
import '../domain/entry_status.dart';
import '../domain/file_actions.dart';
import '../domain/file_selection.dart';
import '../domain/file_view.dart';
import '../domain/folder_path.dart';
import '../domain/location_models.dart';
import '../domain/places.dart';
import 'backup_time_strip.dart';
import 'backup_version_flows.dart';
import 'destination_picker.dart';
import 'files_access_notice.dart';
import 'files_action_sheets.dart';
import 'files_batch.dart';
import 'files_controls.dart';
import 'files_drag.dart';
import 'files_errors.dart';
import 'files_file_actions.dart';
import 'files_format.dart';
import 'files_layouts.dart';
import 'files_rows_sliver.dart';
import 'files_widgets.dart';
import 'name_search_screens.dart';
import 'pair_place_header.dart';

/// Entries of one open folder, drawn as a list, a table (desktop), tiles or
/// columns. Phones select with a long press; desktop uses Shift and
/// Cmd/Ctrl-click and the keyboard shortcuts. Drag between panes copies or
/// moves (see [dropEffectFor]).
class FolderEntriesView extends ConsumerStatefulWidget {
  const FolderEntriesView({
    super.key,
    required this.path,
    required this.desktop,
    required this.onOpenFolder,
    this.onReplaceFolder,
  });

  final FolderPath path;
  final bool desktop;
  final ValueChanged<FolderPath> onOpenFolder;

  /// Shows a folder in place of this one, with no step back to it: another
  /// version of the same backup folder. Null opens it like any folder.
  final ValueChanged<FolderPath>? onReplaceFolder;

  @override
  ConsumerState<FolderEntriesView> createState() => _FolderEntriesViewState();
}

class _FolderEntriesViewState extends ConsumerState<FolderEntriesView> {
  FileSelection _selection = const FileSelection();

  /// The folder the selected entries sit in. A selection lives in one folder
  /// at a time; in Columns, a click in another column starts a new one.
  FolderPath? _selectionPath;
  final _filter = TextEditingController();
  final _keys = FocusNode(debugLabel: 'files-folder');
  String _query = '';

  /// The selection keys that were held when the pointer went down. A row waits
  /// to tell a click from a double click, and by then they can be up again.
  ({bool toggle, bool range}) _click = (toggle: false, range: false);
  List<FileEntry> _visible = const [];
  final _sorted = VisibleEntriesCache();
  final _sortedColumn = VisibleEntriesCache();

  /// Sync pair rows take no menu, shortcut or drag: a change to one side of
  /// the pair would reach the other with the next sync. Their actions are the
  /// pair header's.
  bool get _rowsTakeActions => !isPairLocationId(widget.path.locationId);

  bool get _onMac => defaultTargetPlatform == TargetPlatform.macOS;

  @override
  void initState() {
    super.initState();
    if (widget.desktop) {
      // Shortcuts work as soon as a folder opens, without a click.
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted) _keys.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _filter.dispose();
    _keys.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final body = _content(context);
    if (!widget.desktop) return body;
    return Focus(
      focusNode: _keys,
      onKeyEvent: _onKey,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) {
          final keys = HardwareKeyboard.instance;
          _click = (
            toggle: keys.isMetaPressed || keys.isControlPressed,
            range: keys.isShiftPressed,
          );
          _keys.requestFocus();
        },
        child: body,
      ),
    );
  }

  Widget _content(BuildContext context) {
    final path = widget.path;
    if (path.isThisDeviceRoot) {
      return _ThisDeviceList(onOpenFolder: widget.onOpenFolder);
    }
    if (_isWebFallback(path)) {
      return FilesWebFallback(name: path.current.title);
    }
    final listing = ref.watch(folderEntriesProvider(path.locationId));
    // The storage name a size refusal names; loads with the pair.
    if (isPairLocationId(path.locationId)) {
      ref.watch(pairStorageNameProvider(pairIdOf(path.locationId)));
    }
    final options = ref.watch(
      filesViewOptionsControllerProvider(path.place.id),
    );
    final body = listing.when(
      loading: () => const Center(child: ToneLoader()),
      error: (error, _) {
        _visible = const [];
        return _FolderError(error: error, onRetry: _refresh);
      },
      data: (data) {
        final visible = _visible = _sorted.of(
          data.items,
          sort: options.sort,
          type: options.type,
          nameQuery: _query,
        );
        if (data.items.isEmpty) {
          if (!data.done) return const Center(child: ToneLoader());
          return const FilesMessage(
            subject: ToneIllustrationSubject.files,
            title: 'This folder is empty',
            body: '',
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: FolderFilterField(
                controller: _filter,
                onChanged: (value) => setState(() => _query = value),
              ),
            ),
            if (_query.trim().isNotEmpty &&
                !kIsWeb &&
                !isPairLocationId(path.locationId))
              SearchAllRow(query: _query, onOpenFolder: widget.onOpenFolder),
            if (!widget.desktop && _selection.isActive)
              _SelectionBar(
                count: _selected.length,
                onMenu: () => _showSelectionMenu(),
                onClear: _clearSelection,
              ),
            Expanded(
              child: visible.isEmpty
                  ? const FilesMessage(
                      subject: ToneIllustrationSubject.files,
                      title: 'No matching items',
                      body: 'Try another filter or clear the search.',
                    )
                  : _body(options, data.items, visible),
            ),
          ],
        );
      },
    );
    // The headers stay over an empty folder and over an error: they are the
    // way to another version, or to the sync that is needed.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (path.locationId.startsWith('local:')) const FilesAccessNotice(),
        if (listing.value?.offline ?? false)
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: ToneBanner(
              role: ToneRole.amber,
              title: "Couldn't reach this place",
              body: 'Only items kept on this device are shown.',
            ),
          ),
        if (isPairRootId(path.locationId))
          PairPlaceHeader(pairId: pairIdOf(path.locationId)),
        if (isSnapshotLocationId(path.locationId))
          _BackupStrip(
            path: path,
            desktop: widget.desktop,
            onOpenFolder: widget.onReplaceFolder ?? widget.onOpenFolder,
          ),
        Expanded(child: body),
      ],
    );
  }

  Widget _body(
    FileViewOptions options,
    List<FileEntry> items,
    List<FileEntry> visible,
  ) {
    switch (options.layout) {
      case FilesLayout.columns when widget.desktop:
        return FilesColumnsView(
          root: widget.path,
          items: items,
          options: options,
          nameQuery: _query,
          selection: _selection,
          onSelect: _select,
          onMenu: (entry, parent, anchor) =>
              _onMenu(entry, parent, anchor: anchor),
          dragOf: _dragOf,
        );
      case FilesLayout.mosaic:
      case FilesLayout.gallery:
        return FilesTileGrid(
          entries: visible,
          large: options.layout == FilesLayout.gallery,
          selection: _selection,
          onTap: _onTap,
          onLongPress: _longPress,
          onOpen: (entry) => _openEntry(widget.path, entry),
          onMenu: (entry, at) => _onMenu(
            entry,
            widget.path,
            anchor: Rect.fromLTWH(at.dx, at.dy, 0, 0),
          ),
        );
      case FilesLayout.list:
      case FilesLayout.columns:
        return widget.desktop ? _table(visible) : _rows(visible);
    }
  }

  Future<void> _refresh() => ref
      .read(folderEntriesProvider(widget.path.locationId).notifier)
      .refresh();

  /// Opens [entry] inside [parent]: a folder in the pane or tab, a file with
  /// the system app.
  void _openEntry(FolderPath parent, FileEntry entry) {
    if (isPairLocationId(parent.locationId)) {
      // A pair holds no local copy to open; a conflict goes to its review.
      if (entry.isFolder) {
        widget.onOpenFolder(
          parent.child(FolderRef(id: entry.id, title: entry.name)),
        );
      } else if (entry.status == 'conflict') {
        unawaited(_openPairConflicts(parent));
      }
      return;
    }
    if (entry.isFolder) {
      widget.onOpenFolder(
        parent.child(FolderRef(id: entry.id, title: entry.name)),
      );
      return;
    }
    unawaited(
      openFileFlow(context, ref, entry, placeTitle: parent.place.title),
    );
  }

  /// Tap on a row or tile. Phones open folders and select while selecting;
  /// desktop selects with the keyboard modifiers.
  void _onTap(FileEntry entry) {
    if (!widget.desktop) {
      if (isPairLocationId(widget.path.locationId)) {
        return _openEntry(widget.path, entry);
      }
      if (_selection.isActive) return _toggle(entry);
      if (entry.isFolder) return _openEntry(widget.path, entry);
      return _preview(entry);
    }
    _select(
      entry,
      widget.path,
      _visible,
      toggle: _click.toggle,
      range: _click.range,
    );
  }

  /// Space on desktop, tap on phones. An image opens the preview, a HEIC file
  /// the system app; any other file, and a folder, opens its item menu.
  void _preview(FileEntry entry) {
    if (!entry.isFolder && opensInSystemApp(entry.name)) {
      unawaited(
        openFileFlow(context, ref, entry, placeTitle: widget.path.place.title),
      );
      return;
    }
    if (entry.isFolder || !isPreviewable(entry.name)) {
      unawaited(_showMenu(entry, widget.path));
      return;
    }
    unawaited(
      previewFileFlow(context, ref, entry, placeTitle: widget.path.place.title),
    );
  }

  void _toggle(FileEntry entry) =>
      _select(entry, widget.path, _visible, toggle: true, range: false);

  /// A long press starts a selection, which exists for its menu.
  void _longPress(FileEntry entry) {
    if (_rowsTakeActions) _toggle(entry);
  }

  /// Changes the selection inside [parent]. [visible] are the rows of that
  /// folder on screen; a range runs over them.
  void _select(
    FileEntry entry,
    FolderPath parent,
    List<FileEntry> visible, {
    required bool toggle,
    required bool range,
  }) {
    setState(() {
      _resetIfOtherFolder(parent);
      if (range) {
        _selection = _selection.extendTo(entry.id, [
          for (final item in visible) item.id,
        ]);
      } else if (toggle) {
        _selection = _selection.toggle(entry.id);
      } else {
        _selection = FileSelection(ids: {entry.id}, anchor: entry.id);
      }
    });
  }

  void _resetIfOtherFolder(FolderPath parent) {
    if (_selectionPath?.locationId == parent.locationId) return;
    _selection = const FileSelection();
    _selectionPath = parent;
  }

  void _selectAll() {
    final visible = _visibleIn(_selectionFolder);
    setState(() {
      _selection = FileSelection(
        ids: {for (final entry in visible) entry.id},
        anchor: visible.isEmpty ? null : visible.first.id,
      );
    });
  }

  void _clearSelection() => setState(() {
    _selection = const FileSelection();
  });

  /// The rows of [folder] on screen: this folder's, or a column's.
  List<FileEntry> _visibleIn(FolderPath folder) {
    if (folder.locationId == widget.path.locationId) return _visible;
    final options = ref.read(
      filesViewOptionsControllerProvider(widget.path.place.id),
    );
    return _sortedColumn.of(
      ref.read(folderEntriesProvider(folder.locationId)).value?.items ??
          const [],
      sort: options.sort,
      type: options.type,
      nameQuery: _query,
    );
  }

  /// The selected entries that are on screen. One that a filter hides or
  /// that a refresh took away is not acted on.
  List<FileEntry> get _selected => [
    if (_selection.isActive)
      for (final entry in _visibleIn(_selectionFolder))
        if (_selection.contains(entry.id)) entry,
  ];

  /// The folder keyboard actions run in: the selection's, which in Columns can
  /// be another folder than the pane's.
  FolderPath get _selectionFolder => _selectionPath ?? widget.path;

  DraggedEntry _dragged(
    FileEntry entry,
    FolderPath folder, [
    List<DraggedEntry> others = const [],
  ]) => DraggedEntry(
    entry: entry,
    placeTitle: folder.place.title,
    placeId: folder.place.id,
    folderId: folder.locationId,
    others: others,
  );

  /// What dragging the row of [entry] carries: the whole selection when the
  /// row is in it. Null when the row does not drag.
  DraggedEntry? _dragOf(FileEntry entry, FolderPath folder) {
    if (!_rowsTakeActions) return null;
    return _dragged(entry, folder, [
      if (_selection.contains(entry.id))
        for (final other in _selected)
          if (other.id != entry.id) _dragged(other, folder),
    ]);
  }

  /// A selection of several entries takes the selection menu; anything else
  /// takes the entry's own menu.
  void _onMenu(FileEntry entry, FolderPath parent, {Rect? anchor}) {
    if (!_rowsTakeActions) return;
    if (_selection.contains(entry.id) && _selected.length > 1) {
      unawaited(_showSelectionMenu(anchor: anchor));
      return;
    }
    unawaited(_showMenu(entry, parent, anchor: anchor));
  }

  Future<void> _showMenu(
    FileEntry entry,
    FolderPath parent, {
    Rect? anchor,
  }) async {
    final action = await showEntryMenu(
      context,
      ref,
      entry: entry,
      anchor: anchor,
      pinned: _isPinned(parent, entry),
      kept: entry.pinned,
    );
    if (action == null || !mounted) return;
    await _run(entry, parent, action);
  }

  Future<void> _showSelectionMenu({Rect? anchor}) async {
    final entries = _selected;
    if (entries.isEmpty) return;
    final folder = _selectionFolder;
    final single = entries.length == 1 ? entries.first : null;
    final action = await showSelectionMenu(
      context,
      ref,
      entries: entries,
      anchor: anchor,
      pinned: single != null && _isPinned(folder, single),
      kept: single != null && single.pinned,
    );
    if (action == null || !mounted) return;
    if (single != null) {
      await _run(single, folder, action);
    } else {
      await _runForSelection(entries, folder, action);
    }
    if (mounted) _clearSelection();
  }

  /// Copy, move and delete for several entries at once.
  Future<void> _runForSelection(
    List<FileEntry> entries,
    FolderPath parent,
    FileAction action,
  ) {
    final place = parent.place.title;
    switch (action) {
      case FileAction.copyTo:
        return transferFlow(
          context,
          ref,
          entries: entries,
          move: false,
          sourcePlaceTitle: place,
        );
      case FileAction.moveTo:
        return transferFlow(
          context,
          ref,
          entries: entries,
          move: true,
          sourcePlaceTitle: place,
        );
      case FileAction.delete:
        return deleteFlow(
          context,
          ref,
          entries: entries,
          parentId: parent.locationId,
          placeTitle: place,
        );
      case FileAction.download:
        return downloadFlow(context, ref, entries: entries, fromPlace: place);
      case FileAction.keepOnDevice:
        return _keepOnDevice(entries);
      case FileAction.open:
      case FileAction.preview:
      case FileAction.favourite:
      case FileAction.rename:
      case FileAction.newFolder:
      case FileAction.findVersions:
      case FileAction.restore:
        return Future<void>.value();
    }
  }

  bool _isPinned(FolderPath parent, FileEntry entry) =>
      ref
          .read(filesPreferencesProvider)
          .value
          ?.isFavourite(
            parent.child(FolderRef(id: entry.id, title: entry.name)),
          ) ??
      false;

  /// Runs one action from an entry's menu. Copy, move, rename, delete and
  /// new folder each own their sheets.
  Future<void> _run(
    FileEntry entry,
    FolderPath parent,
    FileAction action,
  ) async {
    final parentId = parent.locationId;
    final place = parent.place.title;
    switch (action) {
      case FileAction.open:
        _openEntry(parent, entry);
      case FileAction.preview:
        await previewFileFlow(context, ref, entry, placeTitle: place);
      case FileAction.download:
        await downloadFlow(context, ref, entries: [entry], fromPlace: place);
      case FileAction.favourite:
        await ref
            .read(filesPreferencesProvider.notifier)
            .toggleFavourite(
              parent.child(FolderRef(id: entry.id, title: entry.name)),
            );
      case FileAction.copyTo:
        await transferFlow(
          context,
          ref,
          entries: [entry],
          move: false,
          sourcePlaceTitle: place,
        );
      case FileAction.moveTo:
        await transferFlow(
          context,
          ref,
          entries: [entry],
          move: true,
          sourcePlaceTitle: place,
        );
      case FileAction.rename:
        await renameFlow(context, ref, entry: entry, parentId: parentId);
      case FileAction.delete:
        await deleteFlow(
          context,
          ref,
          entries: [entry],
          parentId: parentId,
          placeTitle: place,
        );
      case FileAction.newFolder:
        await newFolderFlow(context, ref, parentId: parentId);
      case FileAction.findVersions:
        await _findVersions(entry, parent);
      case FileAction.restore:
        await _restoreItem(entry);
      case FileAction.keepOnDevice:
        if (widget.desktop) {
          await _keepPanel(entry, parent);
        } else {
          await _keepOnDevice([entry]);
        }
    }
  }

  /// The desktop Keep panel: one item's keep switch, its state and what
  /// keeping does. Switching it changes the keep at once.
  Future<void> _keepPanel(FileEntry entry, FolderPath parent) async {
    await showToneSheet<void>(
      context,
      title: entry.name,
      subtitle: _joinParts([
        entry.isFolder ? 'Folder' : formatFileSize(entry.size),
        parent.place.title,
      ]),
      builder: (sheetContext) => _KeepPanelBody(
        entry: entry,
        placeTitle: parent.place.title,
        onToggle: () {
          Navigator.of(sheetContext).pop();
          unawaited(_keepOnDevice([entry]));
        },
      ),
    );
  }

  /// Keeps each entry on this device, or stops keeping a single kept entry.
  /// Keeping an entry that is kept already changes nothing.
  Future<void> _keepOnDevice(List<FileEntry> entries) async {
    final pins = ref.read(pinsServiceProvider);
    final container = ProviderScope.containerOf(context, listen: false);
    final stop = entries.length == 1 && entries.first.pinned;
    await runForEach(
      context,
      entries,
      nameOf: (entry) => entry.name,
      done: 'kept on this device',
      work: (entry) async {
        if (stop) {
          final pin = (await container.read(keptPinsProvider.future))
              .forLocation(entry.id);
          if (pin == null) {
            throw const LocationsException('KEPT_WITH_FOLDER', '');
          }
          await pins.unpin(pin.id);
        } else if (!entry.pinned) {
          await pins.pin(entry.id);
        }
      },
    );
    if (!mounted) return;
    ref.invalidate(keptPinsProvider);
    await _refresh();
  }

  /// The existing conflict screen of the pair at [parent].
  Future<void> _openPairConflicts(FolderPath parent) async {
    try {
      final pairId = pairIdOf(parent.locationId);
      final pair = await ref.read(syncPairPlaceProvider(pairId).future);
      final repositories = await ref.read(repositoriesProvider.future);
      if (!mounted) return;
      RepositoryConfig? repository;
      for (final candidate in repositories) {
        if (candidate.id == pair?.repositoryId) repository = candidate;
      }
      if (pair == null || repository == null) {
        throw const LocationsException('UNKNOWN_LOCATION', '');
      }
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              FolderSyncPairDetailScreen(pair: pair, repository: repository!),
        ),
      );
      if (mounted) await _refresh();
    } on Object catch (error) {
      debugPrint('[FilesConflicts] failed: ${error.runtimeType}');
      if (mounted) showFilesError(context, error);
    }
  }

  /// The backup a backup item belongs to, or null when it is not in one.
  Future<RepositoryConfig?> _backupOf(FileEntry entry) async {
    final parts = snapshotParts(entry.id);
    if (parts == null) return null;
    final byToken = await ref.read(backupsByTokenProvider.future);
    return byToken[parts.token];
  }

  Future<void> _findVersions(FileEntry entry, FolderPath parent) async {
    try {
      final repository = await _backupOf(entry);
      if (repository == null || !mounted) return;
      await showFindVersions(
        context,
        ref,
        entry: entry,
        repository: repository,
        parent: parent,
        onOpenFolder: widget.onOpenFolder,
        desktop: widget.desktop,
      );
    } catch (error) {
      debugPrint('[FilesVersions] failed: ${error.runtimeType}');
      if (mounted) showFilesError(context, error);
    }
  }

  Future<void> _restoreItem(FileEntry entry) async {
    try {
      final repository = await _backupOf(entry);
      if (repository == null || !mounted) return;
      final parts = snapshotParts(entry.id)!;
      final timeline = await ref.read(
        backupTimelineProvider(parts.token).future,
      );
      final index = timeline == null
          ? -1
          : snapshotIndex(timeline.snapshots, parts.snapshot);
      if (!mounted) return;
      await showRestoreVersionDialog(
        context,
        ref,
        repository: repository,
        entry: entry,
        versionTime: index < 0 ? null : timeline!.snapshots[index].time,
      );
    } catch (error) {
      debugPrint('[FilesRestore] failed: ${error.runtimeType}');
      if (mounted) showFilesError(context, error);
    }
  }

  // Keyboard (desktop). Shortcuts stay off while a text field has focus, so
  // the filter, the path and the sheets keep their own keys.

  bool get _typing =>
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<EditableText>() !=
      null;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || _typing) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    final key = event.logicalKey;
    final command = _onMac ? keys.isMetaPressed : keys.isControlPressed;
    final shift = keys.isShiftPressed;
    final plain = !command && !shift && !keys.isAltPressed;

    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowUp) {
      if (keys.isAltPressed || keys.isMetaPressed || keys.isControlPressed) {
        return KeyEventResult.ignored;
      }
      _moveSelection(
        key == LogicalKeyboardKey.arrowDown ? 1 : -1,
        extend: shift,
      );
      return KeyEventResult.handled;
    }
    if (command && !shift && !keys.isAltPressed) {
      if (key == LogicalKeyboardKey.keyC) {
        return _act(() => _copy(cut: false));
      }
      if (key == LogicalKeyboardKey.keyX) return _act(() => _copy(cut: true));
      if (key == LogicalKeyboardKey.keyV) return _act(_paste);
      if (key == LogicalKeyboardKey.keyA) return _act(_selectAll);
      if (!_onMac && key == LogicalKeyboardKey.enter) {
        return _act(_openSelected);
      }
      if (_onMac && key == LogicalKeyboardKey.arrowDown) {
        return _act(_openSelected);
      }
      if (_onMac && key == LogicalKeyboardKey.backspace) {
        return _act(_deleteSelected);
      }
    }
    if (command && shift && key == LogicalKeyboardKey.keyN) {
      return _act(_newFolder);
    }
    if (plain) {
      if (key == LogicalKeyboardKey.escape && _selection.isActive) {
        return _act(_clearSelection);
      }
      if (key == LogicalKeyboardKey.space) return _act(_previewSelected);
      if (_onMac && key == LogicalKeyboardKey.enter) {
        return _act(_renameSelected);
      }
      if (!_onMac && key == LogicalKeyboardKey.f2) {
        return _act(_renameSelected);
      }
      if (!_onMac && key == LogicalKeyboardKey.enter) {
        return _act(_openSelected);
      }
      if (!_onMac && key == LogicalKeyboardKey.delete) {
        return _act(_deleteSelected);
      }
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _act(void Function() action) {
    action();
    return KeyEventResult.handled;
  }

  void _moveSelection(int step, {required bool extend}) {
    final folder = _selectionFolder;
    final visible = _visibleIn(folder);
    if (visible.isEmpty) return;
    final cursor = _selection.cursor;
    final current = cursor == null
        ? -1
        : visible.indexWhere((entry) => entry.id == cursor);
    final next = (current + step).clamp(0, visible.length - 1);
    _select(visible[next], folder, visible, toggle: false, range: extend);
  }

  void _copy({required bool cut}) {
    if (!_rowsTakeActions) return;
    final folder = _selectionFolder;
    final items = [for (final entry in _selected) _dragged(entry, folder)];
    if (items.isEmpty) return;
    final clipboard = ref.read(filesClipboardControllerProvider.notifier);
    if (cut) {
      clipboard.cut(items);
    } else {
      clipboard.copy(items);
    }
  }

  void _paste() {
    final clipboard = ref.read(filesClipboardControllerProvider);
    if (clipboard == null) return;
    final held = ref.read(filesClipboardControllerProvider.notifier);
    unawaited(
      pasteEntries(
        context,
        ref,
        items: clipboard.items,
        dest: _selectionFolder,
        move: clipboard.move,
      ).then((left) {
        // A cut is over once it is pasted; what failed stays for another try.
        if (clipboard.move) held.keepOnly(clipboard, left);
      }),
    );
  }

  void _openSelected() {
    final entries = _selected;
    if (entries.length == 1) _openEntry(_selectionFolder, entries.first);
  }

  void _renameSelected() {
    final entries = _selected;
    if (entries.length != 1 || !_rowsTakeActions) return;
    unawaited(
      renameFlow(
        context,
        ref,
        entry: entries.first,
        parentId: _selectionFolder.locationId,
      ),
    );
  }

  void _deleteSelected() {
    final entries = _selected;
    if (entries.isEmpty || !_rowsTakeActions) return;
    final folder = _selectionFolder;
    unawaited(
      deleteFlow(
        context,
        ref,
        entries: entries,
        parentId: folder.locationId,
        placeTitle: folder.place.title,
      ).then((_) {
        if (mounted) _clearSelection();
      }),
    );
  }

  void _previewSelected() {
    final entries = _selected;
    if (entries.length == 1 && _rowsTakeActions) _preview(entries.first);
  }

  Future<void> _newFolder() async {
    final folder = _selectionFolder;
    if (folder.isThisDeviceRoot) return;
    try {
      final location = await ref.read(
        folderLocationProvider(folder.locationId).future,
      );
      if (!mounted) return;
      if (!location.capabilities.write) {
        return showFilesError(
          context,
          const ActionDenied(FileAction.newFolder),
        );
      }
      await newFolderFlow(context, ref, parentId: folder.locationId);
    } catch (error) {
      debugPrint('[FilesNewFolder] shortcut failed: ${error.runtimeType}');
      if (mounted) showFilesError(context, error);
    }
  }

  /// Second line of a row: the backup, pair or keep state where the place has
  /// one, otherwise the size and date.
  String _subtitleOf(FileEntry entry) {
    final id = widget.path.locationId;
    if (entry.deletedSince) return 'Not in the latest backup';
    final now = ref.read(filesClockProvider)();
    if (isPairLocationId(id)) {
      final label = pairStatusLabel(
        entry.status,
        error: entry.error,
        storage: _pairStorageName(),
      );
      final detail = pairErrorDetail(entry.status, entry.error);
      final status = _joinParts([
        label,
        if (detail != null && detail != label) detail,
      ]);
      return entry.isFolder ? _joinParts(['Folder', status]) : status;
    }
    // A connection item names its keep state, "Online only" included.
    final keep = entry.pinned || isConnectionLocationId(id)
        ? keepStatusLabel(entry)
        : null;
    if (keep != null) {
      return _joinParts([
        entry.isFolder ? 'Folder' : formatFileSize(entry.size),
        keep,
      ]);
    }
    return entry.isFolder
        ? _joinParts(['Folder', formatEntryDate(entry.modified, now: now)])
        : _joinParts([formatFileSize(entry.size)]);
  }

  /// The connection name of the open sync pair's storage, once it loads.
  String? _pairStorageName() {
    final id = widget.path.locationId;
    if (!isPairLocationId(id)) return null;
    return ref.read(pairStorageNameProvider(pairIdOf(id))).asData?.value;
  }

  /// The STATUS column text for the open place, or null when it has none.
  FileStatusCell Function(FileEntry)? _statusOf(FolderPath path) {
    final id = path.locationId;
    if (isSnapshotLocationId(id)) {
      return (entry) => entry.deletedSince
          ? (
              text: 'Not in the latest backup',
              role: null,
              icon: null,
              detail: null,
            )
          : (text: '', role: null, icon: null, detail: null);
    }
    if (isPairLocationId(id)) {
      final storage = _pairStorageName();
      return (entry) => (
        text: pairStatusLabel(
          entry.status,
          error: entry.error,
          storage: storage,
        ),
        role: pairStatusRole(entry.status),
        icon: pairStatusIcon(entry.status),
        detail: pairErrorDetail(entry.status, entry.error),
      );
    }
    if (isConnectionLocationId(id)) {
      return (entry) => (
        text: keepStatusLabel(entry) ?? '',
        role: keepStatusRole(entry),
        icon: null,
        detail: null,
      );
    }
    return null;
  }

  Widget _rows(List<FileEntry> items) {
    final selecting = _selection.isActive;
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ToneListFade(
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: FilesRowsSliver(
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final entry = items[index];
                  return GestureDetector(
                    onLongPress: () => _longPress(entry),
                    child: ToneListRow(
                      title: entry.name,
                      titleStyle: entry.deletedSince
                          ? context.toneRowTitle.copyWith(
                              fontStyle: FontStyle.italic,
                              color: context.mono.muted,
                            )
                          : null,
                      subtitle: _subtitleOf(entry),
                      leading: ToneRowGlyph(
                        entry.isFolder ? 'folder' : 'file-text',
                      ),
                      trailingChevron: entry.isFolder && !selecting,
                      trailing: selecting
                          ? Checkbox(
                              value: _selection.contains(entry.id),
                              onChanged: (_) => _toggle(entry),
                            )
                          : null,
                      onTap: () => _onTap(entry),
                    ),
                  );
                },
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 104),
              sliver: SliverToBoxAdapter(
                child: _rowsTakeActions
                    ? Text(
                        'Long-press to select, then use the menu for actions.',
                        style: context.toneCaption,
                        textAlign: TextAlign.center,
                      )
                    : null,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _table(List<FileEntry> items) {
    return _DesktopTable(
      path: widget.path,
      now: ref.read(filesClockProvider)(),
      status: _statusOf(widget.path),
      entries: items,
      selection: _selection,
      onOpen: (entry) => _openEntry(widget.path, entry),
      onSelect: _onTap,
      onMenu: (entry, anchor) => _onMenu(entry, widget.path, anchor: anchor),
      dragOf: (entry) => _dragOf(entry, widget.path),
    );
  }
}

String _joinParts(List<String> parts) =>
    parts.where((part) => part.isNotEmpty).join(' · ');

/// The desktop Keep panel's body: the keep switch and its state, a progress
/// bar while a kept item downloads, and what keeping does.
class _KeepPanelBody extends ConsumerWidget {
  const _KeepPanelBody({
    required this.entry,
    required this.placeTitle,
    required this.onToggle,
  });

  final FileEntry entry;
  final String placeTitle;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final downloading = entry.pinned && !entry.present;
    // A folder has no size to measure against, so its bar only sweeps.
    final pin = downloading
        ? ref.watch(keptPinsProvider).asData?.value.forLocation(entry.id)
        : null;
    final fraction = pin == null || entry.size <= 0
        ? 0.0
        : (pin.bytes / entry.size).clamp(0.0, 1.0);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ToneToggleRow(
          title: 'Keep on this device',
          subtitle: keepStatusLabel(entry),
          value: entry.pinned,
          onChanged: (_) => onToggle(),
        ),
        if (downloading) ...[
          const SizedBox(height: 12),
          ToneProgressBar(
            value: fraction,
            role: ToneRole.violet,
            indeterminate: entry.isFolder || entry.size <= 0,
            semanticLabel: 'Downloading to this device',
          ),
        ],
        const SizedBox(height: 12),
        Text(
          'Stays on this device and updates when the file changes in '
          '$placeTitle.',
          style: context.toneCaption,
        ),
      ],
    );
  }
}

/// Web cannot browse live folders; backups never reach here.
bool _isWebFallback(FolderPath path) =>
    kIsWeb || path.locationId.startsWith('unavailable:');

/// Phone selection bar: how many are selected, the menu for all of them, and
/// a way out of selection.
class _SelectionBar extends StatelessWidget {
  const _SelectionBar({
    required this.count,
    required this.onMenu,
    required this.onClear,
  });

  final int count;
  final VoidCallback onMenu;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
      child: Row(
        children: [
          Expanded(child: Text('$count selected', style: context.toneRowTitle)),
          ToneIconButton(icon: 'ellipsis', tooltip: 'More', onPressed: onMenu),
          const SizedBox(width: 6),
          ToneIconButton(
            icon: 'x',
            tooltip: 'Clear selection',
            onPressed: onClear,
          ),
        ],
      ),
    );
  }
}

class _FolderError extends StatelessWidget {
  const _FolderError({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final code = error is LocationsException
        ? (error as LocationsException).code
        : '';
    if (code == 'NOT_FOUND') {
      return FilesMessage(
        subject: ToneIllustrationSubject.error,
        title: "This folder isn't there any more",
        body: 'It was moved or deleted. Go back and open the place again.',
        actionLabel: 'Try again',
        onAction: onRetry,
      );
    }
    if (code == 'REPOSITORY_NOT_CONNECTED') {
      return FilesMessage(
        subject: ToneIllustrationSubject.locked,
        title: 'Backup not connected',
        body: 'Connect this backup again from its settings, then try again.',
        actionLabel: 'Try again',
        onAction: onRetry,
      );
    }
    return FilesMessage(
      subject: ToneIllustrationSubject.error,
      title: "Couldn't open this folder",
      body: uiErrorMessage(error),
      actionLabel: 'Try again',
      onAction: onRetry,
    );
  }
}

/// This device root: the local places the engine offers, then the Add
/// folder row.
class _ThisDeviceList extends ConsumerWidget {
  const _ThisDeviceList({required this.onOpenFolder});

  final ValueChanged<FolderPath> onOpenFolder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sections = ref.watch(placeSectionsProvider);
    return sections.when(
      loading: () => const Center(child: ToneLoader()),
      error: (error, _) => FilesMessage(
        subject: ToneIllustrationSubject.error,
        title: "Couldn't load your places",
        body: uiErrorMessage(error),
      ),
      data: (sections) {
        final items = [
          for (final section in sections)
            if (section.group == PlaceGroup.thisDevice) ...section.items,
        ];
        if (items.isEmpty) {
          return Center(
            child: ToneEmptyState(
              subject: ToneIllustrationSubject.files,
              title: 'Add a folder on this device',
              body: 'Pick a folder to browse it here.',
              actionLabel: 'Add folder',
              actionIcon: 'folder-plus',
              onAction: () => addFolderOnDevice(context, ref),
            ),
          );
        }
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 104),
          children: [
            const SizedBox(height: 8),
            Text(
              "Folders you pick on this device. Other devices don't see them.",
              style: context.toneCaption,
            ),
            const SizedBox(height: 12),
            ToneGroupCard(
              children: [
                for (final item in items)
                  PlaceRow(
                    item: item,
                    group: PlaceGroup.thisDevice,
                    onOpenFolder: onOpenFolder,
                  ),
                ToneListRow(
                  title: 'Add folder',
                  leading: const ToneRowGlyph('folder-plus'),
                  trailingChevron: false,
                  onTap: () => addFolderOnDevice(context, ref),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// One STATUS cell: the icon and text in the status colour, and the details
/// line under them. A plain cell keeps the muted caption style.
class _StatusCell extends StatelessWidget {
  const _StatusCell({required this.cell, required this.muted});

  final FileStatusCell cell;
  final TextStyle muted;

  @override
  Widget build(BuildContext context) {
    final role = cell.role;
    final color = role?.accent(Theme.of(context).brightness);
    final icon = cell.icon;
    final detail = cell.detail;
    final line = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          QuietGlyph(icon, size: 14, color: color ?? muted.color),
          const SizedBox(width: 6),
        ],
        Flexible(
          child: Text(
            cell.text,
            style: color == null ? muted : muted.copyWith(color: color),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
    if (detail == null) return line;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        line,
        Text(detail, style: muted, overflow: TextOverflow.ellipsis),
      ],
    );
  }
}

class _DesktopTable extends StatelessWidget {
  const _DesktopTable({
    required this.path,
    required this.now,
    required this.status,
    required this.entries,
    required this.selection,
    required this.onOpen,
    required this.onSelect,
    required this.onMenu,
    required this.dragOf,
  });

  final FolderPath path;

  /// What dragging a row carries, or null when it does not drag.
  final DraggedEntry? Function(FileEntry entry) dragOf;

  /// The day the MODIFIED column is relative to.
  final DateTime now;

  /// The STATUS column: text and tone per row, or null when the place has no
  /// column.
  final FileStatusCell Function(FileEntry)? status;
  final List<FileEntry> entries;
  final FileSelection selection;
  final ValueChanged<FileEntry> onOpen;
  final ValueChanged<FileEntry> onSelect;
  final void Function(FileEntry entry, Rect anchor) onMenu;

  @override
  Widget build(BuildContext context) {
    final muted = context.toneCaption.copyWith(color: context.mono.inkMuted);
    final showStatus = status != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              Expanded(child: Text('NAME', style: context.toneSectionLabel)),
              SizedBox(
                width: 96,
                child: Text('SIZE', style: context.toneSectionLabel),
              ),
              SizedBox(
                width: 120,
                child: Text('MODIFIED', style: context.toneSectionLabel),
              ),
              if (showStatus)
                SizedBox(
                  width: 180,
                  child: Text('STATUS', style: context.toneSectionLabel),
                ),
              const SizedBox(width: 40),
            ],
          ),
        ),
        Divider(height: 1, color: context.quietHair),
        Expanded(
          child: ListView.separated(
            itemCount: entries.length,
            separatorBuilder: (_, _) =>
                Divider(height: 1, color: context.quietHair),
            itemBuilder: (context, index) {
              final entry = entries[index];
              final selected = selection.contains(entry.id);
              final row = InkWell(
                onTap: () => onSelect(entry),
                onDoubleTap: () => onOpen(entry),
                child: Container(
                  color: selected ? context.mono.accentSoft : null,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      QuietIcon(entry.isFolder ? 'folder' : 'file', size: 16),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          entry.name,
                          style: entry.deletedSince
                              ? context.toneRowTitle.copyWith(
                                  fontStyle: FontStyle.italic,
                                  color: context.mono.muted,
                                )
                              : context.toneRowTitle,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      SizedBox(
                        width: 96,
                        child: Text(
                          entry.isFolder ? '' : formatFileSize(entry.size),
                          style: muted,
                        ),
                      ),
                      SizedBox(
                        width: 120,
                        child: Text(
                          formatEntryDate(entry.modified, now: now),
                          style: muted,
                        ),
                      ),
                      if (showStatus)
                        SizedBox(
                          width: 180,
                          child: _StatusCell(
                            cell: status!(entry),
                            muted: muted,
                          ),
                        ),
                      Builder(
                        builder: (buttonContext) => ToneIconButton(
                          icon: 'ellipsis',
                          tooltip: 'More',
                          onPressed: () {
                            final box =
                                buttonContext.findRenderObject()! as RenderBox;
                            onMenu(
                              entry,
                              box.localToGlobal(Offset.zero) & box.size,
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              );
              final target = GestureDetector(
                onSecondaryTapUp: (details) => onMenu(
                  entry,
                  Rect.fromLTWH(
                    details.globalPosition.dx,
                    details.globalPosition.dy,
                    0,
                    0,
                  ),
                ),
                child: row,
              );
              // Dragging copies or moves the entries into the pane or tab they
              // are dropped on; the drop zone reads the keyboard.
              final drag = dragOf(entry);
              if (drag == null) return target;
              return Draggable<DraggedEntry>(
                data: drag,
                feedback: DragFeedback(drag: drag),
                child: target,
              );
            },
          ),
        ),
      ],
    );
  }
}

/// The time strip above a backup folder. It moves the same folder to another
/// version of the backup.
class _BackupStrip extends ConsumerWidget {
  const _BackupStrip({
    required this.path,
    required this.desktop,
    required this.onOpenFolder,
  });

  final FolderPath path;
  final bool desktop;
  final ValueChanged<FolderPath> onOpenFolder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final parts = snapshotParts(path.locationId);
    if (parts == null) return const SizedBox.shrink();
    final timeline = ref.watch(backupTimelineProvider(parts.token));
    return timeline.when(
      loading: () => const SizedBox(height: 56),
      error: (_, _) => const SizedBox.shrink(),
      data: (value) {
        if (value == null) return const SizedBox.shrink();
        return BackupTimeStrip(
          snapshots: value.snapshots,
          selected: snapshotIndex(value.snapshots, parts.snapshot),
          compact: !desktop,
          onSelect: (snapshot) =>
              onOpenFolder(pathAtSnapshot(path, snapshot.id)),
        );
      },
    );
  }
}
