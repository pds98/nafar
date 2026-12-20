import 'json.dart';

/// The night of an event, for everyone and without personal data: is there room, should I
/// come, where else can I watch.
class TonightVenue {
  const TonightVenue({
    required this.eventVenueId,
    required this.name,
    required this.city,
    required this.screening,
    required this.door,
    required this.soldOut,
    required this.fillPercent,
    required this.message,
    this.latitude,
    this.longitude,
  });

  factory TonightVenue.fromJson(Json j) => TonightVenue(
        eventVenueId: jString(j, 'event_venue_id'),
        name: jString(j, 'name'),
        city: jString(j, 'city'),
        screening: j['screening'] == true,
        door: jString(j, 'door', 'open'),
        soldOut: j['sold_out'] == true,
        fillPercent: jInt(j, 'fill_percent'),
        message: jString(j, 'message'),
        latitude: (j['latitude'] as num?)?.toDouble(),
        longitude: (j['longitude'] as num?)?.toDouble(),
      );

  final String eventVenueId;
  final String name;
  final String city;

  /// Partner centre with a giant screen.
  final bool screening;

  /// open, filling, full or closed.
  final String door;

  /// Every seat is taken: without a ticket, do not come.
  final bool soldOut;
  final int fillPercent;
  final String message;
  final double? latitude;
  final double? longitude;
}

class Tonight {
  const Tonight({
    required this.eventId,
    required this.venues,
    required this.remoteEnabled,
    required this.liveOnAir,
    this.liveSessionId,
  });

  factory Tonight.fromJson(Json j) => Tonight(
        eventId: jString(j, 'event_id'),
        venues: jList(j, 'venues').map(TonightVenue.fromJson).toList(),
        remoteEnabled: j['remote_enabled'] == true,
        liveSessionId: jStringOrNull(j, 'live_session_id'),
        liveOnAir: j['live_on_air'] == true,
      );

  final String eventId;
  final List<TonightVenue> venues;
  final bool remoteEnabled;
  final String? liveSessionId;
  final bool liveOnAir;

  List<TonightVenue> get main => venues.where((v) => !v.screening).toList();
  List<TonightVenue> get screens => venues.where((v) => v.screening).toList();
}
