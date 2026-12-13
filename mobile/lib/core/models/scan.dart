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
/// Exactly one of [qrPayload] or [code] (the 8-character SMS backup code).
class ScanRequest {
  const ScanRequest({
    required this.scanId,
    required this.direction,
    required this.deviceId,
    this.qrPayload,
    this.code,
    this.scannedAt,
    this.localResult,
  }) : assert((qrPayload == null) != (code == null));

  factory ScanRequest.fromJson(Json j) => ScanRequest(
        scanId: jString(j, 'scan_id'),
        qrPayload: jStringOrNull(j, 'qr_payload'),
        code: jStringOrNull(j, 'code'),
        direction: jStringOrNull(j, 'direction') == 'out'
            ? ScanDirection.exit
            : ScanDirection.entry,
        deviceId: jString(j, 'device_id'),
        scannedAt: jDate(j, 'scanned_at'),
        localResult: jStringOrNull(j, 'local_result'),
      );

  final String scanId;
  final String? qrPayload;
  final String? code;
  final ScanDirection direction;
  final String deviceId;

  /// Device time of the scan (sent for offline batches).
  final DateTime? scannedAt;

  /// What the gate decided offline (`accepted`, `rejected_…`): a scan the
  /// device accepted but the server refuses is flagged for a supervisor.
  final String? localResult;

  Json toJson() => <String, dynamic>{
        'scan_id': scanId,
        if (qrPayload != null) 'qr_payload': qrPayload,
        if (code != null) 'code': code,
        'direction': direction.apiValue,
        'device_id': deviceId,
        if (scannedAt != null)
          'scanned_at': scannedAt!.toUtc().toIso8601String(),
        if (localResult != null) 'local_result': localResult,
      };
}

/// `ScanOut`.
class ScanOutcome {
  const ScanOutcome({
    required this.scanId,
    required this.result,
    this.ticketId,
    this.replayed = false,
    this.flagged = false,
  });

  factory ScanOutcome.fromJson(Json j) => ScanOutcome(
        scanId: jString(j, 'scan_id'),
        result: ScanResult.parse(jStringOrNull(j, 'result')),
        ticketId: jStringOrNull(j, 'ticket_id'),
        replayed: jBool(j, 'replayed'),
        flagged: jBool(j, 'flagged'),
      );

  final String scanId;
  final ScanResult result;
  final String? ticketId;
  final bool replayed;

  /// Accepted at the gate offline but refused by the server (e.g. the same
  /// ticket admitted at two gates): a supervisor must check it.
  final bool flagged;
}

/// `ManifestOut`: the staff list for offline gates. [payload] is verified
/// as-is against [signature] (Ed25519) before use.
class SignedManifest {
  const SignedManifest({
    required this.keyId,
    required this.payload,
    required this.signature,
  });

  factory SignedManifest.fromJson(Json j) => SignedManifest(
        keyId: jString(j, 'key_id'),
        payload: jString(j, 'payload'),
        signature: jString(j, 'signature'),
      );

  final String keyId;
  final String payload;
  final String signature;

  Json toJson() => <String, dynamic>{
        'key_id': keyId,
        'payload': payload,
        'signature': signature,
      };
}

/// `SigningKeyOut`: NAFAR's public ticket key.
class SigningKey {
  const SigningKey({required this.keyId, required this.publicKey});

  factory SigningKey.fromJson(Json j) => SigningKey(
        keyId: jString(j, 'key_id'),
        publicKey: jString(j, 'public_key'),
      );

  final String keyId;
  final String publicKey;

  Json toJson() => <String, dynamic>{'key_id': keyId, 'public_key': publicKey};
}

/// `GateOut`: an entrance this staff member may control.
class Gate {
  const Gate({
    required this.eventVenueId,
    required this.eventTitle,
    required this.venueName,
    required this.city,
    this.startsAt,
  });

  factory Gate.fromJson(Json j) => Gate(
        eventVenueId: jString(j, 'event_venue_id'),
        eventTitle: jString(j, 'event_title'),
        venueName: jString(j, 'venue_name'),
        city: jString(j, 'city'),
        startsAt: jDate(j, 'starts_at'),
      );

  final String eventVenueId;
  final String eventTitle;
  final String venueName;
  final String city;
  final DateTime? startsAt;

  Json toJson() => <String, dynamic>{
        'event_venue_id': eventVenueId,
        'event_title': eventTitle,
        'venue_name': venueName,
        'city': city,
        if (startsAt != null) 'starts_at': startsAt!.toUtc().toIso8601String(),
      };
}
