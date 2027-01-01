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
    await ref.read(secureStoreProvider).storeSession(token);
    state = const AsyncData<bool>(true);
  }

  /// Verifies an SMS code and stores the session. Rethrows the repository's
  /// [ApiException] (e.g. `full_name_required`, `otp_invalid`).
  Future<OtpSession> verifyOtp(OtpVerifyRequest request) async {
    final session = await ref.read(authRepositoryProvider).verifyOtp(request);
    await ref.read(secureStoreProvider).storeSession(session.accessToken);
    state = const AsyncData<bool>(true);
    return session;
  }

  /// Chooses a new password with the code received, and signs in.
  Future<void> resetPassword({
    required String identifier,
    required String code,
    required String newPassword,
  }) async {
    final token = await ref.read(authRepositoryProvider).resetPassword(
          identifier: identifier,
          code: code,
          newPassword: newPassword,
        );
    await ref.read(secureStoreProvider).storeSession(token);
    state = const AsyncData<bool>(true);
  }

  Future<void> register(RegisterRequest request) async {
    await ref.read(authRepositoryProvider).register(request);
    await login(request.identifier, request.password);
  }

  Future<void> changePassword(String current, String next) async {
    final token = await ref.read(authRepositoryProvider).changePassword(current, next);
    await ref.read(secureStoreProvider).storeSession(token);
  }

  Future<void> logout() async {
    final store = ref.read(secureStoreProvider);
    await store.deleteToken();
    await store.delete(SecureStore.ticketsCacheKey);
    await store.delete(SecureStore.ticketsOwnerKey);
    state = const AsyncData<bool>(false);
  }

  /// Called by the HTTP layer when the token is rejected (401 outside
  /// `/auth/*`, or 401 `invalid_token`: expired or revoked server-side).
  /// The router redirect then sends the user to sign-in.
  Future<void> handleUnauthorized() async {
    if (state.valueOrNull == false) return;
    await ref.read(secureStoreProvider).deleteToken();
    state = const AsyncData<bool>(false);
  }
}

final authControllerProvider = AsyncNotifierProvider<AuthController, bool>(
  AuthController.new,
);
