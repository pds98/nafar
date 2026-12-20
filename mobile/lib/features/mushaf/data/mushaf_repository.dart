import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_exception.dart';
import '../../../core/models/json.dart';
import '../../../core/models/mushaf.dart';

class MushafRepository {
  MushafRepository(this._dio);

  final Dio _dio;

  /// Reciters of one reading only: Hafs and Warsh are never mixed.
  Future<List<Reciter>> reciters(String riwaya) async {
    try {
      final res = await _dio.get<Object?>('/quran/reciters', queryParameters: <String, dynamic>{'riwaya': riwaya});
      return asJsonList(res.data).map(Reciter.fromJson).toList();
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }
}

final mushafRepositoryProvider = Provider<MushafRepository>((ref) => MushafRepository(ref.watch(dioProvider)));
