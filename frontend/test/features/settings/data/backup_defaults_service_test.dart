import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/ffi/bridge.dart';
import 'package:syncter/src/features/settings/data/backup_defaults_service.dart';

void main() {
  late AppDatabase database;

  setUp(() {
    database = AppDatabase.test(NativeDatabase.memory());
    FFIBridge.debugSyncCallOverride = (_, _) => {'success': true};
  });

  tearDown(() async {
    FFIBridge.debugSyncCallOverride = null;
    await database.close();
  });

  test('defaults start at their built-ins and are saved', () async {
    final service = BackupDefaultsService(database);
    final defaults = await service.getGlobalDefaults();
    expect(defaults.compression, kBackupCompressionAuto);
    expect(defaults.browseCacheMemoryCapMB, 512);

    await service.setGlobalCompression(kBackupCompressionFastest);
    await service.setBrowseCacheMemoryCap(256);

    final saved = await BackupDefaultsService(database).getGlobalDefaults();
    expect(saved.compression, kBackupCompressionFastest);
    expect(saved.browseCacheMemoryCapMB, 256);
  });
}
