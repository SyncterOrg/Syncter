import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/storage_access_service.dart';

/// Whether a folder of this device can be chosen. Android hides most files
/// until the person allows file access, so it asks for that first.
Future<bool> askForFileAccess(WidgetRef ref) async {
  final storage = ref.read(storageAccessServiceProvider);
  return (await storage.status()).isAllowed ||
      (await storage.request()).isAllowed;
}
