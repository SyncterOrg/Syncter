import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart' hide Connection;
import 'package:syncter/src/core/ffi/repository.dart'
    show BackupProgress, BackupRequest;
import 'package:syncter/src/core/theme/app_theme.dart';
import 'package:syncter/src/core/widgets/desktop_title_bar.dart';
import 'package:syncter/src/core/widgets/three_tab_shell.dart';
import 'package:syncter/src/features/account/presentation/sign_up_screen.dart';
import 'package:syncter/src/features/backup/application/backup_plan_provider.dart';
import 'package:syncter/src/features/backup/application/backup_queue_controller.dart';
import 'package:syncter/src/features/connections/presentation/connect_screen.dart';
import 'package:syncter/src/features/dashboard/application/recent_files_controller.dart';
import 'package:syncter/src/features/dashboard/application/repository_browser_controller.dart';
import 'package:syncter/src/features/dashboard/application/snapshot_version_controller.dart';
import 'package:syncter/src/features/dashboard/domain/diff_result.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_group.dart';
import 'package:syncter/src/features/dashboard/domain/snapshot_summary.dart';
import 'package:syncter/src/features/dashboard/presentation/activity_screen.dart';
import 'package:syncter/src/features/dashboard/presentation/repository_detail_screen.dart';
import 'package:syncter/src/features/dashboard/presentation/snapshot_diff_screen.dart';
import 'package:syncter/src/features/dashboard/presentation/version_history_screen.dart';
import 'package:syncter/src/features/files/application/files_providers.dart';
import 'package:syncter/src/features/files/application/place_sections.dart';
import 'package:syncter/src/features/files/data/files_preferences_store.dart';
import 'package:syncter/src/features/files/data/locations_service.dart';
import 'package:syncter/src/features/files/domain/folder_path.dart';
import 'package:syncter/src/features/files/domain/places.dart';
import 'package:syncter/src/features/files/presentation/desktop_files_view.dart';
import 'package:syncter/src/features/files/presentation/phone_files_view.dart';
import 'package:syncter/src/features/folder_sync/data/sync_pair_service.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_endpoint.dart';
import 'package:syncter/src/features/folder_sync/domain/sync_enums.dart' as fs;
import 'package:syncter/src/features/folder_sync/domain/sync_pair.dart';
import 'package:syncter/src/features/folder_sync/presentation/folder_sync_pair_edit_screen.dart';
import 'package:syncter/src/features/folder_sync/presentation/folder_sync_screen.dart';
import 'package:syncter/src/features/restore/presentation/restore_screen.dart';
import 'package:syncter/src/features/setup/presentation/setup_screen.dart';
import 'package:syncter/src/features/sync/data/device_conditions.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart' hide SyncMode;

import 'features/files/files_test_support.dart';
import 'support/text_fit.dart';

/// Checks the main screens at tablet, foldable and split window sizes, and draws
/// the website's screens and tutorial frames from the app's own code, with
/// sample data. Nothing is written without a target folder:
///
///     flutter test test/site_media_capture_test.dart \
///       --dart-define=SITE_MEDIA_DIR=<absolute folder>
///
/// `site/scripts/build_media.sh` runs it and packs the result.
const _outDir = String.fromEnvironment('SITE_MEDIA_DIR');

const _desktop = Size(1280, 800);
const _phone = Size(390, 844);
const _fps = 15;

/// Every tutorial has this many steps, one bar for each.
const _steps = 5;

const _mac = RepositoryConfig(
  id: 'mac',
  name: 'MacBook Pro',
  path: '/Volumes/Backup/syncter',
);
const _photos = RepositoryConfig(
  id: 'photos',
  name: 'Photos',
  path: 'Backups/photos',
  type: 'google',
  remoteName: 'drive',
);
const _work = RepositoryConfig(
  id: 'work',
  name: 'Work files',
  path: 'Backups/work',
  type: 'dropbox',
  remoteName: 'dropbox',
);

const _repositories = [_mac, _photos, _work];

final _stats = DashboardStats(
  totalSnapshots: 34,
  totalSizeBytes: 26424111765,
  daysSinceLastBackup: 0,
  lastBackupTime: DateTime.now().subtract(const Duration(minutes: 12)),
  totalFileCount: 12480,
  compressionSpaceSaving: 68,
  compressionRatio: 1.56,
  statsLoaded: true,
);

