import 'package:flutter/foundation.dart';
import 'package:syncter/src/features/permissions/data/storage_access_service.dart';
import 'package:syncter/src/features/permissions/domain/storage_access.dart';

/// An Android phone with file access off. The person turns it on when asked if
/// [grants] is true.
class FakeStorageAccess extends StorageAccessService {
  FakeStorageAccess({this.allowed = false, this.grants = false})
    : super(platform: TargetPlatform.android);

  bool allowed;
  bool grants;
  int requests = 0;

  @override
  Future<StorageAccessStatus> status() async => allowed
      ? const StorageAccessStatus.granted()
      : const StorageAccessStatus.denied();

  @override
  Future<StorageAccessStatus> request() {
    requests++;
    allowed = grants;
    return status();
  }
}
