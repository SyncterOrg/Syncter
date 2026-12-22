import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/platform/app_runtime.dart';

/// The runtime capabilities the screens use. Defaults to the build's real
/// profile; tests override it to exercise the standalone web variants.
final appRuntimeProfileProvider = Provider<AppRuntimeProfile>(
  (ref) => AppRuntime.profile,
);
