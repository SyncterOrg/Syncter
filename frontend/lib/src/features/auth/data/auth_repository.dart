import 'package:riverpod_annotation/riverpod_annotation.dart';
import '../domain/user.dart';
import 'sync_client_service.dart';

part 'auth_repository.g.dart';

class AuthRepository {
  final SyncClientService _syncClient;

  AuthRepository({required SyncClientService syncClient})
    : _syncClient = syncClient;

  Future<User> login(String email, String password) async {
    final response = await _syncClient.login(email: email, password: password);
    return User(
      id: response.userId,
      email: response.email,
      name: 'User', // Name not available in current response
    );
  }

  Future<User> signUp(String email, String password, String name) async {
    final response = await _syncClient.signup(email: email, password: password);
    return User(id: response.userId, email: response.email, name: name);
  }

  Future<void> logout() async {
    await _syncClient.logout();
  }

  Future<User?> restoreSession() async {
    final response = await _syncClient.tryRestoreSession();
    if (response != null) {
      return User(id: response.userId, email: response.email, name: 'User');
    }
    return null;
  }
}

@riverpod
AuthRepository authRepository(Ref ref) {
  final syncClient = ref.watch(syncClientServiceProvider);
  return AuthRepository(syncClient: syncClient);
}
