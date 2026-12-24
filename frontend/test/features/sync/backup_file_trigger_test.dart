import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/features/folder_sync/application/folder_sync_watcher.dart';
import 'package:syncter/src/features/sync/application/backup_file_trigger.dart';
import 'package:syncter/src/features/sync/domain/sync_types.dart';

/// Records start/stop calls and can replay a change signal.
class _FakeWatcher implements FolderSyncWatcher {
  String? path;
  Duration? debounce;
  var startCount = 0;
  var stopCount = 0;
  void Function()? _onChange;

  @override
  Future<void> start({
    required String path,
    required Duration debounce,
    required void Function() onChange,
  }) async {
    // Yield once so overlapping reconcile calls would interleave without
    // the queue's serialisation.
    await Future<void>.delayed(const Duration(milliseconds: 1));
    startCount++;
    this.path = path;
    this.debounce = debounce;
    _onChange = onChange;
  }

  @override
  Future<void> stop() async => stopCount++;

  void fire() => _onChange?.call();
}

SyncPolicy _policy({
  SyncTrigger trigger = SyncTrigger.onFileChange,
  int debounceSeconds = 60,
  List<String> sources = const ['/docs', '/pics'],
}) => SyncPolicy(
  trigger: trigger,
  debounceSeconds: debounceSeconds,
  syncSources: sources,
);

void main() {
  late List<_FakeWatcher> created;
  late List<String> fired;
  late BackupFileTrigger trigger;

  setUp(() {
    created = [];
    fired = [];
    trigger = BackupFileTrigger(
      onChange: fired.add,
      watchFiles: true,
      createWatcher: () {
        final watcher = _FakeWatcher();
        created.add(watcher);
        return watcher;
      },
    );
  });

  tearDown(() => trigger.stop());

  test('native platforms start no Dart watcher', () async {
    final nativeCreated = <_FakeWatcher>[];
    final native = BackupFileTrigger(
      onChange: fired.add,
      watchFiles: false,
      createWatcher: () {
        final watcher = _FakeWatcher();
        nativeCreated.add(watcher);
        return watcher;
      },
    );
    await native.reconcile([('repo-1', _policy())]);
    expect(nativeCreated, isEmpty);
    await native.stop();
  });

  test(
    'a backup policy with onFileChange starts one watcher per source',
    () async {
      await trigger.reconcile([('repo-1', _policy())]);

      expect(created, hasLength(2));
      expect(created.map((watcher) => watcher.path), ['/docs', '/pics']);
      expect(created.every((watcher) => watcher.startCount == 1), isTrue);
    },
  );

  test('blank sources are skipped', () async {
    await trigger.reconcile([
      ('repo-1', _policy(sources: ['/docs', '   '])),
    ]);

    expect(created, hasLength(1));
    expect(created.single.path, '/docs');
  });

  test('a folder name may end in a space', () async {
    await trigger.reconcile([
      ('repo-1', _policy(sources: ['/Work '])),
    ]);

    expect(created.single.path, '/Work ');
  });

  test('scheduled and manual policies start no watchers', () async {
    await trigger.reconcile([
      ('repo-1', _policy(trigger: SyncTrigger.scheduled)),
      ('repo-2', _policy(trigger: SyncTrigger.manual)),
    ]);

    expect(created, isEmpty);
  });

  test('reconciling the same input twice restarts nothing', () async {
    final policies = [('repo-1', _policy())];

    await trigger.reconcile(policies);
    await trigger.reconcile(policies);

    expect(created, hasLength(2));
    expect(created.every((watcher) => watcher.startCount == 1), isTrue);
    expect(created.every((watcher) => watcher.stopCount == 0), isTrue);
  });

  test('overlapping reconcile calls never start duplicate watchers', () async {
    final policies = [('repo-1', _policy())];

    await Future.wait([
      trigger.reconcile(policies),
      trigger.reconcile(policies),
    ]);

    expect(created, hasLength(2));
    expect(created.every((watcher) => watcher.startCount == 1), isTrue);
  });

  test('a changed path restarts only that watcher', () async {
    await trigger.reconcile([
      ('repo-1', _policy(sources: ['/docs', '/pics'])),
    ]);
    final first = List.of(created);

    await trigger.reconcile([
      ('repo-1', _policy(sources: ['/docs', '/movies'])),
    ]);

    expect(created, hasLength(3));
    expect(first[0].stopCount, 0);
    expect(first[1].stopCount, 1);
    expect(created.last.path, '/movies');
    expect(created.last.startCount, 1);
  });

  test('a changed debounce restarts only that watcher', () async {
    await trigger.reconcile([
      ('repo-1', _policy(sources: ['/docs'])),
      ('repo-2', _policy(sources: ['/pics'])),
    ]);
    final first = List.of(created);

    await trigger.reconcile([
      ('repo-1', _policy(sources: ['/docs'], debounceSeconds: 120)),
      ('repo-2', _policy(sources: ['/pics'])),
    ]);

    expect(created, hasLength(3));
    expect(first[0].stopCount, 1);
    expect(first[1].stopCount, 0);
    expect(created.last.debounce, const Duration(seconds: 120));
  });

  test('a removed policy stops its watchers', () async {
    await trigger.reconcile([('repo-1', _policy())]);

    await trigger.reconcile(const []);

    expect(created, hasLength(2));
    expect(created.every((watcher) => watcher.stopCount == 1), isTrue);
  });

  test('a policy that no longer qualifies stops its watchers', () async {
    await trigger.reconcile([('repo-1', _policy())]);

    await trigger.reconcile([
      ('repo-1', _policy(trigger: SyncTrigger.scheduled)),
    ]);

    expect(created.every((watcher) => watcher.stopCount == 1), isTrue);
  });

  test('firing a watcher calls onChange with the repository id', () async {
    await trigger.reconcile([
      ('repo-1', _policy(sources: ['/docs'])),
    ]);

    created.single.fire();

    expect(fired, ['repo-1']);
  });

  test('after stop, firing does nothing', () async {
    await trigger.reconcile([
      ('repo-1', _policy(sources: ['/docs'])),
    ]);
    await trigger.stop();
    expect(created.single.stopCount, 1);

    created.single.fire();

    expect(fired, isEmpty);
  });

  test('debounce below the floor clamps to 2 seconds', () async {
    await trigger.reconcile([
      ('repo-1', _policy(sources: ['/docs'], debounceSeconds: 0)),
    ]);

    expect(created.single.debounce, const Duration(seconds: 2));
  });

  test('debounce above the ceiling clamps to 3600 seconds', () async {
    await trigger.reconcile([
      ('repo-1', _policy(sources: ['/docs'], debounceSeconds: 99999)),
    ]);

    expect(created.single.debounce, const Duration(seconds: 3600));
  });
}
