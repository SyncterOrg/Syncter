/// Watches one local sync root and emits a debounced change signal.
abstract class FolderSyncWatcher {
  Future<void> start({
    required String path,
    required Duration debounce,
    required void Function() onChange,
  });

  Future<void> stop();
}
