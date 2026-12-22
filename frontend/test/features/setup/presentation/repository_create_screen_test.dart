import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/notifications/root_navigator_key.dart';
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
  final List<String?> passwords = [];

  @override
  AsyncValue<RepoSetupProgressState> build() =>
      const AsyncData(RepoSetupProgressState.idle());

  @override
  Future<RepositoryConfig?> createFromConnection({
    required Connection connection,
    required String path,
    String? password,
    bool connectExisting = false,
    bool usesRecoveryKey = false,
  }) async {
    connectFlags.add(connectExisting);
    passwords.add(password);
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

/// A cloud drive without folders, driven by the test.
class _PickerController extends RepositorySetupController {
  _PickerController({this.finishing = false});

  final bool finishing;
  final selected = <String?>[];
  int setups = 0;

  void show({bool isBusy = false, String? actionError}) =>
      _set(RepoSetupStep.selectFolder, isBusy, actionError);

  void showProgress() =>
      _set(RepoSetupStep.initializingRepository, false, null);

  void showHoldsBackup(String path) =>
      state = AsyncData(RepoSetupProgressState.idle(holdsBackupAt: path));

  void _set(RepoSetupStep step, bool isBusy, String? actionError) {
    state = AsyncData(
      RepoSetupProgressState(
        step: step,
        title: 'Title',
        detail: 'Detail',
        currentStage: 2,
        totalStages: 6,
        isBusy: isBusy,
        actionError: actionError,
      ),
    );
  }

  @override
  AsyncValue<RepoSetupProgressState> build() =>
      const AsyncData(RepoSetupProgressState.idle());

  @override
  Future<void> setup({required Connection connection, String? path}) async {
    setups++;
    show();
  }

  @override
  Future<void> selectFolder(String? parentPath) async =>
      selected.add(parentPath);

  @override
  bool cancel() {
    super.cancel();
    return finishing;
  }
}

Future<void> enterPath(WidgetTester tester, String path) => tester.enterText(
  find.descendant(
    of: find.byKey(AppTestKeys.repositoryPath),
    matching: find.byType(EditableText),
  ),
  path,
);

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

      await enterPath(tester, 'bucket/photos');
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
        'bucket/photos',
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
      await enterPath(tester, 'bucket/photos');
      await tester.tap(find.text('CREATE BACKUP'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('This folder already holds a backup'), findsOneWidget);

      await tester.tap(find.text('Create a new backup instead'));
      await tester.pump();

      expect(find.text('This folder already holds a backup'), findsNothing);
      expect(find.text('CREATE BACKUP'), findsOneWidget);
    },
  );

  Future<void> openFor(
    WidgetTester tester,
    String provider,
    RepositorySetupController controller, {
    bool connectExisting = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          repositorySetupControllerProvider.overrideWith(() => controller),
        ],
        child: MaterialApp(
          navigatorKey: rootNavigatorKey,
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.dark,
          ),
          home: const Scaffold(body: Text('Home')),
        ),
      ),
    );
    unawaited(
      rootNavigatorKey.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => RepositoryCreateScreen(
            connection: connection.copyWith(provider: provider),
            connectExisting: connectExisting,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final (provider, label, suggested) in const [
    ('google', 'Folder name', 'restic-backups'),
    ('sftp', 'Backup folder', 'restic-backups'),
    ('s3', 'Bucket / path', ''),
    ('b2', 'Bucket / path', ''),
    ('cloudflare', 'Bucket / path', ''),
    ('smb', 'Share / path', ''),
  ]) {
    testWidgets('$provider asks for "$label"', (tester) async {
      await openFor(tester, provider, _ExistingBackupController());

      expect(find.text(label), findsOneWidget);
      expect(
        tester
            .widget<EditableText>(find.byType(EditableText).first)
            .controller
            .text,
        suggested,
      );
    });
  }

  testWidgets('a password goes to the engine with its spaces', (tester) async {
    final controller = _ExistingBackupController();
    await openFor(tester, 'sftp', controller, connectExisting: true);
    await tester.enterText(
      find.descendant(
        of: find.byKey(AppTestKeys.repositoryPassword),
        matching: find.byType(EditableText),
      ),
      ' two words ',
    );
    await tester.tap(find.text('CONNECT EXISTING BACKUP'));
    await tester.pump(const Duration(milliseconds: 300));

    expect(controller.passwords, [' two words ']);
  });

  testWidgets('the folder picker shows that it works, and what failed', (
    tester,
  ) async {
    final controller = _PickerController();
    await openFor(tester, 'google', controller);

    await tester.tap(find.text('CREATE BACKUP'));
    await tester.pumpAndSettle();
    expect(
      find.text('No folders found. Your backup goes to the top level.'),
      findsOneWidget,
    );

    controller.show(isBusy: true);
    await tester.pump();
    await tester.tap(find.text('Root'));
    expect(controller.selected, isEmpty);

    controller.show(actionError: 'Could not reach the service.');
    await tester.pump();
    expect(find.text('Could not reach the service.'), findsOneWidget);
    await tester.tap(find.text('Root'));
    expect(controller.selected, [null]);

    // Back from the picker, the form can be sent again.
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CREATE BACKUP'));
    await tester.pumpAndSettle();
    expect(controller.setups, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a folder that turns out to hold a backup opens Connect', (
    tester,
  ) async {
    final controller = _PickerController();
    await openFor(tester, 'google', controller);

    controller.showHoldsBackup('Backups/photos');
    await tester.pump();

    expect(find.text('This folder already holds a backup'), findsOneWidget);
    expect(find.text('Backup folder'), findsOneWidget);
    expect(
      tester
          .widget<EditableText>(find.byType(EditableText).first)
          .controller
          .text,
      'Backups/photos',
    );
  });

  testWidgets('Cancel while the backup is written says that it still comes', (
    tester,
  ) async {
    final controller = _PickerController(finishing: true);
    await openFor(tester, 'google', controller);
    controller.showProgress();
    await tester.pump();

    await tester.tap(find.text('CANCEL'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Syncter is finishing this backup'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });
}
