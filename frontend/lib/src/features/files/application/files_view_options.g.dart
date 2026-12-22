// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'files_view_options.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// View, sort and type filter of one place, saved across launches. Before the
/// saved state loads, and for a place never saved, the defaults apply.

@ProviderFor(FilesViewOptionsController)
final filesViewOptionsControllerProvider = FilesViewOptionsControllerFamily._();

/// View, sort and type filter of one place, saved across launches. Before the
/// saved state loads, and for a place never saved, the defaults apply.
final class FilesViewOptionsControllerProvider
    extends $NotifierProvider<FilesViewOptionsController, FileViewOptions> {
  /// View, sort and type filter of one place, saved across launches. Before the
  /// saved state loads, and for a place never saved, the defaults apply.
  FilesViewOptionsControllerProvider._({
    required FilesViewOptionsControllerFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'filesViewOptionsControllerProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$filesViewOptionsControllerHash();

  @override
  String toString() {
    return r'filesViewOptionsControllerProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  FilesViewOptionsController create() => FilesViewOptionsController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(FileViewOptions value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<FileViewOptions>(value),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is FilesViewOptionsControllerProvider &&
        other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$filesViewOptionsControllerHash() =>
    r'27fe974f534089b93601d78f28de9f2c5c34891c';

/// View, sort and type filter of one place, saved across launches. Before the
/// saved state loads, and for a place never saved, the defaults apply.

final class FilesViewOptionsControllerFamily extends $Family
    with
        $ClassFamilyOverride<
          FilesViewOptionsController,
          FileViewOptions,
          FileViewOptions,
          FileViewOptions,
          String
        > {
  FilesViewOptionsControllerFamily._()
    : super(
        retry: null,
        name: r'filesViewOptionsControllerProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// View, sort and type filter of one place, saved across launches. Before the
  /// saved state loads, and for a place never saved, the defaults apply.

  FilesViewOptionsControllerProvider call(String placeId) =>
      FilesViewOptionsControllerProvider._(argument: placeId, from: this);

  @override
  String toString() => r'filesViewOptionsControllerProvider';
}

/// View, sort and type filter of one place, saved across launches. Before the
/// saved state loads, and for a place never saved, the defaults apply.

abstract class _$FilesViewOptionsController extends $Notifier<FileViewOptions> {
  late final _$args = ref.$arg as String;
  String get placeId => _$args;

  FileViewOptions build(String placeId);
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<FileViewOptions, FileViewOptions>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<FileViewOptions, FileViewOptions>,
              FileViewOptions,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, () => build(_$args));
  }
}
