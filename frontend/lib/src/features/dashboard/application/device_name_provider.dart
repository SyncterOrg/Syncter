import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../data/current_device_name.dart';

part 'device_name_provider.g.dart';

/// Shown while the device name loads and when the system has none.
const fallbackDeviceName = 'This device';

typedef DeviceNameLookup = Future<String?> Function();

/// The platform lookup (computer sharing/host names, Android device name or
/// model, iOS device name); tests override it with fakes.
@Riverpod(keepAlive: true)
DeviceNameLookup deviceNameLookup(Ref ref) => currentDeviceName;

/// The friendly device name for the empty Backup card and the phone's own
/// backup row. Loaded once per launch; it shows [fallbackDeviceName] while it
/// loads or fails.
@Riverpod(keepAlive: true)
Future<String> deviceName(Ref ref) async {
  final lookup = ref.watch(deviceNameLookupProvider);
  final name = (await lookup())?.trim() ?? '';
  return name.isEmpty ? fallbackDeviceName : name;
}
