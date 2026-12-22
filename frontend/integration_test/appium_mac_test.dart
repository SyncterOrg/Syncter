import 'package:appium_flutter_server/appium_flutter_server.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:syncter/src/app.dart';

import 'support/temp_app_data.dart';

/// macOS entry point for the Appium Flutter Integration Driver.
///
/// Pumps the app directly (like the Android target) so the test harness does
/// not execute `window_manager` startup, which exits under `flutter test`.
void main() {
  initializeTest(
    callback: (tester) async {
      await useTemporaryAppData();
      await tester.pumpWidget(const ProviderScope(child: MyApp()));
      await tester.pump();
    },
  );
}
