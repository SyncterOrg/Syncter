// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'thumbnail_queue.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The thumbnail queue shared by every folder view. Kept alive so the limit
/// holds across folders.

@ProviderFor(thumbnailQueue)
final thumbnailQueueProvider = ThumbnailQueueProvider._();

/// The thumbnail queue shared by every folder view. Kept alive so the limit
/// holds across folders.

final class ThumbnailQueueProvider
    extends $FunctionalProvider<ThumbnailQueue, ThumbnailQueue, ThumbnailQueue>
    with $Provider<ThumbnailQueue> {
  /// The thumbnail queue shared by every folder view. Kept alive so the limit
  /// holds across folders.
  ThumbnailQueueProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'thumbnailQueueProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$thumbnailQueueHash();

  @$internal
  @override
  $ProviderElement<ThumbnailQueue> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ThumbnailQueue create(Ref ref) {
    return thumbnailQueue(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ThumbnailQueue value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ThumbnailQueue>(value),
    );
  }
}

String _$thumbnailQueueHash() => r'48a15a43d2253321af43a182852e2e30f227f35f';