List<SnapshotSummary> _snapshots() {
  final now = DateTime.now();
  const folders = {
    'Pictures': 12,
    'Documents': 8,
    'Desktop': 5,
    'Music': 4,
    'Movies': 3,
    'Projects': 2,
  };
  return [
    for (final (g, MapEntry(key: name, value: count))
        in folders.entries.indexed)
      for (var v = 0; v < count; v++)
        SnapshotSummary(
          id: 'snap-$g-$v',
          time: now
              .subtract(Duration(minutes: 12 + 190 * g))
              .subtract(Duration(hours: 24 * v, minutes: 37 * (v % 4))),
          paths: ['~/$name'],
          hostname: 'MacBook Pro',
          tags: g == 0 ? const ['photos'] : const [],
        ),
  ];
}

/// What the newest version of a folder changed.
DiffResult _diff() => DiffResult(
  changes: [
    for (final name in [
      'Beach at dusk.jpg',
      'Garden.jpg',
      'IMG_2317.HEIC',
      'IMG_2318.HEIC',
      'IMG_2319.HEIC',
      'Kitchen plan.png',
      'Old bridge.jpg',
      'Trail map.png',
    ])
      DiffChange(path: '~/Pictures/$name', modifier: '+'),
  ],
  stats: DiffStats(
    changedFiles: 8,
    added: DiffStat(files: 8),
    removed: DiffStat(),
  ),
);

/// The two folder sync pairs of the sample backup.
Future<void> _savePairs(AppDatabase database) async {
  for (final (id, name, mode, from, to) in [
    ('edits', 'Photo edits', fs.SyncMode.twoWay, '~/Pictures/Edits', 'edits'),
    ('docs', 'Documents', fs.SyncMode.copy, '~/Documents', 'documents'),
  ]) {
    await SyncPairService(database).save(
      SyncPair(
        id: id,
        repositoryId: _mac.id,
        name: name,
        sources: [SyncEndpoint(kind: 'local', path: from, localPath: from)],
        destinations: [
          SyncEndpoint(
            kind: 'remote',
            connectionId: 'drive',
            remoteName: 'drive',
            path: to,
          ),
        ],
        mode: mode,
        status: fs.SyncPairStatus.idle,
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
      ),
    );
  }
}

List<ActivityFeedItem> _feed() => [
  ActivityFeedItem(
    id: 'backup',
    kind: ActivityKind.backup,
    title: 'Backup succeeded',
    detail: 'Scheduled',
    time: DateTime.now().subtract(const Duration(minutes: 12)),
    subtitle: 'Scheduled · 12m ago',
  ),
  ActivityFeedItem(
    id: 'sync',
    kind: ActivityKind.sync,
    title: 'Sync finished',
    detail: 'Started by you',
    time: DateTime.now().subtract(const Duration(hours: 4)),
    subtitle: 'Started by you · 4h ago',
  ),
  ActivityFeedItem(
    id: 'cleanup',
    kind: ActivityKind.maintenance,
    title: 'Cleanup completed successfully',
    detail: 'Automatic',
    time: DateTime.now().subtract(const Duration(days: 1)),
    subtitle: 'Automatic · Yesterday',
  ),
];

/// The backups a scene starts with, and what it adds on the way.
class _Library {
  List<RepositoryConfig> backups = _repositories;
  DashboardStats stats = _stats;
  List<SnapshotSummary> snapshots = _snapshots();

  void clear() {
    backups = const [];
    stats = const DashboardStats(
      totalSnapshots: 0,
      totalSizeBytes: 0,
      daysSinceLastBackup: -1,
      statsLoaded: true,
    );
    snapshots = const [];
  }

  void backedUp() {
    stats = DashboardStats(
      totalSnapshots: 1,
      totalSizeBytes: 26424111765,
      daysSinceLastBackup: 0,
      lastBackupTime: DateTime.now(),
      totalFileCount: 12480,
      compressionSpaceSaving: 68,
      statsLoaded: true,
    );
    snapshots = [
      SnapshotSummary(
        id: 'first',
        time: DateTime.now(),
        paths: const ['~/Pictures', '~/Documents'],
        hostname: 'MacBook Pro',
      ),
    ];
  }
}

/// The backup queue of a scene. [run] moves the running backup on.
class _Queue extends BackupQueueController {
  _Queue({this.start});

  final double? start;

  @override
  BackupQueueState build() =>
      start == null ? const BackupQueueState() : _running(start!);

  void run(double done) => state = _running(done);

