import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/platform/app_runtime.dart';
import 'package:test/test.dart';

void main() {
  group('repositoryTransportKindFor', () {
    test('webEmbedded + empty remote returns embeddedLocal', () {
      expect(
        repositoryTransportKindFor(variant: AppVariant.webEmbedded, remote: ''),
        RepositoryTransportKind.embeddedLocal,
      );
    });

    test('webEmbedded + "local" returns embeddedLocal', () {
      expect(
        repositoryTransportKindFor(
          variant: AppVariant.webEmbedded,
          remote: 'local',
        ),
        RepositoryTransportKind.embeddedLocal,
      );
    });

    test('webEmbedded + "LOCAL" returns embeddedLocal', () {
      expect(
        repositoryTransportKindFor(
          variant: AppVariant.webEmbedded,
          remote: 'LOCAL',
        ),
        RepositoryTransportKind.embeddedLocal,
      );
    });

    test('webEmbedded + "  local  " returns embeddedLocal', () {
      expect(
        repositoryTransportKindFor(
          variant: AppVariant.webEmbedded,
          remote: '  local  ',
        ),
        RepositoryTransportKind.embeddedLocal,
      );
    });

    test('webEmbedded + non-local returns bridge', () {
      expect(
        repositoryTransportKindFor(
          variant: AppVariant.webEmbedded,
          remote: 's3-bucket',
        ),
        RepositoryTransportKind.bridge,
      );
    });

    test('webStandalone + empty returns bridge', () {
      expect(
        repositoryTransportKindFor(
          variant: AppVariant.webStandalone,
          remote: '',
        ),
        RepositoryTransportKind.bridge,
      );
    });

    test('webStandalone + "local" returns bridge', () {
      expect(
        repositoryTransportKindFor(
          variant: AppVariant.webStandalone,
          remote: 'local',
        ),
        RepositoryTransportKind.bridge,
      );
    });
  });
}
