import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/api_exception.dart';
import '../../../core/models/json.dart';
import '../../../core/models/scan.dart';

/// Ticket scanning for event staff (no UI yet: the scanner screen needs a
/// camera plugin and will be added with the staff app).
///
/// * online: `POST /event-venues/{id}/scans` (one [ScanRequest]);
/// * offline: queue scans locally, then `POST /scans/batch`
///   `{event_venue_id, scans}` — `scan_id` makes retries idempotent.
class ScanRepository {
  ScanRepository(this._dio);

  final Dio _dio;

  Future<ScanOutcome> scan(String eventVenueId, ScanRequest scan) async {
    try {
      final res = await _dio.post<Object?>(
        '/event-venues/${Uri.encodeComponent(eventVenueId)}/scans',
        data: scan.toJson(),
      );
      return ScanOutcome.fromJson(asJson(res.data));
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<List<ScanOutcome>> batch(
    String eventVenueId,
    List<ScanRequest> scans,
  ) async {
    try {
      final res = await _dio.post<Object?>(
        '/scans/batch',
        data: <String, dynamic>{
          'event_venue_id': eventVenueId,
          'scans': scans.map((s) => s.toJson()).toList(),
        },
      );
      return asJsonList(res.data).map(ScanOutcome.fromJson).toList();
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<OfflineManifest> offlineManifest(String eventVenueId) async {
    try {
      final res = await _dio.get<Object?>(
        '/event-venues/${Uri.encodeComponent(eventVenueId)}/offline-manifest',
      );
      return OfflineManifest.fromJson(asJson(res.data));
    } on DioException catch (e) {
      throw ApiException.from(e);
    }
  }
}

final scanRepositoryProvider = Provider<ScanRepository>(
  (ref) => ScanRepository(ref.watch(dioProvider)),
);