  void idle() => state = const BackupQueueState();

  static BackupQueueState _running(double done) => BackupQueueState(
    activeJobId: 'job',
    jobs: [
      BackupQueueJob(
        id: 'job',
        repository: _mac,
        request: BackupRequest(sources: ['~/Pictures'], backupId: 'sample'),
        status: BackupQueueJobStatus.archiving,
        progress: BackupProgress(
          percentDone: done,
          filesDone: (12480 * done).round(),
          totalFiles: 12480,
          secondsRemaining: math.max(60, (420 * (1 - done)).round()),
        ),
        createdAt: DateTime.now(),
      ),
    ],
  );
}

class _FreeDevice extends DeviceConditions {
  @override
  Future<String?> blockedReason({
    required bool batteryAware,
    required bool chargingOnly,
    required NetworkConstraint network,
  }) async => null;
}

class _NoPreferences implements FilesPreferencesStore {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String json) async {}
}

FolderTarget _folder(String id, String title) =>
    FolderTarget(FolderPath([FolderRef(id: id, title: title)]));

List<PlaceSection> _places() => groupPlaces({
  PlaceGroup.thisDevice: [
    for (final name in ['Home', 'Documents', 'Pictures', 'Downloads'])
      PlaceItem(
        key: name,
        title: name,
        target: _folder('local:${name.toLowerCase()}', name),
      ),
  ],
  PlaceGroup.connections: [
    PlaceItem(
      key: 'drive',
      title: 'Google Drive',
      target: _folder('conn:drive', 'Google Drive'),
    ),
    PlaceItem(
      key: 'dropbox',
      title: 'Dropbox',
      target: _folder('conn:dropbox', 'Dropbox'),
    ),
  ],
  PlaceGroup.backups: [
    for (final repository in _repositories)
      PlaceItem(
        key: repository.id,
        title: repository.name,
        target: BackupTarget(repository),
      ),
  ],
  PlaceGroup.syncPairs: [
    PlaceItem(
      key: 'pair',
      title: 'Photo edits',
      target: _folder('pair:edits/a', 'Photo edits'),
    ),
  ],
});

LocationsService _listing() {
  String ago(Duration age) =>
      DateTime.now().subtract(age).toUtc().toIso8601String();
  final items = [
    for (final (i, name) in [
      'Desktop',
      'Documents',
      'Downloads',
      'Movies',
      'Music',
      'Pictures',
      'Projects',
    ].indexed)
      entryJson(name, folder: true, modified: ago(Duration(hours: 3 + 9 * i))),
    entryJson(
      'Budget 2026.xlsx',
      size: 84 * 1000,
      modified: ago(const Duration(hours: 2)),
    ),
    entryJson(
      'Invoices.zip',
      size: 18400 * 1000,
      modified: ago(const Duration(days: 2)),
    ),
    entryJson(
      'Trip plan.pdf',
      size: 2100 * 1000,
      modified: ago(const Duration(days: 4)),
    ),
  ];
  return LocationsService((method, payload) async {
    return switch (method) {
      'listStart' => okEnvelope({
        'listing_id': 'l0123456789abcdef',
        'listed_at': DateTime.now().toUtc().toIso8601String(),
        'cached': false,
      }),
      'listNext' => okEnvelope({'items': items, 'done': true}),
      'resolve' => okEnvelope(
        locationJson('local:home', capabilities: localCaps),
      ),
      _ => okEnvelope(),
    };
  });
}

/// Where the camera looks and where the pointer is, in app pixels.
class _View extends ChangeNotifier {
  _View(this.size)
    : center = size.center(Offset.zero),
      pointer = Offset(size.width * .62, size.height * .7);

  final Size size;
  Offset center;
  double zoom = 1;
  Offset pointer;
  bool showPointer = false;

  /// 0 when a click starts, 1 when its ring is gone.
  double click = 1;

  /// The part of the app a step is about. [lit] 1 darkens the rest.
  Rect focus = Rect.zero;
  double lit = 0;

  /// How many of the [_steps] steps are finished, and whether to show it.
  int done = 0;
  bool showSteps = true;

  Matrix4 get matrix {
    // The frame never leaves the window.
    final half = Offset(size.width, size.height) / (2 * zoom);
    final x = center.dx.clamp(half.dx, size.width - half.dx);
    final y = center.dy.clamp(half.dy, size.height - half.dy);
    return Matrix4.identity()
      ..scaleByDouble(zoom, zoom, 1, 1)
      ..translateByDouble(half.dx - x, half.dy - y, 0, 1);
  }

