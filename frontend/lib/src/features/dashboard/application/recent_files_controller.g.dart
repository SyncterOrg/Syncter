// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'recent_files_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Reads the first three files from the selected backup's latest version.
///
/// Recent-file cards are a consumer affordance, not a metadata cache. The
/// provider is auto-disposed and is only requested while the home screen is
/// visible. Failures are allowed to bubble so the home screen can omit the
/// section without blocking the primary backup status.

@ProviderFor(recentFiles)
final recentFilesProvider = RecentFilesFamily._();

/// Reads the first three files from the selected backup's latest version.
///
/// Recent-file cards are a consumer affordance, not a metadata cache. The
/// provider is auto-disposed and is only requested while the home screen is
/// visible. Failures are allowed to bubble so the home screen can omit the
/// section without blocking the primary backup status.

final class RecentFilesProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<RecentFile>>,
          List<RecentFile>,
          FutureOr<List<RecentFile>>
        >
    with $FutureModifier<List<RecentFile>>, $FutureProvider<List<RecentFile>> {
  /// Reads the first three files from the selected backup's latest version.
  ///
  /// Recent-file cards are a consumer affordance, not a metadata cache. The
  /// provider is auto-disposed and is only requested while the home screen is
  /// visible. Failures are allowed to bubble so the home screen can omit the
  /// section without blocking the primary backup status.
  RecentFilesProvider._({
    required RecentFilesFamily super.from,
    required RepositoryConfig super.argument,
  }) : super(
         retry: null,
         name: r'recentFilesProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$recentFilesHash();

  @override
  String toString() {
    return r'recentFilesProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<List<RecentFile>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<RecentFile>> create(Ref ref) {
    final argument = this.argument as RepositoryConfig;
    return recentFiles(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is RecentFilesProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$recentFilesHash() => r'10e83702151e12be7b5bf2bf6e56c8d599f3f2e2';

/// Reads the first three files from the selected backup's latest version.
///
/// Recent-file cards are a consumer affordance, not a metadata cache. The
/// provider is auto-disposed and is only requested while the home screen is
/// visible. Failures are allowed to bubble so the home screen can omit the
/// section without blocking the primary backup status.

final class RecentFilesFamily extends $Family
    with
        $FunctionalFamilyOverride<
          FutureOr<List<RecentFile>>,
          RepositoryConfig
        > {
  RecentFilesFamily._()
    : super(
        retry: null,
        name: r'recentFilesProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Reads the first three files from the selected backup's latest version.
  ///
  /// Recent-file cards are a consumer affordance, not a metadata cache. The
  /// provider is auto-disposed and is only requested while the home screen is
  /// visible. Failures are allowed to bubble so the home screen can omit the
  /// section without blocking the primary backup status.

  RecentFilesProvider call(RepositoryConfig repository) =>
      RecentFilesProvider._(argument: repository, from: this);

  @override
  String toString() => r'recentFilesProvider';
}
