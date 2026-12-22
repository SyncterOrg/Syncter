// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'files_workspace.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Desktop tabs, back and forward. Every change is saved so the next launch
/// restores the same tabs.

@ProviderFor(FilesWorkspaceController)
final filesWorkspaceControllerProvider = FilesWorkspaceControllerProvider._();

/// Desktop tabs, back and forward. Every change is saved so the next launch
/// restores the same tabs.
final class FilesWorkspaceControllerProvider
    extends $NotifierProvider<FilesWorkspaceController, FilesWorkspace> {
  /// Desktop tabs, back and forward. Every change is saved so the next launch
  /// restores the same tabs.
  FilesWorkspaceControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'filesWorkspaceControllerProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$filesWorkspaceControllerHash();

  @$internal
  @override
  FilesWorkspaceController create() => FilesWorkspaceController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(FilesWorkspace value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<FilesWorkspace>(value),
    );
  }
}

String _$filesWorkspaceControllerHash() =>
    r'7c909ecff4b058b1f620bb88922eaa7cdc945d0a';

/// Desktop tabs, back and forward. Every change is saved so the next launch
/// restores the same tabs.

abstract class _$FilesWorkspaceController extends $Notifier<FilesWorkspace> {
  FilesWorkspace build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<FilesWorkspace, FilesWorkspace>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<FilesWorkspace, FilesWorkspace>,
              FilesWorkspace,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
