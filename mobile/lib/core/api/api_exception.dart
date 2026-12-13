import 'package:dio/dio.dart';

/// Normalised error thrown by repositories.
///
/// Backend contract (backend/openapi.json):
/// * domain errors: `{"detail": {"code": "...", "message": "..."}}`
///   (`code` is stable and machine-readable, `message` is English);
/// * request validation: FastAPI 422 `{"detail": [{"loc", "msg", "type"}]}`.
class ApiException implements Exception {
  const ApiException({
    required this.message,
    this.statusCode,
    this.code,
    this.isNetworkError = false,
  });

  /// Converts a [DioException] (or anything else) into an [ApiException].
  factory ApiException.from(Object error) {
    if (error is ApiException) return error;
    if (error is DioException) {
      switch (error.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
        case DioExceptionType.connectionError:
          return const ApiException(
            message: 'network',
            code: 'network_error',
            isNetworkError: true,
          );
        case DioExceptionType.badResponse:
          final status = error.response?.statusCode;
          return ApiException.fromResponse(status, error.response?.data);
        // `default` keeps this robust to enum values added by newer dio
        // versions (e.g. transformTimeout).
        default:
          return ApiException(
            message: error.message ?? 'unknown',
            isNetworkError: error.error is! FormatException,
          );
      }
    }
    return ApiException(message: error.toString());
  }

  /// Parses an HTTP error body (exposed for tests).
  factory ApiException.fromResponse(int? status, Object? data) {
    if (data is Map) {
      final detail = data['detail'];
      if (detail is Map) {
        final code = detail['code'];
        final message = detail['message'];
        return ApiException(
          message: message is String ? message : 'HTTP $status',
          code: code is String ? code : null,
          statusCode: status,
        );
      }
      if (detail is List) {
        return ApiException(
          message: detail.map(_validationItem).join(' ; '),
          code: validationErrorCode,
          statusCode: status,
        );
      }
      if (detail is String) {
        return ApiException(message: detail, statusCode: status);
      }
    }
    return ApiException(message: 'HTTP $status', statusCode: status);
  }

  /// Code used for FastAPI request-validation (422 list) errors.
  static const validationErrorCode = 'validation_error';

  final String message;
  final int? statusCode;

  /// Stable backend error code (e.g. `already_applied`, `deadline_passed`).
  final String? code;
  final bool isNetworkError;

  bool get isUnauthorized => statusCode == 401;
  bool get isForbidden => statusCode == 403;
  bool get isConflict => statusCode == 409;
  bool get isValidation => code == validationErrorCode;

  static String _validationItem(Object? d) {
    if (d is! Map) return '$d';
    final loc = d['loc'];
    final field =
        loc is List ? loc.where((Object? x) => x != 'body').join('.') : '';
    final msg = '${d['msg']}';
    return field.isEmpty ? msg : '$field: $msg';
  }

  @override
  String toString() => 'ApiException($statusCode, $code): $message';
}