  void changed() => notifyListeners();
}

class _PointerPainter extends CustomPainter {
  const _PointerPainter(this.view);

  final _View view;

  @override
  void paint(Canvas canvas, Size size) {
    if (!view.showPointer) return;
    if (view.lit > 0) _paintSpotlight(canvas, size);
    if (view.showSteps) _paintSteps(canvas, size);
    final at = MatrixUtils.transformPoint(view.matrix, view.pointer);
    if (view.click < 1) {
      final t = Curves.easeOut.transform(view.click);
      canvas.drawCircle(
        at,
        10 + 30 * t,
        Paint()
          ..color = const Color(0xFF5B9BFF).withValues(alpha: .45 * (1 - t)),
      );
    }
    final press = view.click < .35 ? .88 : 1.0;
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(0, 25)
      ..lineTo(6.2, 19.4)
      ..lineTo(10.2, 28.6)
      ..lineTo(14.6, 26.7)
      ..lineTo(10.7, 17.7)
      ..lineTo(19, 17.2)
      ..close();
    canvas
      ..save()
      ..translate(at.dx, at.dy)
      ..scale(1.25 * press);
    canvas.drawShadow(path, const Color(0xFF000000), 4, false);
    canvas.drawPath(path, Paint()..color = const Color(0xFFFFFFFF));
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xFF111318)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.restore();
  }

  void _paintSpotlight(Canvas canvas, Size size) {
    final box = RRect.fromRectAndRadius(
      MatrixUtils.transformRect(view.matrix, view.focus),
      const Radius.circular(18),
    );
    canvas.drawPath(
      Path.combine(
        PathOperation.difference,
        Path()..addRect(Offset.zero & size),
        Path()..addRRect(box),
      ),
      Paint()..color = Color.fromRGBO(0, 0, 0, .74 * view.lit),
    );
    canvas.drawRRect(
      box,
      Paint()
        ..color = Color.fromRGBO(255, 255, 255, .16 * view.lit)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
  }

  void _paintSteps(Canvas canvas, Size size) {
    const width = 46.0, gap = 9.0;
    const total = _steps * width + (_steps - 1) * gap;
    final left = (size.width - total) / 2;
    final pill = RRect.fromRectAndRadius(
      Rect.fromLTWH(left - 20, size.height - 52, total + 40, 28),
      const Radius.circular(14),
    );
    canvas.drawRRect(pill, Paint()..color = const Color(0xE6101114));
    canvas.drawRRect(
      pill,
      Paint()
        ..color = const Color(0x24FFFFFF)
        ..style = PaintingStyle.stroke,
    );
    for (var i = 0; i < _steps; i++) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(left + i * (width + gap), size.height - 40.5, width, 5),
          const Radius.circular(3),
        ),
        Paint()
          ..color = i < view.done
              ? const Color(0xFF7DB2FF)
              : const Color(0x33FFFFFF),
      );
    }
  }

  @override
  bool shouldRepaint(_PointerPainter oldDelegate) => true;
}

/// One window of the app, its camera, and the frames taken of it.
class _Film {
  _Film(
    this.tester,
    this.view,
    this.queue,
    this.navigator,
    this.container,
    this.library,
  );

  static const _key = Key('site-media');

  final WidgetTester tester;
  final _View view;
  final _Queue queue;
  final GlobalKey<NavigatorState> navigator;
  final ProviderContainer container;
  final _Library library;
  String? _clip;
  double _scale = 1;
  int _frame = 0;

