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

/// `OtpRequestOut`: a code was "sent" by SMS. In dev with simulated SMS the
/// backend echoes the code ([simulatedCode]) so testers can sign in.
class OtpChallenge {
  const OtpChallenge({
    required this.expiresAt,
    required this.simulated,
    this.simulatedCode,
  });

  factory OtpChallenge.fromJson(Json j) => OtpChallenge(
        expiresAt: jDate(j, 'expires_at'),
        simulated: jBool(j, 'simulated'),
        simulatedCode: jStringOrNull(j, 'simulated_code'),
      );

  final DateTime? expiresAt;
  final bool simulated;
  final String? simulatedCode;
}

/// `ForgotPasswordOut`. Never says whether the account exists.
class PasswordResetRequest {
  const PasswordResetRequest({
    required this.byEmail,
    required this.deliveryAvailable,
    this.simulatedCode,
  });

  factory PasswordResetRequest.fromJson(Json j) => PasswordResetRequest(
        byEmail: jStringOrNull(j, 'channel') == 'email',
        deliveryAvailable: jBool(j, 'delivery_available'),
        simulatedCode: jStringOrNull(j, 'simulated_code'),
      );

  final bool byEmail;

  /// False while the server cannot send e-mails (or SMS): the NAFAR team
  /// gives the code instead.
  final bool deliveryAvailable;
  final String? simulatedCode;
}

/// `TokenOut` returned by `/auth/otp/verify`.
class OtpSession {
  const OtpSession({required this.accessToken, this.isNewUser = false});

  final String accessToken;
  final bool isNewUser;
}

/// `OtpVerifyIn`.
class OtpVerifyRequest {
  const OtpVerifyRequest({
    required this.phone,
    required this.code,
    this.fullName,
    this.preferredLanguage = 'fr',
  });

  final String phone;
  final String code;
  final String? fullName;
  final String preferredLanguage;

  Json toJson() => <String, dynamic>{
        'phone': phone,
        'code': code,
        if (fullName != null && fullName!.trim().isNotEmpty)
          'full_name': fullName!.trim(),
        'preferred_language': preferredLanguage,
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

  /// Asks the backend to send a 6-digit code by SMS to [phone] (E.164).
  ///
  /// Throws [ApiException] with `otp_rate_limited` / `rate_limited` (429)
  /// when too many codes were requested.
  ///
  /// [language] is the app language: the SMS uses it when the number has no
  /// account yet (an existing account gets its own language).
  ///
  /// [captchaToken] is a fresh bot-check token, required when
  /// [PublicConfig.captchaRequired] (`captcha_failed` otherwise).
  Future<OtpChallenge> requestOtp(
    String phone, {
    String? language,
    String? captchaToken,
  }) async {
    try {
      final res = await _dio.post<Object?>(
        '/auth/otp/request',
        data: <String, dynamic>{
          'phone': phone,
          if (language != null) 'language': language,
          if (captchaToken != null) 'captcha_token': captchaToken,
        },
      );
      return OtpChallenge.fromJson(asJson(res.data));
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }

  /// What the app needs before signing in: is a bot check required?
  Future<PublicConfig> publicConfig() async {
    try {
      final res = await _dio.get<Object?>('/config/public');
      return PublicConfig.fromJson(asJson(res.data));
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }

  /// Signs in (or signs up when [OtpVerifyRequest.fullName] is given).
  ///
  /// Throws [ApiException] with code `full_name_required` (422) when the
  /// phone has no account yet: the code is NOT consumed, so resubmit the same
  /// code with a name. `otp_invalid` (422) for a wrong or expired code.
  Future<OtpSession> verifyOtp(OtpVerifyRequest request) async {
    try {
      final res = await _dio.post<Object?>(
        '/auth/otp/verify',
        data: request.toJson(),
      );
      final body = asJson(res.data);
      final token = jStringOrNull(body, 'access_token');
      if (token == null || token.isEmpty) {
        throw const ApiException(message: 'missing access_token');
      }
      return OtpSession(
        accessToken: token,
        isNewUser: jBool(body, 'is_new_user'),
      );
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }

  /// Asks for a code to choose a new password, by e-mail or SMS depending on
  /// [identifier].
  Future<PasswordResetRequest> forgotPassword(
    String identifier, {
    String? captchaToken,
  }) async {
    try {
      final res = await _dio.post<Object?>(
        '/auth/password/forgot',
        data: <String, dynamic>{
          'identifier': identifier,
          if (captchaToken != null) 'captcha_token': captchaToken,
        },
      );
      return PasswordResetRequest.fromJson(asJson(res.data));
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }

  /// Sets the new password and returns an access token. `otp_invalid` (422)
  /// for a wrong or expired code.
  Future<String> resetPassword({
    required String identifier,
    required String code,
    required String newPassword,
  }) async {
    try {
      final res = await _dio.post<Object?>(
        '/auth/password/reset',
        data: <String, dynamic>{
          'identifier': identifier,
          'code': code,
          'new_password': newPassword,
        },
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

/// Public server settings (`GET /config/public`).
class PublicConfig {
  const PublicConfig({
    required this.captchaRequired,
    this.streamingSimulated = true,
  });

  factory PublicConfig.fromJson(Map<String, dynamic> j) {
    final sim = j['simulated'];
    return PublicConfig(
      captchaRequired: j['captcha_required'] == true,
      streamingSimulated: sim is Map ? sim['streaming'] != false : true,
    );
  }

  final bool captchaRequired;

  /// False once a real live provider is connected: the apps then stop
  /// labelling the live as a simulation.
  final bool streamingSimulated;
}

/// Server settings, fetched once per app start.
final publicConfigProvider = FutureProvider<PublicConfig>(
  (ref) => ref.watch(authRepositoryProvider).publicConfig(),
);

/// Show the "simulation" label only when the server says the live is
/// simulated (hidden while unknown, so a real broadcast is never mislabelled).
final streamingSimulatedProvider = Provider<bool>(
  (ref) =>
      ref.watch(publicConfigProvider).valueOrNull?.streamingSimulated ?? false,
);
