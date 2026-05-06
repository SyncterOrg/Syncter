// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'repository.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning

@ProviderFor(ffiRepository)
const ffiRepositoryProvider = FfiRepositoryProvider._();

final class FfiRepositoryProvider
    extends $FunctionalProvider<FFIRepository, FFIRepository, FFIRepository>
    with $Provider<FFIRepository> {
  const FfiRepositoryProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'ffiRepositoryProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$ffiRepositoryHash();

  @$internal
  @override
  $ProviderElement<FFIRepository> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  FFIRepository create(Ref ref) {
    return ffiRepository(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(FFIRepository value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<FFIRepository>(value),
    );
  }
}

String _$ffiRepositoryHash() => r'5658a221118b13a2a5969e270eeeb345b8a44edf';