  static Future<_Film> open(
    WidgetTester tester, {
    required Size size,
    required Brightness brightness,
    required AppDatabase database,
    Widget? home,
    Widget? page,
    int tab = 1,
    double? running,
    bool empty = false,
    FakeViewPadding? padding,
  }) async {
    final library = _Library();
    if (empty) library.clear();
    final view = _View(size);
    final queue = _Queue(start: running);
    final navigator = GlobalKey<NavigatorState>();
    // [padding] is a phone's or a tablet's, which have no title bar.
    final wide = padding == null && size.width >= 760;
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size
      ..padding =
          padding ??
          (wide
              ? FakeViewPadding.zero
              : const FakeViewPadding(top: 47, bottom: 22));
    addTearDown(tester.view.reset);

    final overrides = <Override>[
      appDatabaseProvider.overrideWithValue(database),
      repositoriesProvider.overrideWith((ref) async => library.backups),
      storedSelectedRepositoryIdProvider.overrideWith((ref) async => _mac.id),
      for (final repository in _repositories) ...[
        repositoryStatsProvider(repository)
            .overrideWith((ref) async => library.stats),
        repositorySnapshotsProvider(repository)
            .overrideWith((ref) async => library.snapshots),
        recentFilesProvider(repository).overrideWith((ref) async => const []),
        activityFeedProvider(repository).overrideWith((ref) async => _feed()),
        snapshotDiffProvider(
          repository: repository,
          snapshotId1: 'snap-0-1',
          snapshotId2: 'snap-0-0',
        ).overrideWith((ref) async => _diff()),
        backupPolicyProvider(repository.id).overrideWith(
          (ref) async => SyncPolicy(
            trigger: SyncTrigger.scheduled,
            cronExpression: '@daily',
            syncSources: ['~/Pictures', '~/Documents'],
          ),
        ),
      ],
      backupQueueControllerProvider.overrideWith(() => queue),
      deviceConditionsProvider.overrideWithValue(_FreeDevice()),
      filesPreferencesStoreProvider.overrideWithValue(_NoPreferences()),
      locationsServiceProvider.overrideWithValue(_listing()),
      placeSectionsProvider.overrideWith((ref) async => _places()),
    ];
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: overrides,
    );
    addTearDown(container.dispose);
    container.read(selectedRepositoryIdProvider.notifier).set(_mac.id);
    container.read(threeTabIndexProvider).value = tab;

