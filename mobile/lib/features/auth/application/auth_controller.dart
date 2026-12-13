import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/token_storage.dart';
import '../data/auth_repository.dart';

/// `true` when an access token is stored.
///
/// The app deliberately does NOT require `/me` to succeed at startup so that
/// cached tickets stay reachable offline.
class AuthController extends AsyncNotifier<bool> {
  @override
  Future<bool> build() async {
    try {
      final token = await ref.read(secureStoreProvider).readToken();
      return token != null && token.isNotEmpty;
    } on Exception {
      return false;
    }
  }

  Future<void> login(String identifier, String password) async {
    final token =
        await ref.read(authRepositoryProvider).login(identifier, password);
    await ref.read(secureStoreProvider).writeToken(token);
    state = const AsyncData<bool>(true);
  }

  Future<void> register(RegisterRequest request) async {
    await ref.read(authRepositoryProvider).register(request);
    await login(request.identifier, request.password);
  }

  Future<void> logout() async {
    final store = ref.read(secureStoreProvider);
    await store.deleteToken();
    await store.delete(SecureStore.ticketsCacheKey);
    state = const AsyncData<bool>(false);
  }

  /// Called by the HTTP layer on any 401.
  Future<void> handleUnauthorized() async {
    if (state.valueOrNull == false) return;
    await ref.read(secureStoreProvider).deleteToken();
    state = const AsyncData<bool>(false);
  }
}

final authControllerProvider = AsyncNotifierProvider<AuthController, bool>(
  AuthController.new,
);
