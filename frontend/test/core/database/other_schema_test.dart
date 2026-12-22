import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';

void main() {
  Future<void> expectRefused(int step, bool Function(Object) isCause) async {
    final folder = await Directory.systemTemp.createTemp('syncter-schema');
    addTearDown(() => folder.delete(recursive: true));
    final file = File('${folder.path}/syncter.sqlite');
    final other = AppDatabase.test(NativeDatabase(file));
    await other.customStatement(
      'INSERT INTO app_preferences ("key", "value") VALUES (\'a\', \'b\')',
    );
    final version = other.schemaVersion + step;
    await other.customStatement('PRAGMA user_version = $version');
    await other.close();
    final before = await file.readAsBytes();

    // As the app opens it: in the background.
    final own = AppDatabase.test(NativeDatabase.createInBackground(file));
    await expectLater(
      own.select(own.appPreferences).get(),
      throwsA(predicate(isCause)),
    );
    await own.close();

    expect(await file.readAsBytes(), before);
  }

  test(
    'a database of a newer Syncter stays as it is',
    () => expectRefused(1, NewerDatabaseException.isCauseOf),
  );

  test(
    'a database with an older schema stays as it is',
    () => expectRefused(-1, OlderDatabaseException.isCauseOf),
  );
}
