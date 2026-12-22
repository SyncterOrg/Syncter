import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../domain/dragged_entry.dart';

part 'files_clipboard.g.dart';

/// Entries copied or cut with the keyboard, pasted into any open folder.
/// A cut is a move: it clears once it is pasted. What could not be pasted
/// stays.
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

  /// Ends the cut [pasted]. The items in [left] were not taken and stay cut.
  /// Anything copied or cut since then is left alone.
  void keepOnly(FilesClipboardState pasted, List<DraggedEntry> left) {
    if (!identical(state, pasted)) return;
    state = left.isEmpty
        ? null
        : FilesClipboardState(items: left, move: pasted.move);
  }
}
