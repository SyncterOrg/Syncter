import 'package:battery_plus/battery_plus.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/sync_types.dart';

/// The device's power and network state, read on demand. Automatic runs ask
/// before they start; manual runs are never gated.
final deviceConditionsProvider = Provider<DeviceConditions>((ref) {
  return DeviceConditions();
});

class DeviceConditions {
  DeviceConditions({Battery? battery, Connectivity? connectivity})
    : _battery = battery ?? Battery(),
      _connectivity = connectivity ?? Connectivity();

  final Battery _battery;
  final Connectivity _connectivity;

  /// The charge below which a battery-aware or charging-only automatic run
  /// waits. With more charge, a run goes ahead without a charger.
  static const lowBatteryPercent = 20;

  /// Returns null when an automatic run may go, else a short reason.
  /// Mirrors go/internal/constraints: any read error behaves as a machine
  /// with no battery and blocks nothing.
  Future<String?> blockedReason({
    required bool batteryAware,
    required bool chargingOnly,
    required NetworkConstraint network,
  }) async {
    // Nothing is read when no rule is on.
    if (batteryAware || chargingOnly) {
      final reason = await _batteryBlockedReason();
      if (reason != null) return reason;
    }
    if (network != NetworkConstraint.any) {
      // shortcut: unmeteredOnly is treated like wifiOnly because
      // connectivity_plus exposes no metered flag; upgrade if a platform API
      // for metered networks is added.
      return _networkBlockedReason();
    }
    return null;
  }

  /// What the engine needs to know about a phone. Anything that cannot be read
  /// counts as a value that blocks nothing.
  Future<({int batteryPercent, bool charging, String network})> read() async {
    var percent = 100;
    var charging = true;
    try {
      final state = await _battery.batteryState;
      if (state == BatteryState.discharging) {
        charging = false;
        percent = (await _battery.batteryLevel).clamp(0, 100);
      }
    } on Object {
      percent = 100;
      charging = true;
    }
    var network = 'wifi';
    try {
      final results = await _connectivity.checkConnectivity();
      if (results.contains(ConnectivityResult.wifi)) {
        network = 'wifi';
      } else if (results.contains(ConnectivityResult.ethernet)) {
        network = 'ethernet';
      } else if (results.contains(ConnectivityResult.mobile)) {
        network = 'cellular';
      } else if (results.every((r) => r == ConnectivityResult.none)) {
        network = 'offline';
      }
    } on Object {
      network = 'wifi';
    }
    return (batteryPercent: percent, charging: charging, network: network);
  }

  /// Fire when the charger or the network changed.
  List<Stream<Object?>> get changes => [
    _battery.onBatteryStateChanged,
    _connectivity.onConnectivityChanged,
  ];

  Future<String?> _batteryBlockedReason() async {
    try {
      final state = await _battery.batteryState;
      // unknown -> treat as no battery -> no battery block.
      if (state == BatteryState.unknown) return null;
      final onPower =
          state == BatteryState.charging ||
          state == BatteryState.full ||
          state == BatteryState.connectedNotCharging;
      if (!onPower) {
        final level = await _battery.batteryLevel;
        if (level < lowBatteryPercent) return 'battery below 20%';
      }
      return null;
    } on Object {
      // An unreadable power state behaves as a machine with no battery: it
      // must never block a run.
      return null;
    }
  }

  Future<String?> _networkBlockedReason() async {
    try {
      final results = await _connectivity.checkConnectivity();
      final onCellular = results.contains(ConnectivityResult.mobile);
      final onUnmetered =
          results.contains(ConnectivityResult.wifi) ||
          results.contains(ConnectivityResult.ethernet);
      // Offline is allowed: local repositories need no network.
      if (onCellular && !onUnmetered) return 'waiting for Wi-Fi';
      return null;
    } on Object {
      return null;
    }
  }
}
