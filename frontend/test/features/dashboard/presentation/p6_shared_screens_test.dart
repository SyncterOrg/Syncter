import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/folder_sync/application/folder_sync_conflicts.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/tone/tone_button.dart';
import 'package:syncter/src/core/widgets/tone/tone_card.dart';
import 'package:syncter/src/core/widgets/tone/tone_glow_card.dart';
import 'package:syncter/src/core/widgets/tone/tone_section_header.dart';
import 'package:syncter/src/features/activity/presentation/desktop_sidebar.dart';
import 'package:syncter/src/features/dashboard/application/device_name_provider.dart';
import 'package:syncter/src/features/dashboard/application/recent_files_controller.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/data/repository_config_service.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_summary.dart';
import 'package:syncter/src/features/dashboard/presentation/activity_screen.dart';
import 'package:syncter/src/features/dashboard/presentation/dashboard_screen.dart';
import 'package:syncter/src/features/dashboard/presentation/repository_detail_screen.dart'
    show RepositoryDetailScreen;
import 'package:syncter/src/features/folder_sync/presentation/folder_sync_screen.dart';
import 'package:syncter/src/features/restore/presentation/restore_screen.dart';
import 'package:syncter/src/features/sync/presentation/sync_activity_section.dart';
import 'package:syncter/src/features/sync/presentation/sync_home_screen.dart';

import '../../../support/text_fit.dart';

const _repository = RepositoryConfig(
  id: 'local-repository',
  name: 'MacBook Pro',
  path: '/Users/alex/Backups',
);

class _NoBackupsConfigs implements RepositoryConfigService {
  @override
  Future<List<RepositoryConfig>> getRepositories() async => const [];

  @override
  Future<RepositoryConfig?> getSelectedRepository() async => null;

  @override
  Future<String?> getSelectedRepositoryId() async => null;

