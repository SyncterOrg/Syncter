import 'package:syncter/src/core/ffi/repository.dart';
import 'package:syncter/src/core/platform/app_runtime.dart';
import 'package:test/test.dart';

void main() {
  group('repositoryTransportKindFor', () {
    test(
      'uses embedded-local transport only for embedded web local remotes',
      () {
        expect(
          repositoryTransportKindFor(
            variant: AppVariant.webEmbedded,
            remote: '',
          ),
          RepositoryTransportKind.embeddedLocal,
        );
        expect(
          repositoryTransportKindFor(
            variant: AppVariant.webEmbedded,
            remote: ' local ',
          ),
          RepositoryTransportKind.embeddedLocal,
        );
        expect(
          repositoryTransportKindFor(
            variant: AppVariant.webEmbedded,
            remote: 's3',
          ),
          RepositoryTransportKind.bridge,
        );
      },
    );

    test('uses bridge transport for native and standalone variants', () {
      expect(
        repositoryTransportKindFor(variant: AppVariant.native, remote: ''),
        RepositoryTransportKind.bridge,
      );
      expect(
        repositoryTransportKindFor(
          variant: AppVariant.webStandalone,
          remote: '',
        ),
        RepositoryTransportKind.bridge,
      );
      expect(
        repositoryTransportKindFor(
          variant: AppVariant.webStandalone,
          remote: 'b2',
        ),
        RepositoryTransportKind.bridge,
      );
    });
  });
}
