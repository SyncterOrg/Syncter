import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../core/ffi/repository.dart';
import '../../../core/ffi/selected_repository_session.dart';
import '../../../core/vault/vault_providers.dart';
import '../../dashboard/domain/repository_config.dart';

part 'webdav_server_provider.g.dart';

typedef WebDavSession = ({
  String backupId,
  String url,
  FFIRepository ffiRepository,
});

/// The read-only WebDAV server of this app, or null while it is off. The
/// engine runs one at a time, and it keeps running after the backup's page is
/// closed, so its address and the way to stop it live here.
@Riverpod(keepAlive: true)
class WebDavServer extends _$WebDavServer {
  @override
  WebDavSession? build() {
    // Nobody can stop it from the first-run or locked page.
    ref.listen(vaultGateControllerProvider, (_, next) {
      if (next != VaultGateState.unlocked) stop().ignore();
    });
    return null;
  }

  Future<void> start(RepositoryConfig repository) async {
    final session = await ref
        .read(selectedRepositorySessionFacadeProvider)
        .connectRepository(repository);
    final result = await session.ffiRepository.startWebDav(
      session.repository.id,
    );
    final baseUrl = (result['url'] ?? '').toString();
    final token = (result['token'] ?? '').toString();
    if (baseUrl.isEmpty || token.isEmpty) {
      throw const FormatException('WebDAV server returned no URL.');
    }
    state = (
      backupId: repository.id,
      url: '$baseUrl?token=${Uri.encodeQueryComponent(token)}',
      ffiRepository: session.ffiRepository,
    );
  }

  Future<void> stop() async {
    final running = state;
    if (running == null) return;
    await running.ffiRepository.stopWebDav();
    state = null;
  }
}
