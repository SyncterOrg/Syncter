// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'file_actions_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// New folder, rename, delete, and copy or move. Each call reads the
/// place's capabilities first, then runs the engine call, then refreshes the
/// folders it changed.

@ProviderFor(FileActionsController)
final fileActionsControllerProvider = FileActionsControllerProvider._();

/// New folder, rename, delete, and copy or move. Each call reads the
/// place's capabilities first, then runs the engine call, then refreshes the
/// folders it changed.
final class FileActionsControllerProvider
    extends $NotifierProvider<FileActionsController, void> {
  /// New folder, rename, delete, and copy or move. Each call reads the
  /// place's capabilities first, then runs the engine call, then refreshes the
  /// folders it changed.
  FileActionsControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'fileActionsControllerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$fileActionsControllerHash();

  @$internal
  @override
  FileActionsController create() => FileActionsController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(void value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<void>(value),
    );
  }
}

String _$fileActionsControllerHash() =>
    r'2256ccc6c4cbf4c541d5683ba95a588c04dd2237';

/// New folder, rename, delete, and copy or move. Each call reads the
/// place's capabilities first, then runs the engine call, then refreshes the
/// folders it changed.

abstract class _$FileActionsController extends $Notifier<void> {
  void build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<void, void>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<void, void>,
              void,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
