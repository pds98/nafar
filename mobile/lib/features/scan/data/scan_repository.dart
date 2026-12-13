import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_exception.dart';
import '../../../core/models/json.dart';
import '../../../core/models/scan.dart';

/// Entrance control API for event staff.
///
/// The gate decides locally from the signed staff list (works offline) and
/// syncs its scans with `POST /scans/batch`: `scan_id` makes retries
/// idempotent, and the server is the source of truth.
class ScanRepository {
  ScanRepository(this._dio);

  final Dio _dio;

  Future<T> _call<T>(Future<T> Function() f) async {
    try {
      return await f();
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<List<Gate>> myGates() => _call(() async {
        final res = await _dio.get<Object?>('/me/gates');
        return asJsonList(res.data).map(Gate.fromJson).toList();
      });

  Future<SigningKey> signingKey() => _call(() async {
        final res = await _dio.get<Object?>('/tickets/signing-key');
        return SigningKey.fromJson(asJson(res.data));
      });

  Future<SignedManifest> offlineManifest(String eventVenueId) =>
      _call(() async {
        final res = await _dio.get<Object?>(
          '/event-venues/${Uri.encodeComponent(eventVenueId)}/offline-manifest',
        );
        return SignedManifest.fromJson(asJson(res.data));
      });

  Future<List<ScanOutcome>> batch(
    String eventVenueId,
    List<ScanRequest> scans,
  ) =>
      _call(() async {
        final res = await _dio.post<Object?>(
          '/scans/batch',
          data: <String, dynamic>{
            'event_venue_id': eventVenueId,
            'scans': scans.map((s) => s.toJson()).toList(),
          },
        );
        return asJsonList(res.data).map(ScanOutcome.fromJson).toList();
      });
}

final scanRepositoryProvider = Provider<ScanRepository>(
  (ref) => ScanRepository(ref.watch(dioProvider)),
);
