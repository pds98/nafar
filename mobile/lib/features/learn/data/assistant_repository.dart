import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_exception.dart';

class AssistantSource {
  const AssistantSource({required this.title, required this.url});

  final String title;
  final String url;
}

class AssistantAnswer {
  const AssistantAnswer({required this.answer, required this.open, this.sources = const <AssistantSource>[]});

  final String answer;

  /// App places to suggest (see [learnKeywords] and the server's list).
  final List<String> open;

  /// Web pages the answer was written from (shown as links).
  final List<AssistantSource> sources;
}

class AssistantRepository {
  AssistantRepository(this._dio);

  final Dio _dio;

  /// Asks the server's assistant. Throws [ApiException]; code `assistant_offline` when the server
  /// has no assistant (the app then answers from its own guides).
  ///
  /// [context]: passages of the app's guides that match the question; the server's model answers
  /// from them first.
  Future<AssistantAnswer> ask(String question, String lang, {List<String> context = const <String>[]}) async {
    try {
      final res = await _dio.post<Object?>('/assistant/ask', data: <String, dynamic>{
        'question': question,
        'lang': lang,
        'context': <String>[for (final c in context.take(6)) c.length > 900 ? c.substring(0, 900) : c],
      },
          // The server reads web pages and runs a small model: give it time.
          options: Options(receiveTimeout: const Duration(seconds: 100)));
      final data = res.data;
      if (data is! Map) throw const ApiException(message: 'bad_response');
      final open = data['open'];
      final sources = data['sources'];
      return AssistantAnswer(
        answer: (data['answer'] as String?) ?? '',
        open: open is List ? open.whereType<String>().toList() : const <String>[],
        sources: <AssistantSource>[
          if (sources is List)
            for (final s in sources)
              if (s is Map && s['url'] is String && (s['url'] as String).startsWith('http'))
                AssistantSource(title: (s['title'] as String?) ?? (s['url'] as String), url: s['url'] as String),
        ],
      );
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }
}

final assistantRepositoryProvider =
    Provider<AssistantRepository>((ref) => AssistantRepository(ref.watch(dioProvider)));
