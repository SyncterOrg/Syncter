import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../domain/folder_path.dart';
import 'files_preferences.dart';

part 'files_workspace.g.dart';

/// Desktop tabs, back and forward. Every change is saved so the next launch
/// restores the same tabs.
@riverpod
class FilesWorkspaceController extends _$FilesWorkspaceController {
  @override
  FilesWorkspace build() =>
      ref.read(filesPreferencesProvider).value?.workspace ??
      FilesWorkspace.initial();

  /// Applies the tabs saved at the last run. Called once, when the saved
  /// state loads after [build].
  void restore(FilesWorkspace? saved) {
    if (saved == null) return;
    state = saved;
  }

  void open(FolderPath path) {
    _commit(
      state.mapActive((tab) => tab.mapFocused((pane) => pane.visit(path))),
    );
    unawaited(ref.read(filesPreferencesProvider.notifier).recordRecent(path));
  }

  /// Shows [path] in place of the open folder, without a step in Back or
  /// Recent: another version of the same backup folder.
  void replace(FolderPath path) => _commit(
    state.mapActive((tab) => tab.mapFocused((pane) => pane.replace(path))),
  );

  void openTab(FolderPath path) => _commit(state.openTab(path));

  void closeTab(int index) => _commit(state.closeTab(index));

  void selectTab(int index) => _commit(state.selectTab(index));

  void back() =>
      _commit(state.mapActive((tab) => tab.mapFocused((pane) => pane.back())));

  void forward() => _commit(
    state.mapActive((tab) => tab.mapFocused((pane) => pane.forward())),
  );

  void toggleSplit() => _commit(state.mapActive((tab) => tab.toggleSplit()));

  void focusPane(int index) =>
      _commit(state.mapActive((tab) => tab.withFocus(index)));

  void _commit(FilesWorkspace next) {
    state = next;
    unawaited(ref.read(filesPreferencesProvider.notifier).saveWorkspace(next));
  }
}