  @override
  Future<void> setSelectedRepositoryId(String? id) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ProviderContainer _emptyContainer({
  Future<String?> Function()? deviceNameLookup,
}) => ProviderContainer(
  overrides: [
    repositoriesProvider.overrideWith((ref) async => const []),
    storedSelectedRepositoryIdProvider.overrideWith((ref) async => null),
    repositoryConfigServiceProvider.overrideWithValue(_NoBackupsConfigs()),
    totalSyncConflictCountProvider.overrideWith((ref) async => 0),
    syncJobHistoryProvider.overrideWith((ref) async => const []),
    deviceNameLookupProvider.overrideWith(
      (ref) => deviceNameLookup ?? () async => 'MacBook Pro',
    ),
  ],
);

Future<void> _pump(
  WidgetTester tester, {
  required ProviderContainer container,
  required Widget child,
  Size size = const Size(390, 844),
  Brightness brightness = Brightness.dark,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: AppThemeBuilder.build(
          preset: AppThemeCatalog.presets.first,
          brightness: brightness,
        ),
        home: child,
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadToneTestFonts);

  final now = DateTime.now();
  final lastBackup = DateTime(now.year, now.month, now.day, 9, 41);
  final stats = DashboardStats(
    totalSnapshots: 12,
    totalSizeBytes: 26424111765,
    daysSinceLastBackup: 0,
    lastBackupTime: lastBackup,
    totalFileCount: 12480,
    compressionSpaceSaving: 68,
    compressionRatio: 1.56,
    statsLoaded: true,
  );
  final snapshots = [
    SnapshotSummary(
      id: 'new',
      time: lastBackup,
      paths: const ['/Users/alex/Pictures'],
      hostname: 'MacBook Pro',
    ),
    SnapshotSummary(
      id: 'old',
      time: lastBackup.subtract(const Duration(days: 1)),
      paths: const ['/Users/alex/Documents'],
      hostname: 'MacBook Pro',
    ),
  ];

  ProviderContainer healthy(String brightnessName) {
    final c = ProviderContainer(
      overrides: [
        repositoriesProvider.overrideWith((ref) async => [_repository]),
        storedSelectedRepositoryIdProvider.overrideWith(
          (ref) async => _repository.id,
        ),
        repositoryStatsProvider(_repository).overrideWith((ref) async => stats),
        repositorySnapshotsProvider(_repository)
            .overrideWith((ref) async => snapshots),
        recentFilesProvider(_repository).overrideWith((ref) async => const []),
        deviceNameLookupProvider.overrideWith(
          (ref) =>
              () async => 'MacBook Pro',
        ),
      ],
    );
    c.read(selectedRepositoryIdProvider.notifier).set(_repository.id);
    return c;
  }

  testWidgets('phone status card, button and rows match the design', (
    tester,
  ) async {
    final container = healthy('dark');
    addTearDown(container.dispose);
    await _pump(
      tester,
      container: container,
      child: const DashboardScreen(embedded: true),
    );
    final card = tester.getRect(find.byType(ToneGlowCard));
    expect(card, const Rect.fromLTWH(24, 110, 342, 196));
    final label = tester.getRect(find.text('PROTECTED'));
    expect(label.left, 58);
    expect(label.top, 131);
    final title = tester.widget<Text>(find.text('Your files\nare protected'));
    expect(title.style?.fontSize, 22);
    expect(title.style?.height, closeTo(27 / 22, 0.001));
    final sub = tester.getRect(find.text('Last backup today, 09:41'));
    expect(sub.top, 214);
    final button = tester.getRect(find.byType(ToneButton).first);
    expect(button.left, 44);
    expect(button.top, 242);
    expect(button.width, 156);
    expect(button.height, 44);
    final section = tester.getRect(find.byType(ToneSectionHeader).first);
    expect(section.height, 20);
    expect(tester.getRect(find.text('YOUR BACKUPS')).top, 438);
    expect(tester.getRect(find.text('+ New')).top, 436);
    final listCard = tester.getRect(find.byType(ToneCard).first);
    expect(listCard.left, 24);
    expect(listCard.top, 460);
    expect(listCard.width, 342);
    expect(listCard.height, 64);
    expect(tester.getRect(find.text('MacBook Pro')).top, 473);
  });

  testWidgets('desktop healthy shows the timestamp, sizes and buttons', (
    tester,
  ) async {
    final container = healthy('dark');
    addTearDown(container.dispose);
    await _pump(
      tester,
      container: container,
      child: const DashboardScreen(embedded: true),
      size: const Size(1440, 900),
    );
    expect(
      tester.getRect(find.byType(ToneGlowCard)),
      const Rect.fromLTWH(48, 128, 520, 200),
    );
    expect(tester.getRect(find.text('PROTECTED')).top, 153);
    expect(tester.getRect(find.text('Last backup today, 09:41')).top, 240);
    final button = tester.getRect(find.byType(ToneButton).first);
    expect(button.left, 72);
    expect(button.top, 268);
    expect(button.height, 44);
    expect(find.text('Today, 09:41'), findsOneWidget);
    expect(find.text('24.6 GB'), findsOneWidget);
    final cards = find.byType(ToneCard);
    final listCard = tester.getRect(cards.first);
    expect(listCard.left, 48);
    expect(listCard.top, 466);
    expect(listCard.width, 520);
    expect(listCard.height, 64);
    final recover = tester.getRect(find.byType(ToneButton).at(1));
    final backup = tester.getRect(find.byType(ToneButton).at(2));
    expect(recover, const Rect.fromLTWH(608, 406, 150, 48));
    expect(backup, const Rect.fromLTWH(774, 406, 150, 48));
    final selectedCard = tester.getRect(cards.at(1));
    expect(selectedCard, const Rect.fromLTWH(608, 150, 640, 240));
    expect(tester.getRect(find.text('VERSIONS')).top, 482);
  });

  testWidgets('desktop empty sidebar headings and cards match the design', (
    tester,
  ) async {
    final container = _emptyContainer();
    addTearDown(container.dispose);
    await _pump(
      tester,
      container: container,
      child: const DashboardScreen(embedded: true),
      size: const Size(1440, 900),
    );
    expect(tester.getRect(find.text('No backups yet').last).top, 437);
    final newButton = tester.getRect(find.byType(ToneButton).first);
    expect(newButton.width, 220);
    expect(newButton.height, 48);
    expect(newButton.left, 318);
    expect(newButton.top, 509);
    expect(tester.getRect(find.text('QUICK ACTIONS')).top, 128);
    expect(tester.getRect(find.text('Recover')).top, 172);
    expect(tester.getRect(find.text('BACKUP')).top, 430);
    expect(find.text('MacBook Pro'), findsOneWidget);
    expect(find.text('This device · No backup yet'), findsOneWidget);
    expect(find.text('No backup selected'), findsNothing);
    expect(find.text('Create a backup to get started'), findsNothing);
    for (final label in ['Versions', 'Last backup', 'Size', 'Saved']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.text('—'), findsNWidgets(4));
    final cards = find.byType(ToneCard);
    expect(
      tester.getRect(cards.at(0)),
      const Rect.fromLTWH(848, 150, 400, 256),
    );
    expect(
      tester.getRect(cards.at(1)),
      const Rect.fromLTWH(848, 452, 400, 240),
    );
    final contextCard = tester.getRect(cards.at(1));
    final deviceTitle = tester.getRect(find.text('MacBook Pro'));
    expect(deviceTitle.left - contextCard.left, 68);
    expect(deviceTitle.top - contextCard.top, closeTo(13, 1));
  });

  testWidgets('empty Backup card shows the fetched computer name', (
    tester,
  ) async {
    final container = _emptyContainer(
      deviceNameLookup: () async => "Alex's MacBook Pro",
    );
    addTearDown(container.dispose);
    await _pump(
      tester,
      container: container,
      child: const DashboardScreen(embedded: true),
      size: const Size(1440, 900),
    );
    expect(find.text("Alex's MacBook Pro"), findsOneWidget);
    expect(find.text('This device'), findsNothing);
  });

  testWidgets('empty Backup card shows This device until the name arrives', (
    tester,
  ) async {
    final pending = Completer<String?>();
    final container = _emptyContainer(deviceNameLookup: () => pending.future);
    addTearDown(container.dispose);
    await _pump(
      tester,
      container: container,
      child: const DashboardScreen(embedded: true),
      size: const Size(1440, 900),
    );
    expect(find.text('This device'), findsOneWidget);
    pending.complete("Alex's MacBook Pro");
    await tester.pump();
    await tester.pump();
    expect(find.text("Alex's MacBook Pro"), findsOneWidget);
    expect(find.text('This device'), findsNothing);
  });

  testWidgets('empty Backup card falls back to This device', (tester) async {
    final container = _emptyContainer(deviceNameLookup: () async => null);
    addTearDown(container.dispose);
    await _pump(
      tester,
      container: container,
      child: const DashboardScreen(embedded: true),
      size: const Size(1440, 900),
    );
    expect(find.text('This device'), findsOneWidget);
  });

  testWidgets('empty Quick actions open the real screens', (tester) async {
    final container = _emptyContainer();
    addTearDown(container.dispose);
    await _pump(
      tester,
      container: container,
      child: const DashboardScreen(embedded: true),
      size: const Size(1440, 900),
    );
    await tester.tap(find.text('Activity'));
    await tester.pumpAndSettle();
    expect(find.byType(ActivityScreen), findsOneWidget);
  });

  testWidgets('empty Folder sync opens its screen', (tester) async {
    final container = _emptyContainer();
    addTearDown(container.dispose);
    await _pump(
      tester,
      container: container,
      child: const DashboardScreen(embedded: true),
      size: const Size(1440, 900),
    );
    await tester.tap(find.text('Folder sync'));
    await tester.pumpAndSettle();
    expect(find.byType(FolderSyncScreen), findsOneWidget);
    expect(find.text('Folder sync'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty Sync opens its screen', (tester) async {
    final container = _emptyContainer();
    addTearDown(container.dispose);
    await _pump(
      tester,
      container: container,
      child: const DashboardScreen(embedded: true),
      size: const Size(1440, 900),
    );
    await tester.tap(find.text('Sync'));
    await tester.pumpAndSettle();
    expect(find.byType(SyncHomeScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty Recover opens the No backups available state', (
    tester,
  ) async {
    final container = _emptyContainer();
    addTearDown(container.dispose);
    await _pump(
      tester,
      container: container,
      child: const DashboardScreen(embedded: true),
      size: const Size(1440, 900),
    );
    await tester.tap(find.text('Recover'));
    await tester.pumpAndSettle();
    expect(find.byType(RestoreScreen), findsOneWidget);
    expect(find.text('No backups available'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone and desktop facts and buttons match the designs', (
    tester,
  ) async {
    final database = AppDatabase.test(NativeDatabase.memory());
    addTearDown(database.close);
    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(database),
        repositoryStatsProvider(_repository).overrideWith((ref) async => stats),
        repositorySnapshotsProvider(_repository)
            .overrideWith((ref) async => snapshots),
      ],
    );
    addTearDown(container.dispose);
    await _pump(
      tester,
      container: container,
      child: const RepositoryDetailScreen(repository: _repository),
    );
    expect(find.text('Today, 09:41'), findsOneWidget);
    expect(find.text('24.6 GB'), findsOneWidget);
    final recover = tester.getRect(find.byType(ToneButton).first);
    final backup = tester.getRect(find.byType(ToneButton).at(1));
    expect(recover.height, 48);
    expect(recover.left, 24);
    expect(backup.left, 201);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));

    tester.view.physicalSize = const Size(1440, 900);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppThemeBuilder.build(
            preset: AppThemeCatalog.presets.first,
            brightness: Brightness.dark,
          ),
          home: const RepositoryDetailScreen(repository: _repository),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final title = tester.widget<Text>(find.text('MacBook Pro')).style!;
    expect(title.fontSize, 30);
    expect(title.fontWeight, FontWeight.w700);
    expect(
      tester.getRect(find.text('This device · Local disk')).top -
          tester.getRect(find.text('MacBook Pro')).top,
      40,
    );
    final wideRecover = tester.getRect(find.byType(ToneButton).first);
    final wideBackup = tester.getRect(find.byType(ToneButton).at(1));
    expect(wideRecover.height, 36);
    expect(wideBackup.height, 36);
    // Leaves an 8 px inset before the column edge.
    expect(wideRecover.left, 600);
    expect(wideBackup.left, 704);
    expect(find.text('Today, 09:41'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('desktop sidebar activity rows use 14/600 title and 12 sub', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: [
        activityFeedProvider(_repository).overrideWith(
          (ref) async => [
            ActivityFeedItem(
              id: 'a1',
              kind: ActivityKind.backup,
              title: 'Backup succeeded',
              detail: '~/Documents',
              time: DateTime.now(),
            ),
          ],
        ),
      ],
    );
    addTearDown(container.dispose);
    await _pump(
      tester,
      container: container,
      child: const Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 400,
            child: SidebarActivitySection(repository: _repository),
          ),
        ),
      ),
      size: const Size(1440, 900),
    );
    final title = tester.widget<Text>(find.text('Backup succeeded')).style!;
    expect(title.fontSize, 14);
    expect(title.fontWeight, FontWeight.w600);
    final sub = tester.widget<Text>(find.textContaining('Documents')).style!;
    expect(sub.fontSize, 12);
  });
}
