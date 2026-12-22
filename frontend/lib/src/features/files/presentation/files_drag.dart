import 'dart:async';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart' show HardwareKeyboard;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/tone/tone_tokens.dart';
import '../application/file_actions_controller.dart';
import '../domain/dragged_entry.dart';
import '../domain/file_view.dart';
import '../domain/folder_path.dart';
import 'backup_copy_out.dart';
import 'files_errors.dart';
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

/// Pastes keyboard-copied or cut [items] into [dest]. A move into the folder
/// the items already sit in does nothing.
Future<void> pasteEntries(
  BuildContext context,
  WidgetRef ref, {
  required List<DraggedEntry> items,
  required FolderPath dest,
  required bool move,
}) async {
  if (dest.isThisDeviceRoot) return;
  final controller = ref.read(fileActionsControllerProvider.notifier);
  try {
    for (final item in items) {
      if (move && item.folderId == dest.locationId) continue;
      // A copy out of a workspace backup version asks for approval first.
      if (!move && !await approveCopyOut(context, ref, entries: [item.entry])) {
        continue;
      }
      if (!context.mounted) return;
      await controller.transfer(
        entry: item.entry,
        destFolderId: dest.locationId,
        move: move,
        places: (from: item.placeTitle, to: dest.place.title),
      );
    }
  } catch (error) {
    debugPrint('[FilesPaste] failed: ${error.runtimeType}');
    if (context.mounted) showFilesError(context, error);
  }
}

/// Copies or moves a dropped entry into [dest]. Dropping into the folder the
/// entry already sits in does nothing. The This device root has no folder.
Future<void> dropEntry(
  BuildContext context,
  WidgetRef ref,
  DraggedEntry drag,
  FolderPath dest,
  DropEffect effect,
) async {
  if (dest.isThisDeviceRoot || drag.folderId == dest.locationId) return;
  final copy = effect != DropEffect.move;
  if (copy && !await approveCopyOut(context, ref, entries: [drag.entry])) {
    return;
  }
  if (!context.mounted) return;
  try {
    await ref
        .read(fileActionsControllerProvider.notifier)
        .transfer(
          entry: drag.entry,
          destFolderId: dest.locationId,
          move: effect == DropEffect.move,
          places: (from: drag.placeTitle, to: dest.place.title),
        );
  } catch (error) {
    debugPrint('[FilesDrop] failed: ${error.runtimeType}');
    if (context.mounted) showFilesError(context, error);
  }
}

/// Drop target that shows what the drop will do while the pointer is over it:
/// "Copy here" or "Move here".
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

  /// Files from the system file manager upload into the folder. They show the
  /// same "Copy here" label as an in-app copy.
  void _dropFromSystem(DropDoneDetails details) {
    _setHover(null);
    final paths = [
      for (final file in details.files)
        if (file.path.isNotEmpty) file.path,
    ];
    unawaited(uploadPaths(context, ref, paths: paths, dest: widget.dest));
  }

  @override
  Widget build(BuildContext context) {
    final dropZone = DragTarget<DraggedEntry>(
      onWillAcceptWithDetails: (details) => _accepts(details.data),
      onMove: (details) => _setHover(
        _accepts(details.data)
            ? dropEffectFor(details.data, widget.dest)
            : null,
      ),
      onLeave: (_) => _setHover(null),
      onAcceptWithDetails: (details) {
        _setHover(null);
        widget.onDrop(details.data, dropEffectFor(details.data, widget.dest));
      },
      builder: (context, _, _) => widget.child,
    );
    return Stack(
      children: [
        if (_acceptsOsDrops)
          DropTarget(
            onDragEntered: (_) => _setHover(DropEffect.copy),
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
