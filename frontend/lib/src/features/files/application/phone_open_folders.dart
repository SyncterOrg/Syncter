import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../domain/folder_path.dart';

part 'phone_open_folders.g.dart';

/// Folder pages open on a phone, bottom of the stack last. Phones have no
/// tabs, so the transfer queue reads this list to find open folders. Kept
/// alive: nothing watches it, and a reset would drop the open pages.
@Riverpod(keepAlive: true)
class PhoneOpenFolders extends _$PhoneOpenFolders {
  bool _disposed = false;

  @override
  List<FolderPath> build() {
    ref.onDispose(() => _disposed = true);
    return const [];
  }

  // A page may unmount after the container is gone; its late call is dropped.
  void open(FolderPath path) {
    if (_disposed) return;
    state = [...state, path];
  }

  /// Removes one entry for [path]; a folder pushed twice has two entries.
  void close(FolderPath path) {
    if (_disposed) return;
    final index = state.indexOf(path);
    if (index < 0) return;
    state = [...state]..removeAt(index);
  }
}
