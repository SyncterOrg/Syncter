// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'files_preferences.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Favourites, Recent and the last desktop tabs, kept in the app's preferences.
///
/// Kept alive: it outlives the screens that read it, and a write must not race
/// a dispose.

@ProviderFor(FilesPreferences)
final filesPreferencesProvider = FilesPreferencesProvider._();

/// Favourites, Recent and the last desktop tabs, kept in the app's preferences.
///
/// Kept alive: it outlives the screens that read it, and a write must not race
/// a dispose.
final class FilesPreferencesProvider
    extends $AsyncNotifierProvider<FilesPreferences, FilesSavedState> {
  /// Favourites, Recent and the last desktop tabs, kept in the app's preferences.
  ///
  /// Kept alive: it outlives the screens that read it, and a write must not race
  /// a dispose.
  FilesPreferencesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'filesPreferencesProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$filesPreferencesHash();

  @$internal
  @override
  FilesPreferences create() => FilesPreferences();
}

String _$filesPreferencesHash() => r'1a5ff62d853f3c5c9dd107846c5df90f21723fec';

/// Favourites, Recent and the last desktop tabs, kept in the app's preferences.
///
/// Kept alive: it outlives the screens that read it, and a write must not race
/// a dispose.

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
