// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'files_preferences.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Favourites, Recent and the last desktop tabs, kept in the app's preferences.

@ProviderFor(FilesPreferences)
final filesPreferencesProvider = FilesPreferencesProvider._();

/// Favourites, Recent and the last desktop tabs, kept in the app's preferences.
final class FilesPreferencesProvider
    extends $AsyncNotifierProvider<FilesPreferences, FilesSavedState> {
  /// Favourites, Recent and the last desktop tabs, kept in the app's preferences.
  FilesPreferencesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'filesPreferencesProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$filesPreferencesHash();

  @$internal
  @override
  FilesPreferences create() => FilesPreferences();
}

String _$filesPreferencesHash() => r'0b03e374b57e4a0c3004724de04afa4ce6d723ba';

/// Favourites, Recent and the last desktop tabs, kept in the app's preferences.

abstract class _$FilesPreferences extends $AsyncNotifier<FilesSavedState> {
  FutureOr<FilesSavedState> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<AsyncValue<FilesSavedState>, FilesSavedState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<FilesSavedState>, FilesSavedState>,
              AsyncValue<FilesSavedState>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
