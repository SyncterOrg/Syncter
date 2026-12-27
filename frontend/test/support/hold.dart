import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/widgets/tone/tone_hold_button.dart';

/// Holds the one [ToneHoldButton] on the screen until it confirms.
Future<void> holdToConfirm(WidgetTester tester) async {
  final gesture = await tester.startGesture(
    tester.getCenter(find.byType(ToneHoldButton)),
  );
  // A scroll view above the button delays its tap down by this long.
  await tester.pump(kPressTimeout);
  await tester.pump();
  // An animation completes on the first frame past its duration.
  await tester.pump(toneHoldDuration + const Duration(milliseconds: 20));
  await gesture.up();
  await tester.pump();
}
