import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/platform/folder_access.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('org.syncter/folder_access');
  late AppDatabase db;
  final calls = <MethodCall>[];

  setUp(() {
    db = AppDatabase.test(NativeDatabase.memory());
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'create') return 'bm:${call.arguments['path']}';
          final bookmark = call.arguments['bookmark'] as String;
          // The second folder's bookmark went stale and is refreshed.
          return {
            'granted': true,
            'bookmark': bookmark.endsWith('/b') ? 'bm:/b:fresh' : null,
          };
        });
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await db.close();
  });

  test(
    'remembered folders are reopened and stale bookmarks refreshed',
    () async {
      final service = FolderAccessService(db, enabled: true);
      await service.remember('/a');
      await service.remember('/b');

      expect(await service.restoreAll(), 2);
      expect(
        calls
            .where((c) => c.method == 'resolve')
            .map((c) => c.arguments['bookmark']),
        ['bm:/a', 'bm:/b'],
      );

      calls.clear();
      await service.restoreAll();
      expect(
        calls.map((c) => c.arguments['bookmark']),
        contains('bm:/b:fresh'),
      );
    },
  );

  test('items of a transfer are reopened until they are forgotten', () async {
    final service = FolderAccessService(db, enabled: true);
    await service.remember('/a');
    await service.rememberForTransfer('/upload.bin');
    await service.rememberForTransfer('/b');

    expect(await service.restoreAll(), 3);
    calls.clear();
    await service.restoreAll();
    expect(
      calls.map((c) => c.arguments['bookmark']),
      containsAll(['bm:/a', 'bm:/upload.bin', 'bm:/b:fresh']),
    );

    await service.forgetTransfers();
    calls.clear();
    expect(await service.restoreAll(), 1);
    expect(calls.single.arguments['bookmark'], 'bm:/a');
  });

  test('does nothing off macOS', () async {
    final service = FolderAccessService(db, enabled: false);
    await service.remember('/a');
    expect(await service.restoreAll(), 0);
    expect(calls, isEmpty);
  });
}
