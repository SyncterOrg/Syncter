import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'storage_check.g.dart';

/// What the last look at a backup's storage found.
///
/// `error` is why the storage could not be opened, or null when it could.
/// `unreadable` counts the versions that are there but could not be read.
typedef StorageCheckResult = ({Object? error, int unreadable});

/// The last look at one backup's storage. The version list keeps showing the
/// stored versions while the storage cannot be opened, so this says next to it
/// that they were not checked.
@Riverpod(keepAlive: true)
class StorageCheck extends _$StorageCheck {
  @override
  StorageCheckResult build(String repositoryId) => (error: null, unreadable: 0);

  void passed({int? unreadable}) {
    if (!ref.mounted) return;
    state = (error: null, unreadable: unreadable ?? state.unreadable);
  }

  void failed(Object error) {
    if (!ref.mounted) return;
    state = (error: error, unreadable: state.unreadable);
  }
}
