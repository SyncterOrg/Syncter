import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ffi/scheduler.dart';
import '../../../core/ffi/scheduler_transport.dart';
import '../../folder_sync/data/sync_pair_service.dart';
import '../../permissions/data/folder_permission_service.dart';
import '../../permissions/data/storage_access_service.dart';
import '../data/device_conditions.dart';
import '../data/sync_policy_service.dart';

final phoneSchedulerProvider = Provider<PhoneScheduler>((ref) {
  final scheduler = PhoneScheduler(
    transport: ref.watch(schedulerTransportProvider),
    conditions: ref.watch(deviceConditionsProvider),
    storage: ref.watch(storageAccessServiceProvider),
    folders: ref.watch(folderPermissionServiceProvider),
    policies: ref.watch(syncPolicyServiceProvider),
    pairs: ref.watch(syncPairServiceProvider),
  );
  ref.onDispose(scheduler.dispose);
  return scheduler;
});

/// Tells the engine's scheduler what a phone allows right now. The engine cannot
/// ask a phone about its battery, its network or its folders, and it starts no
/// scheduled work before the first answer.
class PhoneScheduler {
  PhoneScheduler({
    required SchedulerTransport transport,
    required DeviceConditions conditions,
    required StorageAccessService storage,
    required FolderPermissionService folders,
    required SyncPolicyService policies,
    required SyncPairService pairs,
  }) : _transport = transport,
       _conditions = conditions,
       _storage = storage,
       _folders = folders,
       _policies = policies,
       _pairs = pairs;

  final SchedulerTransport _transport;
  final DeviceConditions _conditions;
  final StorageAccessService _storage;
  final FolderPermissionService _folders;
  final SyncPolicyService _policies;
  final SyncPairService _pairs;
  List<StreamSubscription<Object?>>? _changes;

  /// Lets scheduled work start, and keeps the engine informed from now on.
  Future<void> start() async {
    await refresh();
    _changes ??= [
      for (final change in _conditions.changes)
        change.listen((_) => unawaited(_send()), onError: (Object _) {}),
    ];
  }

  /// Opens the folders again and tells the engine about the phone, as it is
  /// needed after the app comes back: a permission may be new or gone.
  Future<void> refresh() async {
    try {
      await openFolders();
    } on Object catch (error) {
      debugPrint('[PhoneScheduler] folders not opened: ${error.runtimeType}');
    }
    await _send();
  }

  Future<void> _send() async {
    try {
      _transport.setConditions(await read());
    } on Object catch (error) {
      debugPrint('[PhoneScheduler] not told: ${error.runtimeType}');
    }
  }

  /// The phone's state for the engine. Android without the file permission shows
  /// apps only a part of each folder, so nothing may run then.
  Future<SchedulerConditionValues> read() async {
    final device = await _conditions.read();
    final storage = await _storage.status();
    return SchedulerConditionValues(
      batteryPercent: device.batteryPercent,
      charging: device.charging,
      network: device.network,
      permissionBlocked: !storage.isAllowed,
    );
  }

  /// Opens the chosen folders on an iPhone, and gets the iCloud files that older
  /// iOS versions hide from the engine.
  Future<void> openFolders() async {
    await _folders.holdAll();
    final inICloud = (await _sources())
        .where((path) => path.contains('/Mobile Documents/'))
        .toList();
    await _folders.downloadIcloudItems(inICloud, placeholdersOnly: true);
  }

  /// Whether anything here runs without a tap.
  Future<bool> hasScheduledWork() async =>
      (await _sources()).isNotEmpty ||
      // A pair of two connections reads no folder of the phone.
      (await _pairs.enabledPairs()).any(
        (pair) => pair.scheduleType != 'manual',
      );

  /// The folders of this phone that scheduled work reads.
  Future<Set<String>> _sources() async => {
    for (final (_, policy)
        in await _policies.getRepositoriesWithAutomaticSync())
      ...policy.syncSources,
    for (final pair in await _pairs.enabledPairs())
      if (pair.scheduleType != 'manual')
        for (final end in [...pair.sources, ...pair.destinations])
          if (end.kind == 'local' && end.path.isNotEmpty) end.path,
  };

  void dispose() {
    for (final change in _changes ?? const <StreamSubscription<Object?>>[]) {
      unawaited(change.cancel());
    }
    _changes = null;
  }
}
