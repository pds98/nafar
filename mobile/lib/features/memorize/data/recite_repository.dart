import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_exception.dart';
import '../../../core/models/json.dart';
import '../../../core/models/recite.dart';

class ReciteRepository {
  ReciteRepository(this._dio);

  final Dio _dio;

  /// Can this server listen to a recitation?
  Future<bool> available() async {
    try {
      final res = await _dio.get<Object?>('/recite/status');
      return asJson(res.data)['available'] == true;
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }

  /// One phrase of the recitation (16-bit mono sound at 16 kHz). The server compares and forgets it.
  Future<PhraseCheck> check(Uint8List pcm,
      {required int surah, required int first, required int last, required int cursor, bool cut = false,
      bool resumed = false}) async {
    try {
      final res = await _dio.post<Object?>(
        '/recite/check',
        queryParameters: <String, dynamic>{
          'surah': surah, 'first': first, 'last': last, 'cursor': cursor, 'cut': cut, 'resumed': resumed,
        },
        data: Stream<List<int>>.value(pcm),
        options: Options(
          contentType: 'application/octet-stream',
          headers: <String, Object>{Headers.contentLengthHeader: pcm.length},
          receiveTimeout: const Duration(seconds: 40),
        ),
      );
      return PhraseCheck.fromJson(asJson(res.data));
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }

  /// Start and end of each word of a verse in a reciter's recording.
  Future<List<WordTime>> wordTimes(String reciterId, int surah, int verse, {bool lowData = false}) async {
    try {
      final res = await _dio.get<Object?>('/recite/timings/$reciterId/$surah/$verse',
          queryParameters: <String, dynamic>{'low_data': lowData},
          options: Options(receiveTimeout: const Duration(seconds: 60)));
      return asJsonList(res.data).map(WordTime.fromJson).toList();
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }
}

final reciteRepositoryProvider = Provider<ReciteRepository>((ref) => ReciteRepository(ref.watch(dioProvider)));

final reciteAvailableProvider =
    FutureProvider.autoDispose<bool>((ref) => ref.watch(reciteRepositoryProvider).available());

typedef WordTimesKey = ({String reciter, int surah, int verse, bool lowData});

final wordTimesProvider = FutureProvider.autoDispose.family<List<WordTime>, WordTimesKey>((ref, k) async {
  final times =
      await ref.watch(reciteRepositoryProvider).wordTimes(k.reciter, k.surah, k.verse, lowData: k.lowData);
  ref.keepAlive();
  return times;
});
