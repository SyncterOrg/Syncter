import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';

void main() {
  test('a database of a newer Syncter stays as it is', () async {
    final folder = await Directory.systemTemp.createTemp('syncter-newer');
    addTearDown(() => folder.delete(recursive: true));
    final file = File('${folder.path}/syncter.sqlite');
    final newer = AppDatabase.test(NativeDatabase(file));
    await newer.customStatement(
      'INSERT INTO app_preferences ("key", "value") VALUES (\'a\', \'b\')',
    );
    final version = newer.schemaVersion + 1;
    await newer.customStatement('PRAGMA user_version = $version');
    await newer.close();
    final before = await file.readAsBytes();

    // As the app opens it: in the background.
    final older = AppDatabase.test(NativeDatabase.createInBackground(file));
    await expectLater(
      older.select(older.appPreferences).get(),
      throwsA(predicate(NewerDatabaseException.isCauseOf)),
    );
    await older.close();

    expect(await file.readAsBytes(), before);
  });
}
