import 'dart:async';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/gestures.dart' show HitTestResult;
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/rendering.dart' show RenderMetaData;
import 'package:flutter/services.dart' show HardwareKeyboard;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../domain/dragged_entry.dart';
import '../domain/file_view.dart';
import '../domain/folder_path.dart';
import 'files_batch.dart';
import 'files_file_actions.dart';

/// The effect for a drop onto [dest], read from the keyboard right now. On
/// Windows and Linux Ctrl forces copy and Shift forces move; on macOS Cmd or
/// Shift forces move. Alt always forces copy.
DropEffect dropEffectFor(DraggedEntry drag, FolderPath dest) {
  final keys = HardwareKeyboard.instance;
  final onMac = defaultTargetPlatform == TargetPlatform.macOS;
  return resolveDropEffect(
    samePlace: drag.placeId == dest.place.id,
    altPressed: keys.isAltPressed,
    moveModifierPressed: onMac
        ? keys.isMetaPressed || keys.isShiftPressed
        : keys.isShiftPressed,
    controlForcesCopy: !onMac,
    controlPressed: keys.isControlPressed,
  );
}

/// Whether this build takes files dropped from the system file manager.
bool get _acceptsOsDrops =>
    !kIsWeb &&
    switch (defaultTargetPlatform) {
      TargetPlatform.macOS ||
      TargetPlatform.windows ||
      TargetPlatform.linux => true,
      _ => false,
    };

/// Copies or moves keyboard-copied, cut or dropped [items], which sit in one
/// folder, into [dest]. A move into that same folder does nothing. Returns the
/// items that were not taken.
Future<List<DraggedEntry>> pasteEntries(
  BuildContext context,
  WidgetRef ref, {
  required List<DraggedEntry> items,
  required FolderPath dest,
  required bool move,
}) async {
  if (items.isEmpty) return items;
  if (move && items.first.folderId == dest.locationId) return const [];
  final failed = await startTransfers(
    context,
    ref,
    entries: [for (final item in items) item.entry],
    dest: dest,
    move: move,
    fromPlace: items.first.placeTitle,
  );
  final left = {for (final entry in failed) entry.id};
  return [
    for (final item in items)
      if (left.contains(item.entry.id)) item,
  ];
}

/// Copies or moves the dropped entries into [dest]. Dropping into the folder
/// they already sit in does nothing. The This device root has no folder.
Future<void> dropEntry(
  BuildContext context,
  WidgetRef ref,
  DraggedEntry drag,
  FolderPath dest,
  DropEffect effect,
) async {
  if (dest.isThisDeviceRoot || drag.folderId == dest.locationId) return;
  await pasteEntries(
    context,
    ref,
    items: drag.all,
    dest: dest,
    move: effect == DropEffect.move,
  );
}

/// What follows the pointer while a row is dragged: its name, or how many
/// items the drag carries.
class DragFeedback extends StatelessWidget {
  const DragFeedback({super.key, required this.drag});

  final DraggedEntry drag;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        color: context.mono.surface,
        child: Text(
          drag.others.isEmpty ? drag.entry.name : '${drag.all.length} items',
          style: context.toneRowTitle,
        ),
      ),
    );
  }
}

/// Drop target that shows what the drop will do while the pointer is over it:
/// "Copy here" or "Move here". Zones can sit inside each other; the innermost
/// one takes the drop.
class FilesDropZone extends ConsumerStatefulWidget {
  const FilesDropZone({
    super.key,
    required this.dest,
    required this.onDrop,
    required this.child,
  });

  final FolderPath dest;
  final void Function(DraggedEntry drag, DropEffect effect) onDrop;
  final Widget child;

  @override
  ConsumerState<FilesDropZone> createState() => _FilesDropZoneState();
}

class _FilesDropZoneState extends ConsumerState<FilesDropZone> {
  DropEffect? _hover;

  bool _accepts(DraggedEntry drag) =>
      !widget.dest.isThisDeviceRoot && drag.folderId != widget.dest.locationId;

  void _setHover(DropEffect? next) {
    if (next != _hover) setState(() => _hover = next);
  }

  /// Whether this zone is what the pointer is over. Files from the system file
  /// manager are announced to every zone: also to one around this one, on
  /// another tab, or behind a page or a sheet.
  bool _isAt(Offset position) {
    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(
      result,
      position,
      View.of(context).viewId,
    );
    for (final hit in result.path) {
      if (hit.target case RenderMetaData(
        metaData: final _FilesDropZoneState zone,
      )) {
        return zone == this;
      }
    }
    return false;
  }

  void _hoverFromSystem(DropEventDetails details) =>
      _setHover(_isAt(details.globalPosition) ? DropEffect.copy : null);

  /// Files from the system file manager upload into the folder. They show the
  /// same "Copy here" label as an in-app copy.
  void _dropFromSystem(DropDoneDetails details) {
    _setHover(null);
    if (!_isAt(details.globalPosition)) return;
    final paths = [
      for (final file in details.files)
        if (file.path.isNotEmpty) file.path,
    ];
    unawaited(uploadPaths(context, ref, paths: paths, dest: widget.dest));
  }

  @override
  Widget build(BuildContext context) {
    final dropZone = DragTarget<DraggedEntry>(
      // A drag back into its own folder stops here and does nothing; a zone
      // around this one must not take it.
      onWillAcceptWithDetails: (_) => true,
      onMove: (details) => _setHover(
        _accepts(details.data)
            ? dropEffectFor(details.data, widget.dest)
            : null,
      ),
      onLeave: (_) => _setHover(null),
      onAcceptWithDetails: (details) {
        _setHover(null);
        if (!_accepts(details.data)) return;
        widget.onDrop(details.data, dropEffectFor(details.data, widget.dest));
      },
      builder: (context, _, _) => MetaData(
        metaData: this,
        behavior: HitTestBehavior.translucent,
        child: widget.child,
      ),
    );
    return Stack(
      children: [
        if (_acceptsOsDrops)
          DropTarget(
            onDragEntered: _hoverFromSystem,
            onDragUpdated: _hoverFromSystem,
            onDragExited: (_) => _setHover(null),
            onDragDone: _dropFromSystem,
            child: dropZone,
          )
        else
          dropZone,
        if (_hover != null)
          Positioned(
            top: 8,
            right: 8,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: context.mono.accentSoft,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  child: Text(
                    _hover == DropEffect.move ? 'Move here' : 'Copy here',
                    style: context.toneCaption,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
