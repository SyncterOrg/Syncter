import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';

void main() {
  test('every user in one isolate shares a single database', () async {
    final ui = acquireAppDatabase();
    final background = acquireAppDatabase();
    expect(identical(ui, background), isTrue);

    // The first release keeps the connection open for the other user.
    await releaseAppDatabase();
    expect(identical(acquireAppDatabase(), ui), isTrue);
    await releaseAppDatabase();

    // The last release closes it; the next user gets a fresh instance.
    await releaseAppDatabase();
    final next = acquireAppDatabase();
    expect(identical(next, ui), isFalse);
    await releaseAppDatabase();
  });
}
