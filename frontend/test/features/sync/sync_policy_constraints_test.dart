import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/widgets/tone/tone_illustration.dart';
import 'package:syncter/src/features/sync/data/device_conditions.dart';
import 'package:syncter/src/features/sync/data/sync_policy_service.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart';
import 'package:syncter/src/features/sync/presentation/sync_policy_screen.dart';

class _FixedConditions implements DeviceConditions {
  _FixedConditions(this.reason);

  final String? reason;
  String? lastBatteryAware;
  String? lastChargingOnly;

  @override
  Future<String?> blockedReason({
    required bool batteryAware,
    required bool chargingOnly,
    required NetworkConstraint network,
  }) async {
    lastBatteryAware = '$batteryAware';
    lastChargingOnly = '$chargingOnly';
    return reason;
  }
}

void main() {
  late AppDatabase database;
  late ProviderContainer container;

  Future<void> pumpPolicy(
    WidgetTester tester,
    _FixedConditions conditions, {
    SyncPolicy policy = const SyncPolicy(),
  }) async {
    database = AppDatabase.test(NativeDatabase.memory());
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        deviceConditionsProvider.overrideWithValue(conditions),
      ],
    );
    addTearDown(() async {
      container.dispose();
      await database.close();
    });
    if (policy != const SyncPolicy()) {
      await tester.runAsync(
        () => container
            .read(syncPolicyServiceProvider)
            .savePolicy('repo-1', policy),
      );
    }
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: SyncPolicyScreen(repositoryId: 'repo-1'),
        ),
      ),
    );
    for (var i = 0; i < 80 && find.text('SAVE').evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 15)),
      );
      await tester.pump();
    }
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }

  testWidgets('battery constraint shows the paused art and battery banner', (
    tester,
  ) async {
    final conditions = _FixedConditions('battery below 20%');
    await pumpPolicy(tester, conditions);
    expect(find.text('Waiting for a charger'), findsOneWidget);
    expect(find.text('Waiting for Wi-Fi'), findsNothing);
    final art = tester.widget<ToneIllustration>(find.byType(ToneIllustration));
    expect(art.subject, ToneIllustrationSubject.paused);
  });

  testWidgets('Wi-Fi constraint shows the waiting banner', (tester) async {
    final conditions = _FixedConditions('waiting for Wi-Fi');
    await pumpPolicy(
      tester,
      conditions,
      policy: const SyncPolicy(network: NetworkConstraint.wifiOnly),
    );
    expect(find.text('Waiting for Wi-Fi'), findsOneWidget);
    expect(find.text('Waiting for a charger'), findsNothing);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is ToneIllustration &&
            widget.subject == ToneIllustrationSubject.paused,
      ),
      findsOneWidget,
    );
  });

  testWidgets('no banner when the device conditions allow a run', (
    tester,
  ) async {
    await pumpPolicy(tester, _FixedConditions(null));
    expect(find.text('Waiting for Wi-Fi'), findsNothing);
    expect(find.text('Waiting for a charger'), findsNothing);
  });
}
