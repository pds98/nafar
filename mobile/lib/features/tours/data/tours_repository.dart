import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_exception.dart';
import '../../../core/models/json.dart';
import '../../../core/models/tours.dart';

class ToursRepository {
  ToursRepository(this._dio);

  final Dio _dio;

  Future<List<Tour>> tours() async {
    try {
      final res = await _dio.get<Object?>('/tours');
      return asJsonList(res.data).map(Tour.fromJson).toList();
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }
}

final toursRepositoryProvider = Provider<ToursRepository>((ref) => ToursRepository(ref.watch(dioProvider)));

final toursProvider = FutureProvider.autoDispose<List<Tour>>((ref) => ref.watch(toursRepositoryProvider).tours());
