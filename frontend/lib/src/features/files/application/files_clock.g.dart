// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'files_clock.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The time Files shows as "now" (Today, Yesterday, the restore name's year).
/// Tests override it, so no expectation depends on the day they run.

@ProviderFor(filesClock)
final filesClockProvider = FilesClockProvider._();

/// The time Files shows as "now" (Today, Yesterday, the restore name's year).
/// Tests override it, so no expectation depends on the day they run.

final class FilesClockProvider
    extends
        $FunctionalProvider<
          DateTime Function(),
          DateTime Function(),
          DateTime Function()
        >
    with $Provider<DateTime Function()> {
  /// The time Files shows as "now" (Today, Yesterday, the restore name's year).
  /// Tests override it, so no expectation depends on the day they run.
  FilesClockProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'filesClockProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$filesClockHash();

  @$internal
  @override
  $ProviderElement<DateTime Function()> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  DateTime Function() create(Ref ref) {
    return filesClock(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DateTime Function() value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DateTime Function()>(value),
    );
  }
}

String _$filesClockHash() => r'd777bf34c8a03a1aa928b60977aa6be1039b959b';
