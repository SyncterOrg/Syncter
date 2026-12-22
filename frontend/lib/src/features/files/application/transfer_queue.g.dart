// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'transfer_queue.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// The transfer queue, polled from the engine once a second. Phones start the
/// queue while the app runs and stop it when the app leaves the screen.

@ProviderFor(TransferQueue)
final transferQueueProvider = TransferQueueProvider._();

/// The transfer queue, polled from the engine once a second. Phones start the
/// queue while the app runs and stop it when the app leaves the screen.
final class TransferQueueProvider
    extends $AsyncNotifierProvider<TransferQueue, List<TransferJob>> {
  /// The transfer queue, polled from the engine once a second. Phones start the
  /// queue while the app runs and stop it when the app leaves the screen.
  TransferQueueProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'transferQueueProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$transferQueueHash();

  @$internal
  @override
  TransferQueue create() => TransferQueue();
}

String _$transferQueueHash() => r'e0c08e7350e917972586459f5df54c12efc6e2af';

/// The transfer queue, polled from the engine once a second. Phones start the
/// queue while the app runs and stop it when the app leaves the screen.

abstract class _$TransferQueue extends $AsyncNotifier<List<TransferJob>> {
  FutureOr<List<TransferJob>> build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref =
        this.ref as $Ref<AsyncValue<List<TransferJob>>, List<TransferJob>>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<AsyncValue<List<TransferJob>>, List<TransferJob>>,
              AsyncValue<List<TransferJob>>,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
