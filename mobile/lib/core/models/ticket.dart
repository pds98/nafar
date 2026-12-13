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

/// `TicketOut`. One ticket per seat; the QR payload is MAC-signed server-side
/// and verifiable offline by scanners (see `GET /event-venues/{id}/offline-manifest`).
class Ticket {
  const Ticket({
    required this.id,
    required this.applicationId,
    required this.seatIndex,
    required this.qrPayload,
    required this.status,
    required this.eventId,
    this.eventVenueId = '',
  });

  factory Ticket.fromJson(Json j) => Ticket(
        id: jString(j, 'id'),
        applicationId: jString(j, 'application_id'),
        eventId: jString(j, 'event_id'),
        eventVenueId: jString(j, 'event_venue_id'),
        seatIndex: jInt(j, 'seat_index'),
        status: TicketStatus.parse(jStringOrNull(j, 'status')),
        qrPayload: jString(j, 'qr_payload'),
      );

  final String id;
  final String applicationId;
  final String eventId;
  final String eventVenueId;
  final int seatIndex;
  final TicketStatus status;
  final String qrPayload;

  Json toJson() => <String, dynamic>{
        'id': id,
        'application_id': applicationId,
        'event_id': eventId,
        'event_venue_id': eventVenueId,
        'seat_index': seatIndex,
        'status': status == TicketStatus.unknown ? null : status.name,
        'qr_payload': qrPayload,
      };
}
