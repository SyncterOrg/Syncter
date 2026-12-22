import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/three_tab_shell.dart';
import 'package:syncter/src/core/widgets/tone/tone_sheet.dart';
import 'package:syncter/src/core/widgets/tone/tone_tokens.dart';
import 'package:syncter/src/features/activity/application/activity_jobs.dart';
import 'package:syncter/src/features/activity/application/inline_jobs.dart';
import 'package:syncter/src/features/activity/presentation/activity_widgets.dart';

ActivityJob _job(String id) => ActivityJob(
  id: id,
  role: ToneRole.device,
  icon: 'hard-drive-upload',
  title: 'Backing up MacBook Pro',
  subtitle: '1 of 10 files',
  fraction: 0.1,
);

void main() {
  test('inline job ids are a union of visible registrations', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(inlineActivityJobIdsProvider.notifier);
    final first = Object();
    final second = Object();

    expect(container.read(inlineActivityJobIdsProvider), isEmpty);
    notifier.register(first, ['extract']);
    notifier.register(second, ['backup-1']);
    expect(container.read(inlineActivityJobIdsProvider), {
      'extract',
      'backup-1',
    });
    notifier.unregister(first);
    expect(container.read(inlineActivityJobIdsProvider), {'backup-1'});
    notifier.unregister(second);
    expect(container.read(inlineActivityJobIdsProvider), isEmpty);
  });

  testWidgets('a visible registration hides that job from the pill', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);

    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(activityJobsProvider.notifier).register(_job('backup-1'));
    container.read(activityJobsProvider.notifier).register(_job('extract'));

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (context, ref, _) {
            ref.read(threeTabIndexProvider).value = 1;
            return MaterialApp(
              theme: AppThemeBuilder.build(
                preset: AppThemeCatalog.presets.first,
                brightness: Brightness.dark,
              ),
              home: const ThreeTabShell(
                debugTabs: [
                  Center(child: Text('files-root')),
                  InlineJobRegistration(
                    jobIds: ['backup-1'],
                    child: Center(child: Text('backup-root')),
                  ),
                  Center(child: Text('settings-root')),
                ],
              ),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    // The inline job is hidden from the pill; the other job still shows it.
    expect(find.byKey(activityPillKey), findsOneWidget);
    expect(find.text('Backing up MacBook Pro'), findsOneWidget);
    expect(find.text(' · 10%'), findsOneWidget);

    container.read(activityJobsProvider.notifier).remove('extract');
    await tester.pumpAndSettle();
    expect(find.byKey(activityPillKey), findsNothing);

    // Leaving the tab reveals the pill for the job it was showing inline.
    await tester.tap(find.bySemanticsLabel('Files'));
    await tester.pumpAndSettle();
    expect(find.byKey(activityPillKey), findsOneWidget);
  });

  testWidgets('a hidden tab does not keep jobs inline', (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final widget = MaterialApp(
      home: InlineJobVisibility(
        visible: false,
        child: InlineJobRegistration(
          jobIds: const ['extract'],
          child: const SizedBox(),
        ),
      ),
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: widget),
    );
    await tester.pump();
    expect(container.read(inlineActivityJobIdsProvider), isEmpty);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: InlineJobVisibility(
            visible: true,
            child: InlineJobRegistration(
              jobIds: const ['extract'],
              child: const SizedBox(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(container.read(inlineActivityJobIdsProvider), {'extract'});
  });

  testWidgets('a sheet on top shows the pill again and closing hides it', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);

    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(activityJobsProvider.notifier).register(_job('backup-1'));

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (context, ref, _) {
            ref.read(threeTabIndexProvider).value = 1;
            return MaterialApp(
              theme: AppThemeBuilder.build(
                preset: AppThemeCatalog.presets.first,
                brightness: Brightness.dark,
              ),
              home: const ThreeTabShell(
                debugTabs: [
                  Center(child: Text('files-root')),
                  InlineJobRegistration(
                    jobIds: ['backup-1'],
                    child: Center(child: Text('backup-root')),
                  ),
                  Center(child: Text('settings-root')),
                ],
              ),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(activityPillKey), findsNothing);

    final context = tester.element(find.text('backup-root'));
    unawaited(
      showToneSheet<void>(
        context,
        title: 'Sheet',
        builder: (_) => const SizedBox(height: 80),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(activityPillKey), findsOneWidget);

    Navigator.of(context, rootNavigator: true).pop();
    await tester.pumpAndSettle();
    expect(find.byKey(activityPillKey), findsNothing);
  });

  testWidgets('a pushed screen in the tab shows the pill again on return', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);

    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(activityJobsProvider.notifier).register(_job('backup-1'));

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (context, ref, _) {
            ref.read(threeTabIndexProvider).value = 1;
            return MaterialApp(
              theme: AppThemeBuilder.build(
                preset: AppThemeCatalog.presets.first,
                brightness: Brightness.dark,
              ),
              home: const ThreeTabShell(
                debugTabs: [
                  Center(child: Text('files-root')),
                  InlineJobRegistration(
                    jobIds: ['backup-1'],
                    child: Center(child: Text('backup-root')),
                  ),
                  Center(child: Text('settings-root')),
                ],
              ),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(activityPillKey), findsNothing);

    backupNavigatorKey.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('pushed-screen')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(activityPillKey), findsOneWidget);

    backupNavigatorKey.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.byKey(activityPillKey), findsNothing);
  });
}
