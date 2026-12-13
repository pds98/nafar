import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_exception.dart';
import '../../../core/models/json.dart';
import '../../../core/models/live.dart';

/// Main stage, playback tokens, heartbeats and NAFAR Light.
class LiveRepository {
  LiveRepository(this._dio);

  final Dio _dio;

  Future<T> _call<T>(Future<T> Function() f) async {
    try {
      return await f();
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }

  String _p(String id) => '/live-sessions/${Uri.encodeComponent(id)}';

  /// Sessions on air or scheduled (optionally for one event).
  Future<List<LiveSession>> sessions({String? eventId}) => _call(() async {
        final res = await _dio.get<Object?>(
          '/live-sessions',
          queryParameters: <String, dynamic>{
            if (eventId != null) 'event_id': eventId,
          },
        );
        return asJsonList(res.data).map(LiveSession.fromJson).toList();
      });

  Future<LiveSession> session(String id) => _call(() async {
        final res = await _dio.get<Object?>(_p(id));
        return LiveSession.fromJson(asJson(res.data));
      });

  Future<LiveState> state(String id) => _call(() async {
        final res = await _dio.get<Object?>('${_p(id)}/state');
        return LiveState.fromJson(asJson(res.data));
      });

  /// No account needed. Pass the previous token as [renew] to keep the same
  /// anonymous listener (counted once in the audience).
  Future<Playback> playback(String id, {String? renew}) => _call(() async {
        final res = await _dio.post<Object?>(
          '${_p(id)}/playback',
          data: <String, dynamic>{if (renew != null) 'renew': renew},
        );
        return Playback.fromJson(asJson(res.data));
      });

  Future<void> heartbeat(String id, String token) => _call(() async {
        await _dio.post<Object?>(
          '${_p(id)}/heartbeat',
          data: <String, dynamic>{'token': token},
        );
      });

  /// One silent light per person and per event (needs an account).
  Future<bool> light(String id) => _call(() async {
        final res = await _dio.post<Object?>('${_p(id)}/light');
        return asJson(res.data)['lit'] == true;
      });

  Future<bool> hasLit(String id) => _call(() async {
        final res = await _dio.get<Object?>('${_p(id)}/light');
        return asJson(res.data)['lit'] == true;
      });
}

final liveRepositoryProvider = Provider<LiveRepository>(
  (ref) => LiveRepository(ref.watch(dioProvider)),
);

final liveSessionsProvider =
    FutureProvider.autoDispose.family<List<LiveSession>, String?>(
  (ref, eventId) =>
      ref.watch(liveRepositoryProvider).sessions(eventId: eventId),
);
