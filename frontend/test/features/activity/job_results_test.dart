import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/notifications/local_notification_service.dart';
import 'package:syncter/src/core/notifications/root_navigator_key.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_toast.dart';
import 'package:syncter/src/features/activity/application/job_results.dart';

class _FakeNotifications extends LocalNotificationService {
  bool supported = true;
  bool allowed = true;
  final results = <({int id, String title, String body, bool success})>[];

  @override
  bool get isSupported => supported;

  @override
  Future<void> ensureInitialized() async {}

  @override
  Future<bool> canPostNotifications() async => allowed;

  @override
  Future<void> showResult({
    required int notificationId,
    required String title,
    required String body,
    required bool success,
    String? payload,
  }) async {
    results.add((
      id: notificationId,
      title: title,
      body: body,
      success: success,
    ));
  }
}

ThemeData _theme() => AppThemeBuilder.build(
  preset: AppThemeCatalog.presets.first,
  brightness: Brightness.dark,
);

Future<void> _pumpApp(
  WidgetTester tester, {
  bool tabBar = false,
  bool pillVisible = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: _theme(),
      navigatorKey: rootNavigatorKey,
      home: ToneToastScope(
        tabBar: tabBar,
        pillVisible: pillVisible,
        child: KeyedSubtree(
          key: rootToastAnchorKey,
          child: const Scaffold(body: Center(child: Text('host'))),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('foreground report shows the toast above the tab bar and no OS '
      'notification', (tester) async {
    final notifications = _FakeNotifications();
    final container = ProviderContainer(
      overrides: [
        localNotificationServiceProvider.overrideWithValue(notifications),
      ],
    );
    addTearDown(container.dispose);
    await _pumpApp(tester, tabBar: true);

    await tester.runAsync(
      () => container
          .read(jobResultsProvider.notifier)
          .report(
            message: 'Backup index repaired.',
            sub: '12 files checked.',
            type: ToneToastType.success,
          ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));

    expect(find.text('Backup index repaired.'), findsOneWidget);
    expect(find.text('12 files checked.'), findsOneWidget);
    expect(notifications.results, isEmpty);
    // The root overlay toast still clears the tab bar.
    expect(tester.getRect(find.byType(ToneToast)).bottom, 844 - 84);
  });

  testWidgets('background report posts an OS notification with the same text', (
    tester,
  ) async {
    final notifications = _FakeNotifications();
    final container = ProviderContainer(
      overrides: [
        localNotificationServiceProvider.overrideWithValue(notifications),
      ],
    );
    addTearDown(container.dispose);
    await _pumpApp(tester);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    await tester.runAsync(
      () => container
          .read(jobResultsProvider.notifier)
          .report(
            message: 'Backup index repaired.',
            sub: '12 files checked.',
            type: ToneToastType.success,
          ),
    );
    await tester.pump();

    expect(notifications.results, hasLength(1));
    final sent = notifications.results.single;
    expect(sent.title, 'Backup index repaired.');
    expect(sent.body, '12 files checked.');
    expect(sent.success, isTrue);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
  });

  testWidgets(
    'background report respects permission and notification settings',
    (tester) async {
      final notifications = _FakeNotifications()..allowed = false;
      final container = ProviderContainer(
        overrides: [
          localNotificationServiceProvider.overrideWithValue(notifications),
        ],
      );
      addTearDown(container.dispose);
      await _pumpApp(tester);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      await tester.runAsync(
        () => container
            .read(jobResultsProvider.notifier)
            .report(
              message: 'Version repair failed.',
              type: ToneToastType.error,
            ),
      );
      await tester.pump();

      expect(notifications.results, isEmpty);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
    },
  );

  test(
    'report never throws when no navigator or notification service exists',
    () async {
      final container = ProviderContainer(
        overrides: [
          localNotificationServiceProvider.overrideWithValue(
            _FakeNotifications()..supported = false,
          ),
        ],
      );
      addTearDown(container.dispose);

      await expectLater(
        container
            .read(jobResultsProvider.notifier)
            .report(message: 'Nothing to show.', type: ToneToastType.info),
        completes,
      );
    },
  );
}
