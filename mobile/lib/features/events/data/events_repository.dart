import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_exception.dart';
import '../../../core/models/application.dart';
import '../../../core/models/event.dart';
import '../../../core/models/json.dart';

class EventsRepository {
  EventsRepository(this._dio);

  final Dio _dio;

  Future<List<NafarEvent>> list() async {
    try {
      final res = await _dio.get<Object?>('/events');
      final events = asJsonList(res.data).map(NafarEvent.fromJson).toList()
        ..sort((a, b) {
          final da = a.startsAt, db = b.startsAt;
          if (da == null || db == null) return 0;
          return da.compareTo(db);
        });
      return events;
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<NafarEvent> get(String id) async {
    try {
      final res = await _dio.get<Object?>('/events/${Uri.encodeComponent(id)}');
      return NafarEvent.fromJson(asJson(res.data));
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }

  /// `POST /events/{id}/applications` with an `Idempotency-Key`.
  ///
  /// Pass the SAME [idempotencyKey] when retrying the same user intent.
  Future<Application> apply(
    String eventId,
    ApplicationRequest request, {
    required String idempotencyKey,
  }) async {
    try {
      final res = await _dio.post<Object?>(
        '/events/${Uri.encodeComponent(eventId)}/applications',
        data: request.toJson(),
        options: idempotentOptions(idempotencyKey),
      );
      return Application.fromJson(asJson(res.data));
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }
}

final eventsRepositoryProvider = Provider<EventsRepository>(
  (ref) => EventsRepository(ref.watch(dioProvider)),
);

final eventsListProvider = FutureProvider.autoDispose<List<NafarEvent>>(
  (ref) => ref.watch(eventsRepositoryProvider).list(),
);

final eventDetailProvider =
    FutureProvider.autoDispose.family<NafarEvent, String>(
  (ref, id) => ref.watch(eventsRepositoryProvider).get(id),
);
