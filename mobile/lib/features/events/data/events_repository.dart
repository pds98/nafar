import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_exception.dart';
import '../../../core/models/application.dart';
import '../../../core/models/event.dart';
import '../../../core/models/json.dart';
import '../../../core/models/tonight.dart';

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

  /// Door status and fill of every venue tonight (public aggregates).
  Future<Tonight> tonight(String id) async {
    try {
      final res = await _dio.get<Object?>('/events/${Uri.encodeComponent(id)}/tonight');
      return Tonight.fromJson(asJson(res.data));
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

  /// Approved venues around a point, nearest first (`POST /venues/nearby`).
  ///
  /// Coordinates are rounded to 2 decimals (about 1 km) before leaving the
  /// phone, and travel in the body so they never appear in a URL or log.
  Future<List<NearbyVenue>> nearbyVenues(
    double lat,
    double lon, {
    double radiusKm = 25,
  }) async {
    double round2(double v) => (v * 100).roundToDouble() / 100;
    try {
      final res = await _dio.post<Object?>(
        '/venues/nearby',
        data: <String, dynamic>{
          'lat': round2(lat),
          'lon': round2(lon),
          'radius_km': radiusKm,
        },
      );
      return asJsonList(res.data).map(NearbyVenue.fromJson).toList();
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

/// Refreshed every 30 s while the screen is open.
final tonightProvider = StreamProvider.autoDispose.family<Tonight, String>((ref, id) async* {
  final repo = ref.watch(eventsRepositoryProvider);
  while (true) {
    yield await repo.tonight(id);
    await Future<void>.delayed(const Duration(seconds: 30));
  }
});
