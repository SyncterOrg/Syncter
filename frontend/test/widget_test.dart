// This is a basic Flutter widget test.
//
// To perform an interaction with a widget in your test, use the WidgetTester
// utility in the flutter_test package. For example, you can send tap and scroll
// gestures. You can also use WidgetTester to find child widgets in the widget
// tree, read text, and verify that the values of widget properties are correct.

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:syncter/src/app.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/features/app_lock/application/app_lock_controller.dart';
import 'package:syncter/src/features/app_lock/data/app_lock_store.dart';

void main() {
  testWidgets('Syncter app renders setup or dashboard', (tester) async {
    // Build our app and trigger a frame.
    FlutterSecureStorage.setMockInitialValues({});
    final database = AppDatabase.test(NativeDatabase.memory());
    addTearDown(database.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          // The Linux store reads a real file, and that never ends in fake
          // time.
          appLockStoreProvider.overrideWithValue(
            SecureAppLockStore(storage: const FlutterSecureStorage()),
          ),
        ],
        child: const MyApp(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byType(MaterialApp), findsOneWidget);
    expect(find.byType(AppRoot), findsOneWidget);
  });
}
