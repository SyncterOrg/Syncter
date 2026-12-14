import 'package:battery_plus/battery_plus.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/sync/data/device_conditions.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart';

/// Never touches a platform channel: the state is whatever the test set.
class _FakeBattery implements Battery {
  _FakeBattery({this.state = BatteryState.unknown, this.level = 100});

  BatteryState state;
  int level;
  bool throwOnRead = false;
  int reads = 0;

  @override
  Future<BatteryState> get batteryState async {
    reads++;
    if (throwOnRead) throw StateError('battery unreadable');
    return state;
  }

  @override
  Future<int> get batteryLevel async {
    reads++;
    if (throwOnRead) throw StateError('battery unreadable');
    return level;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeConnectivity implements Connectivity {
  _FakeConnectivity([this.results = const [ConnectivityResult.wifi]]);

  List<ConnectivityResult> results;
  bool throwOnRead = false;
  int reads = 0;

  @override
  Future<List<ConnectivityResult>> checkConnectivity() async {
    reads++;
    if (throwOnRead) throw StateError('connectivity unreadable');
    return results;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('battery rules', () {
    test('an unknown battery state blocks nothing', () async {
      final battery = _FakeBattery(state: BatteryState.unknown, level: 5);
      final conditions = DeviceConditions(battery: battery);

      expect(
        await conditions.blockedReason(
          batteryAware: true,
          chargingOnly: true,
          network: NetworkConstraint.any,
        ),
        isNull,
      );
    });

    test('a charging device blocks nothing', () async {
      final battery = _FakeBattery(state: BatteryState.charging, level: 5);
      final conditions = DeviceConditions(battery: battery);

      expect(
        await conditions.blockedReason(
          batteryAware: true,
          chargingOnly: true,
          network: NetworkConstraint.any,
        ),
        isNull,
      );
    });

    test('a battery-aware run on a low battery waits', () async {
      final battery = _FakeBattery(state: BatteryState.discharging, level: 15);
      final conditions = DeviceConditions(battery: battery);

      expect(
        await conditions.blockedReason(
          batteryAware: true,
          chargingOnly: false,
          network: NetworkConstraint.any,
        ),
        'battery below 20%',
      );
    });

    test('a charging-only run on battery waits for a charger first', () async {
      final battery = _FakeBattery(state: BatteryState.discharging, level: 80);
      final conditions = DeviceConditions(battery: battery);

      expect(
        await conditions.blockedReason(
          batteryAware: true,
          chargingOnly: true,
          network: NetworkConstraint.any,
        ),
        'waiting for a charger',
      );
    });

    test('an unreadable battery blocks nothing', () async {
      final battery = _FakeBattery()
        ..state = BatteryState.discharging
        ..throwOnRead = true;
      final conditions = DeviceConditions(battery: battery);

      expect(
        await conditions.blockedReason(
          batteryAware: true,
          chargingOnly: true,
          network: NetworkConstraint.any,
        ),
        isNull,
      );
    });

    test('no battery rule reads no battery state', () async {
      final battery = _FakeBattery(state: BatteryState.discharging, level: 5);
      final conditions = DeviceConditions(battery: battery);

      expect(
        await conditions.blockedReason(
          batteryAware: false,
          chargingOnly: false,
          network: NetworkConstraint.any,
        ),
        isNull,
      );
      expect(battery.reads, 0);
    });
  });

  group('network rules', () {
    test('wifi allows the run', () async {
      final connectivity = _FakeConnectivity([ConnectivityResult.wifi]);
      final conditions = DeviceConditions(connectivity: connectivity);

      expect(
        await conditions.blockedReason(
          batteryAware: false,
          chargingOnly: false,
          network: NetworkConstraint.wifiOnly,
        ),
        isNull,
      );
    });

    test('mobile only blocks the run', () async {
      final connectivity = _FakeConnectivity([ConnectivityResult.mobile]);
      final conditions = DeviceConditions(connectivity: connectivity);

      expect(
        await conditions.blockedReason(
          batteryAware: false,
          chargingOnly: false,
          network: NetworkConstraint.wifiOnly,
        ),
        'waiting for Wi-Fi',
      );
    });

    test('mobile plus wifi allows the run', () async {
      final connectivity = _FakeConnectivity([
        ConnectivityResult.mobile,
        ConnectivityResult.wifi,
      ]);
      final conditions = DeviceConditions(connectivity: connectivity);

      expect(
        await conditions.blockedReason(
          batteryAware: false,
          chargingOnly: false,
          network: NetworkConstraint.wifiOnly,
        ),
        isNull,
      );
    });

    test('offline allows the run', () async {
      final connectivity = _FakeConnectivity([ConnectivityResult.none]);
      final conditions = DeviceConditions(connectivity: connectivity);

      expect(
        await conditions.blockedReason(
          batteryAware: false,
          chargingOnly: false,
          network: NetworkConstraint.wifiOnly,
        ),
        isNull,
      );
    });

    test('an unreadable connectivity blocks nothing', () async {
      final connectivity = _FakeConnectivity([ConnectivityResult.mobile])
        ..throwOnRead = true;
      final conditions = DeviceConditions(connectivity: connectivity);

      expect(
        await conditions.blockedReason(
          batteryAware: false,
          chargingOnly: false,
          network: NetworkConstraint.wifiOnly,
        ),
        isNull,
      );
    });

    test('unmeteredOnly behaves like wifiOnly', () async {
      final connectivity = _FakeConnectivity([ConnectivityResult.mobile]);
      final conditions = DeviceConditions(connectivity: connectivity);

      expect(
        await conditions.blockedReason(
          batteryAware: false,
          chargingOnly: false,
          network: NetworkConstraint.unmeteredOnly,
        ),
        'waiting for Wi-Fi',
      );
    });

    test('network any reads no connectivity', () async {
      final connectivity = _FakeConnectivity([ConnectivityResult.mobile]);
      final conditions = DeviceConditions(connectivity: connectivity);

      expect(
        await conditions.blockedReason(
          batteryAware: false,
          chargingOnly: false,
          network: NetworkConstraint.any,
        ),
        isNull,
      );
      expect(connectivity.reads, 0);
    });
  });
}
