import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/widgets/tone/tone_tokens.dart';
import 'package:syncter/src/features/activity/application/activity_jobs.dart';
import 'package:syncter/src/features/connections/domain/connection.dart';
import 'package:syncter/src/features/setup/application/repository_setup_controller.dart';

class _FakeFfi implements FFIRepository {
  _FakeFfi(this.onRegisterRemote);

  final void Function() onRegisterRemote;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<String> registerRemote(
    String name,
    Map<String, String> config, {
    String workspaceId = '',
    bool reconnect = false,
  }) async {
    onRegisterRemote();
    throw StateError('stop after checking the job');
  }

  @override
  Future<void> registerRemoteFromLogin(
    String remoteName, {
    String workspaceId = '',
  }) async {
    onRegisterRemote();
    throw StateError('stop after checking the job');
  }

  @override
  Future<void> putBackupSettings(
    String backupId,
    Map<String, dynamic> settings,
  ) async {}

  @override
  Future<void> deleteBackupSettings(
    String backupId, {
    required bool forgetKey,
  }) async {}
}

void main() {
  test('creating a backup location registers the job while it runs', () async {
    var sawJob = false;
    late ProviderContainer container;
    container = ProviderContainer(
      overrides: [
        ffiRepositoryProvider.overrideWithValue(
          _FakeFfi(() {
            final jobs = container.read(activityJobsProvider);
            final job = jobs.single;
            expect(job.id, creatingBackupLocationJobId);
            expect(job.title, 'Creating backup location');
            expect(job.icon, 'hard-drive-upload');
            expect(job.role, ToneRole.device);
            sawJob = true;
          }),
        ),
      ],
    );
    addTearDown(container.dispose);

    final connection = Connection(
      id: 'connection-1',
      provider: 's3',
      displayName: 'Work bucket',
      rcloneConfig: '{"type":"s3"}',
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

    await expectLater(
      container
          .read(repositorySetupControllerProvider.notifier)
          .createFromConnection(
            connection: connection,
            path: 'bucket/backups',
            password: 'pw',
          ),
      throwsA(isA<StateError>()),
    );
    expect(sawJob, isTrue);
    expect(container.read(activityJobsProvider), isEmpty);
  });
}
