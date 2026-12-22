import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_summary.dart';
import 'package:syncter/src/features/restore/presentation/restore_screen.dart';

import '../../support/text_fit.dart';

const repository = RepositoryConfig(
  id: 'local-backup',
  name: 'MacBook Pro',
  path: '/Users/maa/Backups',
);

class _Configs implements RepositoryConfigService {
  @override
  Future<List<RepositoryConfig>> getRepositories() async => const [repository];

  @override
  Future<RepositoryConfig?> getRepository(String id) async => repository;

  @override
  Future<RepositoryConfig?> getSelectedRepository() async => repository;

  @override
  Future<String?> getSelectedRepositoryId() async => repository.id;

  @override
  Future<void> setSelectedRepositoryId(String? id) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await loadToneTestFonts();
  });
  final snapshots = [
    SnapshotSummary(
      id: 'snapshot-new',
      time: DateTime(2026, 12, 15, 9, 41),
      paths: const ['/Users/maa/Documents'],
      hostname: 'MacBook Pro',
    ),
    SnapshotSummary(
      id: 'snapshot-old',
      time: DateTime(2026, 12, 14, 8, 2),
      paths: const ['/Users/maa/Documents'],
      hostname: 'MacBook Pro',
    ),
  ];

  testWidgets('labels fit 320 px at 1.3x text scale', (tester) async {
    final database = AppDatabase.test(NativeDatabase.memory());
    addTearDown(database.close);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 700);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(database),
          repositoryConfigServiceProvider.overrideWithValue(_Configs()),
          repositoriesProvider.overrideWith((ref) async => const [repository]),
          repositorySnapshotsProvider(repository)
              .overrideWith((ref) async => snapshots),
        ],
        child: MaterialApp(
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.dark,
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: const RestoreScreen(repository: repository),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('REVIEW RECOVERY'), findsOneWidget);
    expectLabelNotEllipsized(tester, 'Recover');
    expectNoEllipsizedText(tester, context: 'restore labels');
  });
}
