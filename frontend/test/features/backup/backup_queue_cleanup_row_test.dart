import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/widgets/tone/tone_icon.dart';
import 'package:syncter/src/core/widgets/tone/tone_tokens.dart';
import 'package:syncter/src/features/activity/application/activity_jobs.dart';
import 'package:syncter/src/features/backup/application/backup_queue_controller.dart';
import 'package:syncter/src/features/backup/presentation/backup_queue_panel.dart';
import 'package:syncter/src/features/sync/application/maintenance_runner.dart';

class _Waiting extends WaitingCleanups {
  @override
  List<WaitingCleanup> build() => const [
    WaitingCleanup(id: 'repo-1', name: 'Work files'),
  ];
}

void main() {
  testWidgets('a waiting cleanup shows under its storage with amber tile and '
      'Cancel (queue row)', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 800);
    addTearDown(tester.view.reset);
    final container = ProviderContainer(
      overrides: [
        backupQueueControllerProvider.overrideWith(
          () => _EmptyQueue(),
        ),
        waitingCleanupsProvider.overrideWith(() => _Waiting()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: BackupQueuePanel()),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Cleanup · Work files'), findsOneWidget);
    expect(find.text('Queued · starts after the backup'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is ToneTile &&
            widget.icon == 'brush-cleaning' &&
            widget.role == ToneRole.amber,
      ),
      findsOneWidget,
    );
    expect(find.byTooltip('Cancel'), findsOneWidget);
  });
}

class _EmptyQueue extends BackupQueueController {
  @override
  BackupQueueState build() => const BackupQueueState();
}
