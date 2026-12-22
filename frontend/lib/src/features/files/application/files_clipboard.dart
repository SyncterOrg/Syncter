import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../domain/dragged_entry.dart';

part 'files_clipboard.g.dart';

/// Entries copied or cut with the keyboard, pasted into any open folder.
/// A cut is a move: it clears once it is pasted.
class FilesClipboardState {
  const FilesClipboardState({required this.items, required this.move});

  final List<DraggedEntry> items;
  final bool move;
}

@Riverpod(keepAlive: true)
class FilesClipboardController extends _$FilesClipboardController {
  @override
  FilesClipboardState? build() => null;

  void copy(List<DraggedEntry> items) {
    if (items.isEmpty) return;
    state = FilesClipboardState(items: items, move: false);
  }

  void cut(List<DraggedEntry> items) {
    if (items.isEmpty) return;
    state = FilesClipboardState(items: items, move: true);
  }

  void clear() => state = null;
}
