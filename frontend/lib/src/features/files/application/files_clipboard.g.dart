// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'files_clipboard.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(FilesClipboardController)
final filesClipboardControllerProvider = FilesClipboardControllerProvider._();

final class FilesClipboardControllerProvider
    extends $NotifierProvider<FilesClipboardController, FilesClipboardState?> {
  FilesClipboardControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'filesClipboardControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$filesClipboardControllerHash();

  @$internal
  @override
  FilesClipboardController create() => FilesClipboardController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(FilesClipboardState? value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<FilesClipboardState?>(value),
    );
  }
}

String _$filesClipboardControllerHash() =>
    r'287165e4b42fb20bad65d6c2e0d8b93b7df9f7bc';

abstract class _$FilesClipboardController
    extends $Notifier<FilesClipboardState?> {
  FilesClipboardState? build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<FilesClipboardState?, FilesClipboardState?>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<FilesClipboardState?, FilesClipboardState?>,
              FilesClipboardState?,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
