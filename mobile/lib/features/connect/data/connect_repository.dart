import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_exception.dart';
import '../../../core/models/connect.dart';
import '../../../core/models/json.dart';
import '../../../core/models/live.dart';

/// Versions of the texts shown in the app (must match the server).
const connectRulesVersion = '2026-12-rules';
const connectConsentVersion = '2026-12-connect';

/// Nafar Connect: profile, rooms, posts, member-hosted lives and reports.
class ConnectRepository {
  ConnectRepository(this._dio);

  final Dio _dio;

  Future<T> _call<T>(Future<T> Function() f) async {
    try {
      return await f();
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }

  static String _room(String id) => '/connect/rooms/${Uri.encodeComponent(id)}';
  static String _live(String id) => '/connect/lives/${Uri.encodeComponent(id)}';
  static String _post(String id) => '/connect/posts/${Uri.encodeComponent(id)}';

  /// Null when the person has not joined the community yet.
  Future<ConnectProfile?> profile() => _call(() async {
        try {
          final res = await _dio.get<Object?>('/connect/profile');
          return ConnectProfile.fromJson(asJson(res.data));
        } on DioException catch (e) {
          if (e.response?.statusCode == 404) return null;
          rethrow;
        }
      });

  /// [adult]: "I am 18 or older"; the rules of [connectRulesVersion] are accepted.
  Future<ConnectProfile> join(
          {required String displayName,
          required String region,
          required bool adult}) =>
      _call(() async {
        final res =
            await _dio.put<Object?>('/connect/profile', data: <String, dynamic>{
          'display_name': displayName,
          'region': region,
          'adult': adult,
          'rules_version': connectRulesVersion,
        });
        return ConnectProfile.fromJson(asJson(res.data));
      });

  Future<List<Room>> myRooms() => _call(() async {
        final res = await _dio.get<Object?>('/connect/rooms/mine');
        return asJsonList(res.data).map(Room.fromJson).toList();
      });

  /// Public rooms, by name.
  Future<List<Room>> discover() => _call(() async {
        final res = await _dio.get<Object?>('/connect/rooms');
        return asJsonList(res.data).map(Room.fromJson).toList();
      });

  Future<Room> room(String id) => _call(() async {
        final res = await _dio.get<Object?>(_room(id));
        return Room.fromJson(asJson(res.data));
      });

  Future<Room> createRoom({
    required String kind,
    required String name,
    required String language,
    String description = '',
    bool isPrivate = false,
  }) =>
      _call(() async {
        final res =
            await _dio.post<Object?>('/connect/rooms', data: <String, dynamic>{
          'kind': kind,
          'name': name,
          'description': description,
          'language': language,
          'is_private': isPrivate,
        });
        return Room.fromJson(asJson(res.data));
      });

  Future<Room> joinRoom(String id) => _call(() async {
        final res = await _dio.post<Object?>('${_room(id)}/join');
        return Room.fromJson(asJson(res.data));
      });

  /// A private room (family) with the code a member shared.
  Future<Room> joinByCode(String code) => _call(() async {
        final res = await _dio.post<Object?>('/connect/join',
            data: <String, dynamic>{'invite_code': code});
        return Room.fromJson(asJson(res.data));
      });

  /// Invite members by name: each one is told in the app. Returns how many were told.
  Future<int> invitePeople(String roomId, List<String> userIds) => _call(() async {
        final res = await _dio.post<Object?>('/connect/rooms/${Uri.encodeComponent(roomId)}/invite',
            data: <String, dynamic>{'user_ids': userIds});
        return jInt(asJson(res.data), 'invited');
      });

  Future<void> leave(String id) => _call(() async {
        await _dio.post<Object?>('${_room(id)}/leave');
      });

  Future<List<Post>> posts(String roomId) => _call(() async {
        final res = await _dio.get<Object?>('${_room(roomId)}/posts');
        return asJsonList(res.data).map(Post.fromJson).toList();
      });

  Future<void> writePost(String roomId, String body) => _call(() async {
        await _dio.post<Object?>('${_room(roomId)}/posts',
            data: <String, dynamic>{'body': body});
      });

  Future<void> deletePost(String postId) => _call(() async {
        await _dio.delete<Object?>(_post(postId));
      });

  /// Room moderators only.
  Future<void> removePost(String postId) => _call(() async {
        await _dio.post<Object?>('${_post(postId)}/remove');
      });

  Future<void> likePost(String postId, {required bool like}) => _call(() async {
        if (like) {
          await _dio.post<Object?>('${_post(postId)}/like');
        } else {
          await _dio.delete<Object?>('${_post(postId)}/like');
        }
      });

  /// [targetType]: post, live or room. Moderators never see who reported.
  Future<void> report(String targetType, String targetId, String reason) =>
      _call(() async {
        await _dio.post<Object?>('/connect/reports', data: <String, dynamic>{
          'target_type': targetType,
          'target_id': targetId,
          'reason': reason,
        });
      });

  Future<List<RoomLive>> roomLives(String roomId) => _call(() async {
        final res = await _dio.get<Object?>('${_room(roomId)}/lives');
        return asJsonList(res.data).map(RoomLive.fromJson).toList();
      });

  /// On air first, then by time: never by audience.
  Future<List<RoomLive>> livesFeed() => _call(() async {
        final res = await _dio.get<Object?>('/connect/lives');
        return asJsonList(res.data).map(RoomLive.fromJson).toList();
      });

  Future<RoomLive> live(String id) => _call(() async {
        final res = await _dio.get<Object?>(_live(id));
        return RoomLive.fromJson(asJson(res.data));
      });

  /// [featuresMinor]: a child appears; the host is their parent or guardian
  /// and accepts the consent text of [connectConsentVersion].
  Future<RoomLive> planLive(String roomId,
          {required String title,
          required DateTime at,
          bool featuresMinor = false}) =>
      _call(() async {
        final res = await _dio
            .post<Object?>('${_room(roomId)}/lives', data: <String, dynamic>{
          'title': title,
          'scheduled_at': at.toUtc().toIso8601String(),
          'features_minor': featuresMinor,
          if (featuresMinor)
            'consent': <String, dynamic>{
              'accepted': true,
              'text_version': connectConsentVersion,
            },
        });
        return RoomLive.fromJson(asJson(res.data));
      });

  Future<RoomLive> startLive(String id) => _call(() async {
        final res = await _dio.post<Object?>('${_live(id)}/start');
        return RoomLive.fromJson(asJson(res.data));
      });

  Future<RoomLive> endLive(String id) => _call(() async {
        final res = await _dio.post<Object?>('${_live(id)}/end');
        return RoomLive.fromJson(asJson(res.data));
      });

  Future<RoomLive> setRecitation(String id, {required bool active}) =>
      _call(() async {
        final res = await _dio.put<Object?>('${_live(id)}/recitation',
            data: <String, dynamic>{'active': active});
        return RoomLive.fromJson(asJson(res.data));
      });

  Future<Playback> playback(String id, {String? renew}) => _call(() async {
        final res = await _dio.post<Object?>('${_live(id)}/playback',
            data: <String, dynamic>{if (renew != null) 'renew': renew});
        return Playback.fromJson(asJson(res.data));
      });

  Future<void> heartbeat(String id, String token) => _call(() async {
        await _dio.post<Object?>('${_live(id)}/heartbeat',
            data: <String, dynamic>{'token': token});
      });

  /// Silent: allowed during a recitation too.
  Future<void> light(String id) => _call(() async {
        await _dio.post<Object?>('${_live(id)}/light');
      });

  /// Refused during a recitation (409 recitation_in_progress).
  Future<void> likeLive(String id, {required bool like}) => _call(() async {
        if (like) {
          await _dio.post<Object?>('${_live(id)}/like');
        } else {
          await _dio.delete<Object?>('${_live(id)}/like');
        }
      });
}

final connectRepositoryProvider = Provider<ConnectRepository>(
  (ref) => ConnectRepository(ref.watch(dioProvider)),
);
