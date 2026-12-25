import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/database/app_database.dart';
import 'package:syncter/src/core/theme/appearance_settings.dart';
import 'package:syncter/src/features/account/data/engine_account.dart';
import 'package:syncter/src/features/settings/data/backup_defaults_service.dart';
import 'package:syncter/src/features/settings/data/sync_preferences_service.dart';
import 'package:syncter/src/features/sync/data/synced_settings_sync_service.dart';

/// The account bundle as the fake engine holds it: one JSON value per key.
class _FakeBundle {
  bool signedIn = true;
  final documents = <String, Map<String, dynamic>>{};
  final exports = <String>[];

  Future<Map<String, dynamic>> call(
    String export,
    Map<String, dynamic> input,
  ) async {
    exports.add(export);
    final data = switch (export) {
      'AccountStatus' => {'signedIn': signedIn, 'email': 'user@example.com'},
      'AccountDocumentGet' => () {
        final key = input['key'] as String;
        final value = documents[key];
        return {'exists': value != null, 'value': value};
      }(),
      'AccountDocumentSet' => () {
        documents[input['key'] as String] = Map<String, dynamic>.from(
          input['value'] as Map,
        );
        return {'success': true};
      }(),
      _ => <String, dynamic>{},
    };
    return {'success': true, 'exit_code': 0, 'data': data};
  }

  EngineAccount account() => EngineAccount(
    serverUrl: () async => 'https://sync.test',
    platform: 'macos',
    call: call,
  );
}

/// Stores the global backup defaults in memory.
class _MemoryDefaults extends BackupDefaultsService {
  _MemoryDefaults(super.database);

  GlobalBackupDefaults? saved;

  @override
  Future<GlobalBackupDefaults> getGlobalDefaults() async =>
      saved ?? const GlobalBackupDefaults();

  @override
  Future<void> updateGlobalDefaults(GlobalBackupDefaults defaults) async {
    saved = defaults;
  }
}

void main() {
  late AppDatabase db;
  late _FakeBundle bundle;
  late _MemoryDefaults defaults;
  late SyncPreferencesService preferences;
  late AppearanceSettingsService appearance;

  SyncedSettingsSyncService service() => SyncedSettingsSyncService(
    database: db,
    account: bundle.account(),
    syncPreferencesService: preferences,
    appearanceSettingsService: appearance,
    backupDefaultsService: defaults,
  );

  setUp(() {
    db = AppDatabase.test(NativeDatabase.memory());
    bundle = _FakeBundle();
    defaults = _MemoryDefaults(db);
    preferences = SyncPreferencesService(db);
    appearance = AppearanceSettingsService(db);
  });

  tearDown(() async {
    await db.close();
  });

  test('signed out: the settings stay on this device', () async {
    bundle.signedIn = false;

    final result = await service().syncDocuments();

    expect(result.skipped, isTrue);
    expect(bundle.exports, ['AccountStatus']);
    expect(bundle.documents, isEmpty);
  });

  test('signed in: this device writes its settings into the bundle', () async {
    final result = await service().syncDocuments();

    expect(result.pushedCount, 3);
    expect(
      bundle.documents.keys,
      containsAll([
        'sync_preferences',
        'appearance_settings',
        'global_backup_defaults',
      ]),
    );
    expect(
      bundle.documents['sync_preferences'],
      (await preferences.getSettings()).toJson(),
    );
  });

  test('an older app keeps what a newer one changed and added', () async {
    await service().syncDocuments();
    const key = 'global_backup_defaults';
    Map<String, dynamic> stored() => bundle.documents[key]!;
    stored()['compression'] = 'max';
    stored()['addedLater'] = 1;
    expect((await service().syncDocuments()).pulledCount, 1);

    // Nothing changed on this device: a second sync changes nothing either.
    stored()['compression'] = 'off';
    await service().syncDocuments();
    expect(stored()['compression'], 'off');
    expect(stored()['addedLater'], 1);
    bundle.exports.clear();
    await service().syncDocuments();
    expect(bundle.exports, isNot(contains('AccountDocumentSet')));

    // A change made here goes up, next to the setting this app cannot read.
    await defaults.updateGlobalDefaults(
      const GlobalBackupDefaults(compression: 'max'),
    );
    await service().syncDocuments();
    expect(stored()['compression'], 'max');
    expect(stored()['addedLater'], 1);
  });

  test('a newer copy in the bundle is read back onto this device', () async {
    // The first sync sends this device's settings and records them as synced.
    final first = await service().syncDocuments();
    expect(first.pushedCount, 3);

    // Another device then changes the settings: flip every flag in the copy.
    final remote = Map<String, dynamic>.from(
      (await preferences.getSettings()).toJson(),
    );
    remote.updateAll((key, value) => value is bool ? !value : value);
    bundle.documents['sync_preferences'] = remote;

    final result = await service().syncDocuments();

    expect(result.pulledCount, 1);
    expect(
      jsonEncode((await preferences.getSettings()).toJson()),
      jsonEncode(remote),
    );
  });
}
