import 'folder_sync_workdir_stub.dart'
    if (dart.library.io) 'folder_sync_workdir_io.dart'
    as impl;

Future<String> createBisyncWorkdir(String pairId) =>
    impl.createBisyncWorkdir(pairId);

/// The folder of a pair's saved review and delete counts. The scheduler and
/// the command line use the same one, so each can confirm the other's stop.
Future<String> createSyncStateDir(String pairId) =>
    impl.createSyncStateDir(pairId);
