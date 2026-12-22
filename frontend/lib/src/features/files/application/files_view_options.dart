import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../domain/file_view.dart';
import 'files_preferences.dart';

part 'files_view_options.g.dart';

/// View, sort and type filter of one place, saved across launches. Before the
/// saved state loads, and for a place never saved, the defaults apply.
@riverpod
class FilesViewOptionsController extends _$FilesViewOptionsController {
  late String _placeId;

  @override
  FileViewOptions build(String placeId) {
    _placeId = placeId;
    final saved = ref.watch(filesPreferencesProvider).value;
    return saved?.viewFor(placeId) ?? const FileViewOptions();
  }

  void setLayout(FilesLayout layout) => _set(state.copyWith(layout: layout));

  void setSort(FilesSort sort) => _set(state.copyWith(sort: sort));

  void setType(FilesTypeFilter type) => _set(state.copyWith(type: type));

  void _set(FileViewOptions next) {
    state = next;
    unawaited(
      ref.read(filesPreferencesProvider.notifier).setPlaceView(_placeId, next),
    );
  }
}
