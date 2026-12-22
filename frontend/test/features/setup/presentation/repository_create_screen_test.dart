import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/app_test_keys.dart';
import 'package:syncter/src/core/widgets/tone/tone_progress.dart';
import 'package:syncter/src/core/widgets/tone/tone_steps.dart';
import 'package:syncter/src/core/widgets/tone/tone_tokens.dart';
import 'package:syncter/src/features/activity/application/activity_jobs.dart';
import 'package:syncter/src/features/activity/application/inline_jobs.dart';
import 'package:syncter/src/features/connections/domain/connection.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/setup/application/repository_setup_controller.dart';
import 'package:syncter/src/features/setup/presentation/repository_create_screen.dart';

/// Create on a location that already holds a backup fails with
/// REPOSITORY_EXISTS; Connect passes [connectExisting] and never creates.
class _ExistingBackupController extends RepositorySetupController {
  final List<bool> connectFlags = [];

  @override
  AsyncValue<RepoSetupProgressState> build() =>
      const AsyncData(RepoSetupProgressState.idle());

  @override
  Future<RepositoryConfig> createFromConnection({
    required Connection connection,
    required String path,
    String? password,
    bool connectExisting = false,
    bool usesRecoveryKey = false,
  }) async {
    connectFlags.add(connectExisting);
    if (!connectExisting) {
      throw const FfiException(
        '[REPOSITORY_EXISTS, exit 1] init failed',
        code: 'REPOSITORY_EXISTS',
        exitCode: 1,
      );
    }
    throw const FfiException('connect stopped here', code: 'CONNECT_ERROR');
  }
}

void main() {
  final connection = Connection(
    id: 'connection-1',
    provider: 's3',
    displayName: 'Test bucket',
    rcloneConfig: '{"type":"s3"}',
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
  );

  Widget app() => ProviderScope(
    child: MaterialApp(
      theme: AppThemeBuilder.build(
        preset: AppThemeCatalog.presets.first,
        brightness: Brightness.dark,
      ),
      home: RepositoryCreateScreen(connection: connection),
    ),
  );

  testWidgets(
    'create mode hides the password field and connect mode asks for the existing key',
    (tester) async {
      await tester.pumpWidget(app());
      await tester.pump();

      expect(find.text('Existing backup password'), findsNothing);
      expect(find.byKey(AppTestKeys.repositoryPassword), findsNothing);
      expect(find.textContaining('random encryption key'), findsOneWidget);
      expect(find.text('CREATE BACKUP'), findsOneWidget);

      await tester.tap(find.text('Connect an existing backup'));
      await tester.pump();

      expect(find.text('Existing backup password'), findsOneWidget);
      expect(find.byKey(AppTestKeys.repositoryPassword), findsOneWidget);
      expect(find.text('CONNECT EXISTING BACKUP'), findsOneWidget);
    },
  );

  testWidgets('success shows Backup ready with no steps, bar or Cancel', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          repositorySetupControllerProvider.overrideWithValue(
            const AsyncData(
              RepoSetupProgressState(
                step: RepoSetupStep.done,
                title: 'Backup ready',
                detail: 'The connection succeeded and the backup is available to use.',
                currentStage: 6,
                totalStages: 6,
              ),
            ),
          ),
        ],
        child: MaterialApp(
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.dark,
          ),
          home: RepositoryCreateScreen(connection: connection),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Backup ready'), findsOneWidget);
    expect(
      find.text('The connection succeeded and the backup is available to use.'),
      findsOneWidget,
    );
    expect(find.byType(ToneSteps), findsNothing);
    expect(find.byType(ToneProgressBar), findsNothing);
    expect(find.text('CANCEL'), findsNothing);
    expect(find.text('Create backup location'), findsNothing);
  });

  testWidgets('progress reads Step N of 6 without going backwards', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);

    final container = ProviderContainer(
      overrides: [
        repositorySetupControllerProvider.overrideWithValue(
          const AsyncData(
            RepoSetupProgressState(
              step: RepoSetupStep.initializingRepository,
              title: 'Creating encrypted backup',
              detail: 'Preparing the encrypted backup in cloud storage.',
              currentStage: 4,
              totalStages: 6,
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.dark,
          ),
          home: RepositoryCreateScreen(connection: connection),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Creating encrypted backup'), findsOneWidget);
    expect(find.bySemanticsLabel('Step 4 of 6'), findsOneWidget);
    expect(find.byType(ToneStepDots), findsOneWidget);
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets('the starting screen registers Creating backup location inline', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        repositorySetupControllerProvider.overrideWithValue(
          const AsyncData(
            RepoSetupProgressState(
              step: RepoSetupStep.initializingRepository,
              title: 'Creating encrypted backup',
              detail: 'Preparing the encrypted backup in cloud storage.',
              currentStage: 4,
              totalStages: 6,
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    container
        .read(activityJobsProvider.notifier)
        .register(
          const ActivityJob(
            id: creatingBackupLocationJobId,
            role: ToneRole.device,
            icon: 'hard-drive-upload',
            title: 'Creating backup location',
            subtitle: 'Running in the background',
          ),
        );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.dark,
          ),
          home: RepositoryCreateScreen(connection: connection),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(container.read(inlineActivityJobIdsProvider), {
      creatingBackupLocationJobId,
    });
  });

  testWidgets(
    'Create on a cloud location that already holds a backup offers Connect existing with the folder kept',
    (tester) async {
      final controller = _ExistingBackupController();
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 1000);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositorySetupControllerProvider.overrideWith(() => controller),
          ],
          child: MaterialApp(
            theme: AppThemeBuilder.build(
              preset: AppThemeCatalog.presets.first,
              brightness: Brightness.light,
            ),
            home: RepositoryCreateScreen(connection: connection),
          ),
        ),
      );
      await tester.pump();

      await tester.tap(find.text('CREATE BACKUP'));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('This folder already holds a backup'), findsOneWidget);
      expect(
        find.text(
          'Connect it with its password or recovery key, or choose an empty folder.',
        ),
        findsOneWidget,
      );
      expect(find.text('CONNECT EXISTING BACKUP'), findsOneWidget);
      expect(find.text('CREATE BACKUP'), findsNothing);
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText).first)
            .controller
            .text,
        'restic-backups',
      );
      expect(tester.takeException(), isNull);

      await tester.enterText(
        find.descendant(
          of: find.byKey(AppTestKeys.repositoryPassword),
          matching: find.byType(EditableText),
        ),
        'existing-password',
      );
      await tester.tap(find.text('CONNECT EXISTING BACKUP'));
      await tester.pump(const Duration(milliseconds: 300));

      expect(controller.connectFlags, [false, true]);
      expect(find.text('This folder already holds a backup'), findsOneWidget);
    },
  );

  testWidgets(
    'the existing-backup note clears when Create a new backup is chosen',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(800, 1000);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            repositorySetupControllerProvider.overrideWith(
              _ExistingBackupController.new,
            ),
          ],
          child: MaterialApp(
            theme: AppThemeBuilder.build(
              preset: AppThemeCatalog.presets.first,
              brightness: Brightness.light,
            ),
            home: RepositoryCreateScreen(connection: connection),
          ),
        ),
      );
      await tester.pump();
      await tester.tap(find.text('CREATE BACKUP'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('This folder already holds a backup'), findsOneWidget);

      await tester.tap(find.text('Create a new backup instead'));
      await tester.pump();

      expect(find.text('This folder already holds a backup'), findsNothing);
      expect(find.text('CREATE BACKUP'), findsOneWidget);
    },
  );
}
