import 'json.dart';

/// `ScanDirection`.
enum ScanDirection {
  entry('in'),
  exit('out');

  const ScanDirection(this.apiValue);
  final String apiValue;
}

/// `ScanResult`.
enum ScanResult {
  accepted,
  rejectedInvalid,
  rejectedRevoked,
  rejectedWrongVenue,
  rejectedAlreadyInside,
  rejectedNotInside,
  unknown;

  static ScanResult parse(String? raw) => switch (raw) {
        'accepted' => ScanResult.accepted,
        'rejected_invalid' => ScanResult.rejectedInvalid,
        'rejected_revoked' => ScanResult.rejectedRevoked,
        'rejected_wrong_venue' => ScanResult.rejectedWrongVenue,
        'rejected_already_inside' => ScanResult.rejectedAlreadyInside,
        'rejected_not_inside' => ScanResult.rejectedNotInside,
        _ => ScanResult.unknown,
      };

  bool get isAccepted => this == ScanResult.accepted;
}

/// `ScanIn`. [scanId] is a client-generated UUID: re-sending the same scan
/// (e.g. an offline batch retried) is idempotent server-side (`replayed`).
class ScanRequest {
  const ScanRequest({
    required this.scanId,
    required this.qrPayload,
    required this.direction,
    required this.deviceId,
    this.scannedAt,
  });

  factory ScanRequest.fromJson(Json j) => ScanRequest(
        scanId: jString(j, 'scan_id'),
        qrPayload: jString(j, 'qr_payload'),
        direction: jStringOrNull(j, 'direction') == 'out'
            ? ScanDirection.exit
            : ScanDirection.entry,
        deviceId: jString(j, 'device_id'),
        scannedAt: jDate(j, 'scanned_at'),
      );

  final String scanId;
  final String qrPayload;
  final ScanDirection direction;
  final String deviceId;

  /// Device time of the scan (sent for offline batches).
  final DateTime? scannedAt;

  Json toJson() => <String, dynamic>{
        'scan_id': scanId,
        'qr_payload': qrPayload,
        'direction': direction.apiValue,
        'device_id': deviceId,
        if (scannedAt != null)
          'scanned_at': scannedAt!.toUtc().toIso8601String(),
      };
}

/// `ScanOut`.
class ScanOutcome {
  const ScanOutcome({
    required this.scanId,
    required this.result,
    this.ticketId,
    this.replayed = false,
  });

  factory ScanOutcome.fromJson(Json j) => ScanOutcome(
        scanId: jString(j, 'scan_id'),
        result: ScanResult.parse(jStringOrNull(j, 'result')),
        ticketId: jStringOrNull(j, 'ticket_id'),
        replayed: jBool(j, 'replayed'),
      );

  final String scanId;
  final ScanResult result;
  final String? ticketId;
  final bool replayed;
}

/// `ManifestOut` — per-ticket MACs used to validate QR codes offline.
class OfflineManifest {
  const OfflineManifest({
    required this.eventVenueId,
    required this.generatedAt,
    required this.macsByTicketId,
  });

  factory OfflineManifest.fromJson(Json j) => OfflineManifest(
        eventVenueId: jString(j, 'event_venue_id'),
        generatedAt: jDate(j, 'generated_at'),
        macsByTicketId: <String, String>{
          for (final t in jList(j, 'tickets'))
            jString(t, 'ticket_id'): jString(t, 'mac_sha256'),
        },
      );

  final String eventVenueId;
  final DateTime? generatedAt;
  final Map<String, String> macsByTicketId;
}
