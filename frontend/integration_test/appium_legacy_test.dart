import 'package:flutter_driver/driver_extension.dart';
import 'package:syncter/main.dart' as app;

import 'support/temp_app_data.dart';

/// Entry point for the legacy Appium Flutter Driver
/// (`appium/appium-flutter-driver`), which speaks the Dart VM service and
/// requires `enableFlutterDriverExtension()` before the app starts.
///
/// Build with:
///   flutter build apk --debug -t integration_test/appium_legacy_test.dart
/// then attach an Appium session with appium:automationName = Flutter.
Future<void> main() async {
  enableFlutterDriverExtension();
  await useTemporaryAppData();
  await app.main();
}
