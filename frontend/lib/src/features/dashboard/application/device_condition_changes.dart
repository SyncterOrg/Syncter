import 'dart:async';

import 'package:battery_plus/battery_plus.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'device_condition_changes.g.dart';

/// Counts the moments at which a backup that waits for power or a network may
/// be able to run: the charger or the network changed, or the app came back.
@riverpod
Stream<int> deviceConditionChanges(Ref ref) {
  final changes = StreamController<int>();
  var count = 0;
  void onChange([Object? _]) => changes.add(++count);
  // A platform without this information never blocks a backup on it.
  void onError(Object error) =>
      debugPrint('[DeviceConditionChanges] not reported: $error');

  final power = Battery().onBatteryStateChanged.listen(
    onChange,
    onError: onError,
  );
  final network = Connectivity().onConnectivityChanged.listen(
    onChange,
    onError: onError,
  );
  final lifecycle = AppLifecycleListener(onResume: onChange);
  ref.onDispose(() {
    unawaited(power.cancel());
    unawaited(network.cancel());
    lifecycle.dispose();
    unawaited(changes.close());
  });
  return changes.stream;
}
