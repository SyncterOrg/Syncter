import 'folder_sync_workdir_stub.dart'
    if (dart.library.io) 'folder_sync_workdir_io.dart'
    as impl;

Future<String> createBisyncWorkdir(String pairId) =>
    impl.createBisyncWorkdir(pairId);
