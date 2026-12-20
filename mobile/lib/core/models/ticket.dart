import 'json.dart';

/// `TicketStatus` (backend/openapi.json): `valid` | `revoked`.
enum TicketStatus {
  valid,
  revoked,
  unknown;

  static TicketStatus parse(String? raw) => switch (raw) {
        'valid' => TicketStatus.valid,
        'revoked' => TicketStatus.revoked,
        _ => TicketStatus.unknown,
      };
}

/// `TicketOut`. One ticket per seat; the QR payload carries an Ed25519
/// signature that staff devices verify offline with NAFAR's public key.
class Ticket {
  const Ticket({
    required this.id,
    required this.applicationId,
    required this.seatIndex,
    required this.qrPayload,
    required this.status,
    required this.eventId,
    this.eventVenueId = '',
    this.backupCode,
    this.arrivalGate,
    this.arrivalFrom,
    this.arrivalUntil,
  });

  factory Ticket.fromJson(Json j) => Ticket(
        id: jString(j, 'id'),
        applicationId: jString(j, 'application_id'),
        eventId: jString(j, 'event_id'),
        eventVenueId: jString(j, 'event_venue_id'),
        seatIndex: jInt(j, 'seat_index'),
        status: TicketStatus.parse(jStringOrNull(j, 'status')),
        qrPayload: jString(j, 'qr_payload'),
        backupCode: jStringOrNull(j, 'backup_code'),
        arrivalGate: jStringOrNull(j, 'arrival_gate'),
        arrivalFrom: jDate(j, 'arrival_from'),
        arrivalUntil: jDate(j, 'arrival_until'),
      );

  /// Arrival wave: come to this gate in this time slot (null: at the opening).
  final String? arrivalGate;
  final DateTime? arrivalFrom;
  final DateTime? arrivalUntil;

  final String id;
  final String applicationId;
  final String eventId;
  final String eventVenueId;
  final int seatIndex;
  final TicketStatus status;
  final String qrPayload;

  /// 8-character code sent by SMS (`XXXX-XXXX`), shared by the whole party:
  /// staff type it when there is no phone to show (one entry per person).
  final String? backupCode;

  Json toJson() => <String, dynamic>{
        'id': id,
        'application_id': applicationId,
        'event_id': eventId,
        'event_venue_id': eventVenueId,
        'seat_index': seatIndex,
        'status': status == TicketStatus.unknown ? null : status.name,
        'qr_payload': qrPayload,
        if (arrivalGate != null) 'arrival_gate': arrivalGate,
        if (arrivalFrom != null) 'arrival_from': arrivalFrom!.toUtc().toIso8601String(),
        if (arrivalUntil != null) 'arrival_until': arrivalUntil!.toUtc().toIso8601String(),
        if (backupCode != null) 'backup_code': backupCode,
      };
}
