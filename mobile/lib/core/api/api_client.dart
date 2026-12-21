import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/auth/application/auth_controller.dart';
import '../auth/token_storage.dart';
import '../config/app_config.dart';
import '../offline/offline_files.dart';
import '../offline/offline_texts.dart';
import 'api_exception.dart';
import 'idempotency.dart';

/// Adds `Authorization: Bearer <token>` and reports 401s that invalidate the
/// session (expired or server-revoked token, see [ApiException.shouldSignOut]).
class AuthInterceptor extends Interceptor {
  AuthInterceptor(this._store, this._onUnauthorized);

  final SecureStore _store;
  final void Function() _onUnauthorized;

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    final token = await _store.readToken();
    if (token != null && token.isNotEmpty) {
      options.headers['Authorization'] = 'Bearer $token';
    }
    handler.next(options);
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    if (ApiException.shouldSignOut(
      statusCode: err.response?.statusCode,
      data: err.response?.data,
      path: err.requestOptions.path,
    )) {
      _onUnauthorized();
    }
    handler.next(err);
  }
}

/// Builds the shared [Dio] instance.
Dio buildDio({
  required SecureStore store,
  required void Function() onUnauthorized,
  String baseUrl = AppConfig.apiBaseUrl,
}) {
  final dio = Dio(
    BaseOptions(
      baseUrl: baseUrl,
      connectTimeout: AppConfig.connectTimeout,
      receiveTimeout: AppConfig.receiveTimeout,
      contentType: Headers.jsonContentType,
      responseType: ResponseType.json,
      headers: <String, Object>{'Accept': 'application/json'},
    ),
  );
  dio.interceptors.add(AuthInterceptor(store, onUnauthorized));
  return dio;
}

/// Request options carrying an `Idempotency-Key` header.
Options idempotentOptions(String key) =>
    Options(headers: <String, Object>{IdempotencyKeys.headerName: key});

final dioProvider = Provider<Dio>((ref) {
  final dio = buildDio(
    store: ref.watch(secureStoreProvider),
    // Read lazily at call time (not during provider build) to avoid cycles.
    onUnauthorized: () =>
        ref.read(authControllerProvider.notifier).handleUnauthorized(),
  );
  // Quran texts read once stay readable without network.
  dio.interceptors.add(OfflineTextInterceptor(ref.watch(offlineFilesProvider)));
  ref.onDispose(dio.close);
  return dio;
});
