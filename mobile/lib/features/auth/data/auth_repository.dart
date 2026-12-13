import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_exception.dart';
import '../../../core/models/json.dart';
import '../../../core/models/user.dart';

class RegisterRequest {
  const RegisterRequest({
    required this.fullName,
    required this.password,
    required this.preferredLanguage,
    this.phone,
    this.email,
  });

  final String fullName;
  final String password;
  final String preferredLanguage;
  final String? phone;
  final String? email;

  /// Identifier used to sign in right after registration.
  String get identifier =>
      (email != null && email!.isNotEmpty) ? email! : (phone ?? '');

  Json toJson() => <String, dynamic>{
        'full_name': fullName,
        'password': password,
        'preferred_language': preferredLanguage,
        if (phone != null && phone!.isNotEmpty) 'phone': phone,
        if (email != null && email!.isNotEmpty) 'email': email,
      };
}

class AuthRepository {
  AuthRepository(this._dio);

  final Dio _dio;

  /// Returns the access token.
  Future<String> login(String identifier, String password) async {
    try {
      final res = await _dio.post<Object?>(
        '/auth/login',
        data: <String, dynamic>{'identifier': identifier, 'password': password},
      );
      final token = jStringOrNull(asJson(res.data), 'access_token');
      if (token == null || token.isEmpty) {
        throw const ApiException(message: 'missing access_token');
      }
      return token;
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<void> register(RegisterRequest request) async {
    try {
      await _dio.post<Object?>('/auth/register', data: request.toJson());
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<Me> me() async {
    try {
      final res = await _dio.get<Object?>('/me');
      return Me.fromJson(asJson(res.data));
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }
}

final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => AuthRepository(ref.watch(dioProvider)),
);

final meProvider = FutureProvider.autoDispose<Me>(
  (ref) => ref.watch(authRepositoryProvider).me(),
);
