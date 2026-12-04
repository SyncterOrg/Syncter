import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/folder_sync/application/folder_sync_runner.dart';

void main() {
  test('poll delay backs off to the interval and stays there', () {
    const max = Duration(milliseconds: 500);
    var delay = const Duration(milliseconds: 50);
    final seen = <Duration>[delay];
    // A long sync polls thousands of times; doubling an uncapped delay
    // overflowed after ~48 polls and polled with no delay from then on.
    for (var i = 0; i < 5000; i++) {
      delay = nextPollDelay(delay, max);
      seen.add(delay);
    }
    expect(seen.take(5), const [
      Duration(milliseconds: 50),
      Duration(milliseconds: 100),
      Duration(milliseconds: 200),
      Duration(milliseconds: 400),
      Duration(milliseconds: 500),
    ]);
    expect(seen.skip(4), everyElement(max));
  });
}