    final theme = AppThemeBuilder.build(
      preset: AppThemeCatalog.presets.first,
      brightness: brightness,
    );
    // A second scene in one test must not reuse the first one's navigators.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: RepaintBoundary(
          key: _key,
          child: ListenableBuilder(
            listenable: view,
            builder: (context, app) => CustomPaint(
              foregroundPainter: _PointerPainter(view),
              child: ClipRect(
                child: Transform(transform: view.matrix, child: app),
              ),
            ),
            child: MaterialApp(
              navigatorKey: navigator,
              debugShowCheckedModeBanner: false,
              theme: theme,
              builder: (context, child) => wide
                  ? Overlay.wrap(
                      child: Column(
                        children: [
                          const DesktopTitleBar(),
                          Expanded(child: child!),
                        ],
                      ),
                    )
                  : child!,
              home: home ?? const ThreeTabShell(),
            ),
          ),
        ),
      ),
    );
    final film = _Film(tester, view, queue, navigator, container, library);
    await film.settle();
    if (page != null) {
      film.push(page);
      await film.settle();
    }
    return film;
  }

  /// Lets real reads (database, assets) finish and animations run out.
  Future<void> settle() async {
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 12)),
      );
      await tester.pump(const Duration(milliseconds: 120));
    }
  }

  /// Shows what changed in [library].
  void refresh() {
    container
      ..invalidate(repositoriesProvider)
      ..invalidate(repositoryStatsProvider(_mac))
      ..invalidate(repositorySnapshotsProvider(_mac));
  }

  /// Opens [page] in the Backup tab, as the app does.
  void push(Widget page) => unawaited(
    backupNavigatorKey.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => page),
    ),
  );

  Future<void> shot(String name, {double scale = 2}) async {
    final bytes = await tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(_key),
      );
      final image = await boundary.toImage(pixelRatio: scale);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return data!.buffer.asUint8List();
    });
    final file = File('$_outDir/$name.png');
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(bytes!);
  }

  void record(String clip, {required double scale}) {
    _clip = clip;
    _scale = scale;
    view.showPointer = true;
    view.changed();
  }

  /// Plays [seconds], moving the camera and the pointer on the way.
  Future<void> play(
    double seconds, {
    Offset? look,
    double? zoom,
    Offset? pointer,
    Rect? focus,
    double? lit,
    void Function(double t)? each,
  }) async {
    final frames = math.max(1, (seconds * _fps).round());
    final (fromCenter, fromZoom, fromPointer, fromFocus, fromLit) = (
      view.center,
      view.zoom,
      view.pointer,
      view.focus,
      view.lit,
    );
    for (var i = 1; i <= frames; i++) {
      final t = Curves.easeInOutCubic.transform(i / frames);
      if (look != null) view.center = Offset.lerp(fromCenter, look, t)!;
      if (zoom != null) view.zoom = ui.lerpDouble(fromZoom, zoom, t)!;
      if (pointer != null) {
        view.pointer = Offset.lerp(fromPointer, pointer, t)!;
      }
      if (focus != null) {
        view.focus = fromLit == 0 ? focus : Rect.lerp(fromFocus, focus, t)!;
      }
      if (lit != null) view.lit = ui.lerpDouble(fromLit, lit, t)!;
      if (view.click < 1) view.click = math.min(1, view.click + 2.4 / _fps);
      each?.call(i / frames);
      view.changed();
      await tester.pump(const Duration(microseconds: 1000000 ~/ _fps));
      if (_clip != null) {
        await shot(
          'frames/$_clip/${(_frame++).toString().padLeft(4, '0')}',
          scale: _scale,
        );
      }
    }
  }

  /// The first box around [finder] that is at least [width] wide, in app pixels.
  Rect box(Finder finder, double width) {
    RenderObject? node = tester.renderObject(finder);
    while (node is! RenderBox || node.size.width < width) {
      node = node?.parent;
      if (node == null) throw StateError('nothing around $finder is that wide');
    }
    return MatrixUtils.transformRect(
      Matrix4.inverted(view.matrix)..multiply(node.getTransformTo(null)),
      Offset.zero & node.size,
    );
  }

  /// One step: lights the box of [width] around [finder], then clicks it.
  Future<void> step(
    Finder finder,
    double width, {
    bool click = true,
    bool tap = true,
  }) async {
    final lit = box(finder, width);
    await play(
      .65,
      look: lit.center,
      zoom: 1.38,
      focus: lit.inflate(8),
      lit: 1,
    );
    await play(.15);
    if (click) await this.click(finder, travel: .45, tap: tap);
    view.done++;
  }

  /// A still from another camera position, without the spotlight and the bars.
  Future<void> still(
    String name, {
    required Offset look,
    required double zoom,
  }) async {
    final (center, was) = (view.center, view.zoom);
    view
      ..center = look
      ..zoom = zoom
      ..lit = 0
      ..showSteps = false
      ..changed();
    await tester.pump();
    await shot(name);
    view
      ..center = center
      ..zoom = was
      ..lit = 1
      ..showSteps = true
      ..changed();
  }

  /// The whole window again, all of it lit.
  Future<void> rest(double seconds) =>
      play(seconds, look: _desktop.center(Offset.zero), zoom: 1, lit: 0);

  /// The centre of [finder] in app pixels, whatever the camera shows.
  Offset at(Finder finder) => MatrixUtils.transformPoint(
    Matrix4.inverted(view.matrix),
    tester.getCenter(finder),
  );

  Future<void> click(
    Finder finder, {
    double travel = .7,
    bool tap = true,
  }) async {
    await play(travel, pointer: at(finder));
    view.click = 0;
    if (tap) await tester.tap(finder, warnIfMissed: false);
    await play(.35);
  }

  Future<void> type(Finder field, String text) async {
    for (var i = 1; i <= text.length; i++) {
      await tester.runAsync(
        () => tester.enterText(field, text.substring(0, i)),
      );
      if (i.isEven || i == text.length) await play(1 / _fps);
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(loadToneTestFonts);
  late AppDatabase database;
  setUp(() => database = AppDatabase.test(NativeDatabase.memory()));
  tearDown(() => database.close());

  void scene(
    String name,
    Future<void> Function(WidgetTester tester) body, {
    TargetPlatform platform = TargetPlatform.macOS,
  }) {
    testWidgets(name, (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      debugDisableShadows = false;
      for (final name in [
        'dev.fluttercommunity.plus/charging',
        'dev.fluttercommunity.plus/connectivity_status',
        'org.syncter/folder_access_progress',
      ]) {
        tester.binding.defaultBinaryMessenger.setMockStreamHandler(
          EventChannel(name),
          MockStreamHandler.inline(onListen: (_, _) {}),
        );
      }
      await tester.runAsync(() => _savePairs(database));
      try {
        await body(tester);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 1));
      } finally {
        debugDefaultTargetPlatformOverride = null;
        debugDisableShadows = true;
      }
    });
  }

  final versions = SnapshotGroup.groupSnapshots(_snapshots());

  Future<void> resize(WidgetTester tester, _Film film, Size size) async {
    tester.view.physicalSize = size;
    await film.settle();
  }

  // An overflow fails the test by itself.
  for (final (device, size, padding) in const [
    ('folded phone', Size(344, 640), FakeViewPadding(top: 40, bottom: 20)),
    ('square foldable', Size(700, 720), FakeViewPadding(top: 32, bottom: 20)),
    ('foldable on its side', Size(842, 674), FakeViewPadding(top: 32)),
    ('tablet', Size(820, 1180), FakeViewPadding(top: 24, bottom: 20)),
    ('phone on its side', Size(844, 390), FakeViewPadding(left: 47, right: 47)),
  ]) {
    scene('every screen fits a $device', platform: TargetPlatform.iOS, (
      tester,
    ) async {
      for (final (tab, page) in <(int, Widget?)>[
        (0, null),
        (1, null),
        (2, null),
        (1, const RepositoryDetailScreen(repository: _mac)),
        (1, VersionHistoryScreen(repository: _mac, group: versions.first)),
        (1, const SetupScreen()),
        (1, const RestoreScreen(repository: _mac)),
        (
          1,
          SnapshotDiffScreen(
            repository: _mac,
            snapshotOld: versions.first.versions[1],
            snapshotNew: versions.first.versions[0],
          ),
        ),
        (1, const FolderSyncPairEditScreen(repository: _mac)),
        (1, const FolderSyncScreen(repository: _mac)),
        (1, const ConnectScreen()),
      ]) {
        await _Film.open(
          tester,
          size: size,
          brightness: Brightness.dark,
          database: database,
          page: page,
          tab: tab,
          padding: padding,
        );
        if (page == null) continue;
        final back = tester.getRect(find.byTooltip('Back').last);
        expect(
          back.left >= padding.left && back.right <= size.width - padding.right,
          isTrue,
          reason: 'the back arrow of $page is off the screen: $back',
        );
      }
    });
  }

  scene('typed text stays when a phone unfolds', platform: TargetPlatform.iOS, (
    tester,
  ) async {
    final film = await _Film.open(
      tester,
      size: const Size(674, 842),
      brightness: Brightness.dark,
      database: database,
      home: const SignUpScreen(email: 'alex@example.com'),
      padding: FakeViewPadding.zero,
    );
    final password = find.byType(EditableText).last;
    await tester.enterText(password, 'correct horse battery');
    await resize(tester, film, const Size(1180, 820));
    expect(
      tester.widget<EditableText>(password).controller.text,
      'correct horse battery',
    );
    expect(tester.widget<EditableText>(password).focusNode.hasFocus, isTrue);
  });

  scene('a list keeps its place when a tablet turns', (tester) async {
    final film = await _Film.open(
      tester,
      size: const Size(820, 600),
      brightness: Brightness.dark,
      database: database,
      page: VersionHistoryScreen(repository: _mac, group: versions.first),
      padding: FakeViewPadding.zero,
    );
    ScrollPosition position() => tester
        .state<ScrollableState>(
          find.descendant(
            of: find.byKey(const PageStorageKey('versions')),
            matching: find.byType(Scrollable),
          ),
        )
        .position;
    position().jumpTo(200);
    await tester.pump();
    await resize(tester, film, const Size(1180, 600));
    expect(position().pixels, 200);
  });

  scene('the open folder stays when a phone folds', (tester) async {
    final film = await _Film.open(
      tester,
      size: const Size(842, 674),
      brightness: Brightness.dark,
      database: database,
      tab: 0,
      padding: FakeViewPadding.zero,
    );
    await tester.tap(find.text('Home').last);
    await film.settle();
    await resize(tester, film, const Size(400, 674));
    expect(
      tester
          .widget<PhoneFolderScreen>(find.byType(PhoneFolderScreen))
          .path
          .current
          .title,
      'Home',
    );

    // Unfolded again, the page makes room for the desktop layout.
    await resize(tester, film, const Size(842, 674));
    expect(find.byType(PhoneFolderScreen), findsNothing);
    expect(find.byType(DesktopFilesView), findsOneWidget);
  });

  if (_outDir.isEmpty) {
    test('website media needs --dart-define=SITE_MEDIA_DIR', () {});
    return;
  }

  for (final brightness in Brightness.values) {
    final theme = brightness.name;

    for (final (device, size, platform) in [
      ('desktop', _desktop, TargetPlatform.macOS),
      ('phone', _phone, TargetPlatform.iOS),
    ]) {
      scene('$device stills $theme', platform: platform, (tester) async {
        Future<void> still(
          String name, {
          Widget? home,
          Widget? page,
          int tab = 1,
          double? running,
        }) async {
          final film = await _Film.open(
            tester,
            size: size,
            brightness: brightness,
            database: database,
            home: home,
            page: page,
            tab: tab,
            running: running,
          );
          await film.shot('screens/$device-$name-$theme');
        }

        await still('backup');
        await still('running', running: .42);
        await still('files', tab: 0);
        await still('settings', tab: 2);
        await still(
          'detail',
          page: const RepositoryDetailScreen(repository: _mac),
        );
        await still(
          'versions',
          page: VersionHistoryScreen(repository: _mac, group: versions.first),
        );
        await still('setup', page: const SetupScreen());
        await still('restore', page: const RestoreScreen(repository: _mac));
        await still(
          'compare',
          page: SnapshotDiffScreen(
            repository: _mac,
            snapshotOld: versions.first.versions[1],
            snapshotNew: versions.first.versions[0],
          ),
        );
        await still(
          'pair',
          page: const FolderSyncPairEditScreen(repository: _mac),
        );
        await still('sync', page: const FolderSyncScreen(repository: _mac));
        await still('storage', page: const ConnectScreen());
        await still(
          'signup',
          home: const SignUpScreen(email: 'alex@example.com'),
        );
      });
    }
  }

  Future<_Film> clip(
    WidgetTester tester,
    String name, {
    Widget? home,
    bool empty = false,
  }) async {
    final film = await _Film.open(
      tester,
      size: _desktop,
      brightness: Brightness.dark,
      database: database,
      home: home,
      empty: empty,
    );
    film.record(name, scale: .75);
    return film;
  }

  scene('clip first-backup', (tester) async {
    final film = await clip(tester, 'first-backup', empty: true);
    await film.play(.6);
    await film.step(find.textContaining('NEW BACKUP'), 200);
    await film.rest(.55);
    await film.step(find.text('This device').last, 540);
    await film.rest(.55);
    final folder = find.byType(EditableText).last;
    await film.step(folder, 340);
    await film.type(folder, '/Volumes/Backup');
    await film.still(
      'screens/desktop-create-dark',
      look: const Offset(1100, 260),
      zoom: 1.6,
    );
    await film.play(.2);
    await film.step(find.text('CREATE'), 370, tap: false);
    film.library.backups = const [_mac];
    film.refresh();
    film.navigator.currentState!.popUntil((route) => route.isFirst);
    backupNavigatorKey.currentState!.popUntil((route) => route.isFirst);
    await film.rest(.7);
    await film.step(find.textContaining('BACK UP').first, 500, tap: false);
    film.queue.run(.02);
    await film.play(2, each: (t) => film.queue.run(.02 + .97 * t));
    film.library.backedUp();
    film.refresh();
    film.queue.idle();
    await film.play(1.3);
    await film.rest(.7);
    await film.play(.8);
  });

  scene('clip app-tour', (tester) async {
    final film = await clip(tester, 'app-tour');
    await film.play(.6);
    await film.step(find.textContaining('BACK UP').first, 500, click: false);
    await film.play(.8);
    await film.rest(.55);
    await film.step(find.bySemanticsLabel('Files').first, 40);
    await film.rest(.6);
    await film.step(find.text('Home').last, 840);
    await film.rest(.6);
    await film.play(1);
    await film.step(find.bySemanticsLabel('Settings').first, 40);
    await film.rest(.6);
    await film.play(1);
    await film.step(find.bySemanticsLabel('Backup').first, 40);
    await film.rest(.6);
    await film.play(.8);
  });

  scene('clip account-setup', (tester) async {
    final film = await clip(
      tester,
      'account-setup',
      home: const SignUpScreen(),
    );
    await film.play(.6);
    final fields = find.byType(EditableText);
    await film.step(fields.first, 550);
    await film.type(fields.first, 'alex@example.com');
    await film.step(fields.last, 550);
    await film.type(fields.last, 'correct horse battery');
    await film.step(find.text('CREATE ACCOUNT'), 550, tap: false);
    unawaited(
      film.navigator.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => const ConnectScreen()),
      ),
    );
    await film.rest(.7);
    await film.step(find.text('Google Drive').first, 400);
    await film.rest(.6);
    await film.step(find.text('SIGN IN'), 590, tap: false);
    await film.rest(.6);
    await film.play(.8);
  });
}
