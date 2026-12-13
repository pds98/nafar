import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_exception.dart';
import '../../../core/auth/token_storage.dart';
import '../../../core/models/json.dart';
import '../../../core/models/ticket.dart';

/// Result of a tickets load: either fresh from the network or from the
/// offline cache (when the network is unavailable).
class TicketsSnapshot {
  const TicketsSnapshot({
    required this.tickets,
    required this.fromCache,
    required this.savedAt,
  });

  final List<Ticket> tickets;
  final bool fromCache;
  final DateTime? savedAt;
}

class TicketsRepository {
  TicketsRepository(this._dio, this._store);

  final Dio _dio;
  final SecureStore _store;

  /// Network first; on network failure, fall back to the last cached list.
  Future<TicketsSnapshot> load() async {
    try {
      final res = await _dio.get<Object?>('/me/tickets');
      final tickets = asJsonList(res.data).map(Ticket.fromJson).toList();
      final now = DateTime.now();
      await _saveCache(tickets, now);
      return TicketsSnapshot(tickets: tickets, fromCache: false, savedAt: now);
    } on DioException catch (e) {
      final err = ApiException.from(e);
      if (err.isNetworkError) {
        final cached = await readCache();
        if (cached != null) return cached;
      }
      throw err;
    }
  }

  Future<void> _saveCache(List<Ticket> tickets, DateTime savedAt) async {
    final payload = jsonEncode(<String, dynamic>{
      'saved_at': savedAt.toUtc().toIso8601String(),
      'tickets': tickets.map((t) => t.toJson()).toList(),
    });
    try {
      final owner = await _store.currentSubject();
      if (owner == null) return;
      await _store.write(SecureStore.ticketsOwnerKey, owner);
      await _store.write(SecureStore.ticketsCacheKey, payload);
    } on Exception {
      // Caching is best effort.
    }
  }

  Future<TicketsSnapshot?> readCache() async {
    try {
      final owner = await _store.read(SecureStore.ticketsOwnerKey);
      final current = await _store.currentSubject();
      if (owner == null || current == null || owner != current) return null;
      final raw = await _store.read(SecureStore.ticketsCacheKey);
      if (raw == null) return null;
      final j = asJson(jsonDecode(raw));
      return TicketsSnapshot(
        tickets: jList(j, 'tickets').map(Ticket.fromJson).toList(),
        fromCache: true,
        savedAt: jDate(j, 'saved_at'),
      );
    } on Exception {
      return null;
    }
  }
}

final ticketsRepositoryProvider = Provider<TicketsRepository>(
  (ref) =>
      TicketsRepository(ref.watch(dioProvider), ref.watch(secureStoreProvider)),
);

final ticketsProvider = FutureProvider.autoDispose<TicketsSnapshot>(
  (ref) => ref.watch(ticketsRepositoryProvider).load(),
);
