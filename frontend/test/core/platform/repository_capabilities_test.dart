import 'package:syncter/src/core/platform/app_runtime.dart';
import 'package:syncter/src/core/platform/repository_capabilities.dart';
import 'package:syncter/src/features/dashboard/domain/repository_config.dart';
import 'package:test/test.dart';

void main() {
  const localRepository = RepositoryConfig(
    id: 'local-repo',
    name: 'Local Repo',
    path: '/var/backups/local',
  );

  const remoteRepository = RepositoryConfig(
    id: 'remote-repo',
    name: 'Remote Repo',
    path: 'bucket:/snapshots',
    type: 's3',
  );

  group('RepositoryCapabilities runtime mapping', () {
    test(
      'the web app of a server chooses files and folders in the browser',
      () {
        final runtime = AppRuntime.profileForVariant(
          AppVariant.webEmbedded,
          supportsBrowserRestoreDirectoriesFeature: true,
        );

        expect(
          RepositoryCapabilities.backupUiForProfile(
            remoteRepository,
            runtime,
          ).usesBrowserUploadMode,
          isTrue,
        );
        expect(
          RepositoryCapabilities.restoreUiForProfile(
            remoteRepository,
            runtime,
          ).supportsDirectBrowserRestore,
          isTrue,
        );
        expect(
          RepositoryCapabilities.describeForProfile(
            localRepository,
            runtime,
          ).reason,
          'This backup opens only in the desktop app or the CLI.',
        );
      },
    );

    test('standalone web without directory restore keeps local repos unavailable and remote restore download-only', () {
      final runtime = AppRuntime.profileForVariant(
        AppVariant.webStandalone,
        supportsBrowserRestoreDirectoriesFeature: false,
      );

      final localOps = RepositoryCapabilities.operationsForProfile(
        localRepository,
        runtime,
      );
      final remoteOps = RepositoryCapabilities.operationsForProfile(
        remoteRepository,
        runtime,
      );
      final remoteRestoreUi = RepositoryCapabilities.restoreUiForProfile(
        remoteRepository,
        runtime,
      );

      expect(localOps.availability.isAvailable, isFalse);
      expect(remoteOps.restore.isAvailable, isTrue);
      expect(remoteRestoreUi.usesBrowserDownloadMode, isTrue);
      expect(remoteRestoreUi.supportsDirectBrowserRestore, isFalse);
      expect(remoteRestoreUi.supportsNativeZipExport, isFalse);
    });

    test('standalone web with directory restore enables direct browser restore but still blocks local creation', () {
      final runtime = AppRuntime.profileForVariant(
        AppVariant.webStandalone,
        supportsBrowserRestoreDirectoriesFeature: true,
      );

      final localCreation =
          RepositoryCapabilities.localRepositoryCreationSupportForProfile(
            runtime,
          );
      final remoteRestoreUi = RepositoryCapabilities.restoreUiForProfile(
        remoteRepository,
        runtime,
      );
      final remoteOps = RepositoryCapabilities.operationsForProfile(
        remoteRepository,
        runtime,
      );

      expect(localCreation.isAvailable, isFalse);
      expect(remoteRestoreUi.supportsDirectBrowserRestore, isTrue);
      expect(remoteOps.restore.isAvailable, isTrue);
      expect(remoteOps.multiExtract.isAvailable, isTrue);
      expect(
        RepositoryCapabilities.unsupportedMutationReasonForProfile(runtime),
        contains('direct folder restores'),
      );
    });

    test('the web app of a server offers no local folder, only storages', () {
      final runtime = AppRuntime.profileForVariant(AppVariant.webEmbedded);

      final localCreation =
          RepositoryCapabilities.localRepositoryCreationSupportForProfile(
            runtime,
          );
      final localOps = RepositoryCapabilities.operationsForProfile(
        localRepository,
        runtime,
      );
      final remoteRestoreUi = RepositoryCapabilities.restoreUiForProfile(
        remoteRepository,
        runtime,
      );

      expect(localCreation.isAvailable, isFalse);
      expect(localCreation.supportedBackendsSummary, isNot(contains('Local')));
      expect(localOps.availability.isAvailable, isFalse);
      for (final action in [
        localOps.backup,
        localOps.restore,
        localOps.prune,
        localOps.manageSnapshots,
        localOps.multiExtract,
      ]) {
        expect(action.isAvailable, isFalse);
      }
      final remoteOps = RepositoryCapabilities.operationsForProfile(
        remoteRepository,
        runtime,
      );
      expect(remoteOps.backup.isAvailable, isTrue);
      expect(remoteOps.restore.isAvailable, isTrue);
      expect(remoteRestoreUi.usesBrowserDownloadMode, isTrue);
      expect(remoteRestoreUi.supportsDirectBrowserRestore, isFalse);
    });
  });
}
