import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_exception.dart';
import '../../../core/models/json.dart';
import '../../../core/models/notifications.dart';

class NotificationsRepository {
  NotificationsRepository(this._dio);

  final Dio _dio;

  Future<T> _call<T>(Future<T> Function() f) async {
    try {
      return await f();
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<NotificationPage> page() => _call(() async {
        final res = await _dio.get<Object?>('/notifications');
        return NotificationPage.fromJson(asJson(res.data));
      });

  Future<void> markAllRead() => _call(() => _dio.post<Object?>('/notifications/read', data: <String, dynamic>{}));

  Future<NotificationPrefs> prefs() => _call(() async {
        final res = await _dio.get<Object?>('/notifications/prefs');
        return NotificationPrefs.fromJson(asJson(res.data));
      });

  Future<NotificationPrefs> savePrefs(NotificationPrefs p) => _call(() async {
        final res = await _dio.put<Object?>('/notifications/prefs', data: p.toJson());
        return NotificationPrefs.fromJson(asJson(res.data));
      });

  /// Ids of the recitals and events I asked to be reminded of ("recital:<id>", "event:<id>").
  Future<Set<String>> reminders() => _call(() async {
        final res = await _dio.get<Object?>('/reminders');
        return asJsonList(res.data).map((j) => '${jString(j, 'target_kind')}:${jString(j, 'target_id')}').toSet();
      });

  Future<void> setReminder(String kind, String id, {required bool on}) => _call(() => on
      ? _dio.put<Object?>('/reminders/$kind/${Uri.encodeComponent(id)}')
      : _dio.delete<Object?>('/reminders/$kind/${Uri.encodeComponent(id)}'));
}

final notificationsRepositoryProvider =
    Provider<NotificationsRepository>((ref) => NotificationsRepository(ref.watch(dioProvider)));

/// The bell, checked again every minute while something shows it.
final notificationsProvider = FutureProvider.autoDispose<NotificationPage>((ref) async {
  final again = Timer(const Duration(minutes: 1), ref.invalidateSelf);
  ref.onDispose(again.cancel);
  try {
    return await ref.watch(notificationsRepositoryProvider).page();
  } on Object {
    return NotificationPage.empty;
  }
});

/// My reminders, as "recital:<id>" / "event:<id>"; toggled optimistically.
class RemindersController extends StateNotifier<Set<String>> {
  RemindersController(this._repo) : super(const <String>{}) {
    unawaited(_load());
  }

  final NotificationsRepository _repo;

  Future<void> _load() async {
    try {
      final r = await _repo.reminders();
      if (mounted) state = r;
    } on Object {
      // no reminders shown; the buttons still work
    }
  }

  bool has(String kind, String id) => state.contains('$kind:$id');

  Future<void> toggle(String kind, String id) async {
    final key = '$kind:$id';
    final on = !state.contains(key);
    state = on ? <String>{...state, key} : (<String>{...state}..remove(key));
    try {
      await _repo.setReminder(kind, id, on: on);
    } on Object {
      if (mounted) state = on ? (<String>{...state}..remove(key)) : <String>{...state, key};
      rethrow;
    }
  }
}

final remindersProvider = StateNotifierProvider<RemindersController, Set<String>>(
    (ref) => RemindersController(ref.watch(notificationsRepositoryProvider)));
