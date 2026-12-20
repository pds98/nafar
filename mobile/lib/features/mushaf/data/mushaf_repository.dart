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

  Future<T> _get<T>(String path, T Function(Object? data) parse) async {
    try {
      final res = await _dio.get<Object?>(path);
      return parse(res.data);
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }

  /// Where each page of the Madani mushaf (Hafs) begins.
  Future<MushafIndex> pageIndex() => _get('/quran/pages', (d) => MushafIndex.fromJson(asJson(d)));

  /// One page: verified Hafs text and every verified translation of its meaning.
  Future<MushafPage> page(int page) => _get('/quran/page/$page', (d) => MushafPage.fromJson(asJson(d)));

  /// Human voices reading a translation of the meanings.
  Future<List<MeaningVoice>> meaningVoices() =>
      _get('/quran/meaning-voices', (d) => asJsonList(d).map(MeaningVoice.fromJson).toList());
}

final mushafRepositoryProvider = Provider<MushafRepository>((ref) => MushafRepository(ref.watch(dioProvider)));
