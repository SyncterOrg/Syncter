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
  bool throwOnLevel = false;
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
    if (throwOnRead || throwOnLevel) throw StateError('battery unreadable');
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
  group('what the engine hears about a phone', () {
    test('the charge counts only without a charger', () async {
      Future<({int batteryPercent, bool charging, String network})> read(
        BatteryState state,
      ) => DeviceConditions(
        battery: _FakeBattery(state: state, level: 12),
        connectivity: _FakeConnectivity([ConnectivityResult.mobile]),
      ).read();

      expect(await read(BatteryState.discharging), (
        batteryPercent: 12,
        charging: false,
        network: 'cellular',
      ));
      expect(await read(BatteryState.charging), (
        batteryPercent: 100,
        charging: true,
        network: 'cellular',
      ));
    });

    test('Wi-Fi beside mobile data counts as Wi-Fi, none as offline', () async {
      Future<String> network(List<ConnectivityResult> results) async =>
          (await DeviceConditions(
            battery: _FakeBattery(),
            connectivity: _FakeConnectivity(results),
          ).read()).network;

      expect(
        await network([ConnectivityResult.mobile, ConnectivityResult.wifi]),
        'wifi',
      );
      expect(await network([ConnectivityResult.none]), 'offline');
    });

    test('what cannot be read blocks nothing', () async {
      final read = await DeviceConditions(
        battery: _FakeBattery()..throwOnRead = true,
        connectivity: _FakeConnectivity()..throwOnRead = true,
      ).read();
      expect(read, (batteryPercent: 100, charging: true, network: 'wifi'));
    });
  });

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

    test('a charging-only run waits only when the battery is low', () async {
      Future<String?> reasonAt(int level) =>
          DeviceConditions(
            battery: _FakeBattery(
              state: BatteryState.discharging,
              level: level,
            ),
          ).blockedReason(
            batteryAware: false,
            chargingOnly: true,
            network: NetworkConstraint.any,
          );

      expect(await reasonAt(20), isNull);
      expect(await reasonAt(19), 'battery below 20%');
    });

    test('both switches wait only below 20% while unplugged', () async {
      Future<String?> reasonAt(int level, {bool plugged = false}) =>
          DeviceConditions(
            battery: _FakeBattery(
              state: plugged
                  ? BatteryState.connectedNotCharging
                  : BatteryState.discharging,
              level: level,
            ),
          ).blockedReason(
            batteryAware: true,
            chargingOnly: true,
            network: NetworkConstraint.any,
          );

      expect(await reasonAt(15), 'battery below 20%');
      expect(await reasonAt(19), 'battery below 20%');
      expect(await reasonAt(20), isNull);
      expect(await reasonAt(90), isNull);
      expect(await reasonAt(5, plugged: true), isNull);
    });

    test('neither battery switch blocks a low battery', () async {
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
    });

    test('an unreadable battery percentage blocks nothing', () async {
      final battery = _FakeBattery(state: BatteryState.discharging, level: 5)
        ..throwOnLevel = true;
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
