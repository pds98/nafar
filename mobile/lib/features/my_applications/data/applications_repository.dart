import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_exception.dart';
import '../../../core/models/application.dart';
import '../../../core/models/json.dart';

class ApplicationsRepository {
  ApplicationsRepository(this._dio);

  final Dio _dio;

  Future<List<Application>> mine() async {
    try {
      final res = await _dio.get<Object?>('/me/applications');
      return asJsonList(res.data).map(Application.fromJson).toList();
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }

  /// `POST /applications/{id}/confirm` with an `Idempotency-Key`.
  Future<void> confirm(String id, {required String idempotencyKey}) async {
    try {
      await _dio.post<Object?>(
        '/applications/${Uri.encodeComponent(id)}/confirm',
        options: idempotentOptions(idempotencyKey),
      );
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<void> decline(String id) async {
    try {
      await _dio.post<Object?>(
        '/applications/${Uri.encodeComponent(id)}/decline',
      );
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }
}

final applicationsRepositoryProvider = Provider<ApplicationsRepository>(
  (ref) => ApplicationsRepository(ref.watch(dioProvider)),
);

final myApplicationsProvider = FutureProvider.autoDispose<List<Application>>(
  (ref) => ref.watch(applicationsRepositoryProvider).mine(),
);
