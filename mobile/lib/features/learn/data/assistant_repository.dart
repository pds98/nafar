import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_exception.dart';

class AssistantAnswer {
  const AssistantAnswer({required this.answer, required this.open});

  final String answer;

  /// App places to suggest (see [learnKeywords] and the server's list).
  final List<String> open;
}

class AssistantRepository {
  AssistantRepository(this._dio);

  final Dio _dio;

  /// Asks the server's assistant. Throws [ApiException]; code `assistant_offline` when the server
  /// has no assistant (the app then answers from its own guides).
  Future<AssistantAnswer> ask(String question, String lang) async {
    try {
      final res = await _dio.post<Object?>('/assistant/ask',
          data: <String, dynamic>{'question': question, 'lang': lang});
      final data = res.data;
      if (data is! Map) throw const ApiException(message: 'bad_response');
      final open = data['open'];
      return AssistantAnswer(
        answer: (data['answer'] as String?) ?? '',
        open: open is List ? open.whereType<String>().toList() : const <String>[],
      );
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }
}

final assistantRepositoryProvider =
    Provider<AssistantRepository>((ref) => AssistantRepository(ref.watch(dioProvider)));
