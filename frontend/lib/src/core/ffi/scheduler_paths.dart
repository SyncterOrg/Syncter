import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'scheduler.dart';

part 'scheduler_paths.g.dart';

typedef SchedulerPathsResolver = Future<SchedulerPaths> Function();

/// Paths the scheduler needs. They are always explicit so the Go side never
/// guesses where the app keeps its database, vault or restic cache.
Future<SchedulerPaths> resolveSchedulerPaths() async {
  final support = await getApplicationSupportDirectory();
  final cache = await getApplicationCacheDirectory();
  final temp = await getTemporaryDirectory();
  return SchedulerPaths(
    dataDir: support.path,
    databasePath: p.join(support.path, 'syncter.sqlite'),
    vaultPath: p.join(support.path, 'syncter-vault.json'),
    cacheDir: p.join(cache.path, 'restic'),
    tempDir: p.join(temp.path, 'restic'),
  );
}

@Riverpod(keepAlive: true)
SchedulerPathsResolver schedulerPathsResolver(Ref ref) => resolveSchedulerPaths;
