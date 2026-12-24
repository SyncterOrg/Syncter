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
///
/// Kept alive: the screen may leave before an engine call ends.

@ProviderFor(FileActionsController)
final fileActionsControllerProvider = FileActionsControllerProvider._();

/// New folder, rename, delete, and copy or move. Each call reads the
/// place's capabilities first, then runs the engine call, then refreshes the
/// folders it changed.
///
/// Kept alive: the screen may leave before an engine call ends.
final class FileActionsControllerProvider
    extends $NotifierProvider<FileActionsController, void> {
  /// New folder, rename, delete, and copy or move. Each call reads the
  /// place's capabilities first, then runs the engine call, then refreshes the
  /// folders it changed.
  ///
  /// Kept alive: the screen may leave before an engine call ends.
  FileActionsControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'fileActionsControllerProvider',
        isAutoDispose: false,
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
    r'0d1c3aa83e279a88a385e65c3f3ede548de7e21c';

/// New folder, rename, delete, and copy or move. Each call reads the
/// place's capabilities first, then runs the engine call, then refreshes the
/// folders it changed.
///
/// Kept alive: the screen may leave before an engine call ends.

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
