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
    r'0beb625494874f1268b55d80f6af4a33498dd58e';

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
