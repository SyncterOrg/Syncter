import 'package:appium_flutter_server/appium_flutter_server.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:syncter/src/app.dart';

import 'support/temp_app_data.dart';

/// Entry point for the Appium Flutter Integration Driver
/// (`appium-flutter-integration-driver`).
///
/// Build with, for example:
///   flutter build apk --debug -t integration_test/appium_test.dart
/// then attach an Appium session with
///   appium:automationName = FlutterIntegration.
void main() {
  initializeTest(
    callback: (tester) async {
      await useTemporaryAppData();
      await tester.pumpWidget(const ProviderScope(child: MyApp()));
    },
  );
}
