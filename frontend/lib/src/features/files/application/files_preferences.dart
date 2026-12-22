import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../domain/file_view.dart';
import '../domain/files_saved_state.dart';
import '../domain/folder_path.dart';
import 'files_providers.dart';

part 'files_preferences.g.dart';

/// Favourites, Recent and the last desktop tabs, kept in the app's preferences.
@riverpod
class FilesPreferences extends _$FilesPreferences {
  @override
  Future<FilesSavedState> build() async {
    // Saved state outlives the screens that read it; writes must not race a dispose.
    ref.keepAlive();
    final raw = await ref.watch(filesPreferencesStoreProvider).read();
    return _decode(raw);
  }

  Future<void> recordRecent(FolderPath path) =>
      _update((saved) => saved.withRecent(path));

  /// Pins or unpins a folder in Favourites.
  Future<void> toggleFavourite(FolderPath path) =>
      _update((saved) => saved.withFavouriteToggled(path));

  /// Saves the view, sort and type filter of one place.
  Future<void> setPlaceView(String placeId, FileViewOptions options) => _update(
    (saved) =>
        saved.copyWith(placeViews: {...saved.placeViews, placeId: options}),
  );

  Future<void> saveWorkspace(FilesWorkspace workspace) =>
      _update((saved) => saved.copyWith(workspace: workspace));

  Future<void> setFolderName(String id, String name) => _update(
    (saved) => saved.copyWith(folderNames: {...saved.folderNames, id: name}),
  );

  Future<void> removeFolderName(String id) => _update((saved) {
    final names = {...saved.folderNames}..remove(id);
    return saved.copyWith(folderNames: names);
  });

  Future<void> _update(FilesSavedState Function(FilesSavedState) change) async {
    // Several changes can wait for the first load. Each one builds on the
    // state the change before it left, not on the loaded one.
    if (!state.hasValue) await future;
    final next = change(state.requireValue);
    state = AsyncData(next);
    final store = ref.read(filesPreferencesStoreProvider);
    try {
      await store.write(jsonEncode(next.toJson()));
    } catch (error) {
      debugPrint('[FilesPreferences] save failed: ${error.runtimeType}');
    }
  }

  static FilesSavedState _decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const FilesSavedState();
    try {
      return FilesSavedState.fromJson(
        Map<String, dynamic>.from(jsonDecode(raw) as Map),
      );
    } catch (error) {
      debugPrint('[FilesPreferences] unreadable state: ${error.runtimeType}');
      return const FilesSavedState();
    }
  }
}
