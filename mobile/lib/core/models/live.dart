import 'json.dart';

enum LiveStatus { scheduled, live, ended }

enum RelayStatus { planned, onAir, done }

LiveStatus _liveStatus(String s) => switch (s) {
      'live' => LiveStatus.live,
      'ended' => LiveStatus.ended,
      _ => LiveStatus.scheduled,
    };

RelayStatus _relayStatus(String s) => switch (s) {
      'on_air' => RelayStatus.onAir,
      'done' => RelayStatus.done,
      _ => RelayStatus.planned,
    };

/// NAFAR Relay: one city of the program (reciter approved by the committee).
class RelaySegment {
  const RelaySegment({
    required this.id,
    required this.position,
    required this.city,
    required this.country,
    required this.reciterName,
    required this.status,
  });

  factory RelaySegment.fromJson(Json j) => RelaySegment(
        id: jString(j, 'id'),
        position: jInt(j, 'position'),
        city: jString(j, 'city'),
        country: jString(j, 'country'),
        reciterName: jString(j, 'reciter_name'),
        status: _relayStatus(jString(j, 'status')),
      );

  final String id;
  final int position;
  final String city;
  final String country;
  final String reciterName;
  final RelayStatus status;
}

class LiveSession {
  const LiveSession({
    required this.id,
    required this.eventId,
    required this.title,
    required this.status,
    required this.scheduledAt,
    required this.recitationActive,
    this.relay = const <RelaySegment>[],
  });

  factory LiveSession.fromJson(Json j) => LiveSession(
        id: jString(j, 'id'),
        eventId: jString(j, 'event_id'),
        title: jString(j, 'title'),
        status: _liveStatus(jString(j, 'status')),
        scheduledAt: jDate(j, 'scheduled_at'),
        recitationActive: j['recitation_active'] == true,
        relay: jList(j, 'relay').map(RelaySegment.fromJson).toList(),
      );

  final String id;
  final String eventId;
  final String title;
  final LiveStatus status;
  final DateTime? scheduledAt;
  final bool recitationActive;
  final List<RelaySegment> relay;
}

/// What the screen shows, polled every few seconds. `audience` is null during
/// a recitation (counters hidden); public numbers are rounded down, and 0
/// means "fewer than ten".
class LiveState {
  const LiveState({
    required this.status,
    required this.recitationActive,
    this.onAir,
    this.next,
    this.lights,
    this.audience,
  });

  factory LiveState.fromJson(Json j) => LiveState(
        status: _liveStatus(jString(j, 'status')),
        recitationActive: j['recitation_active'] == true,
        onAir: j['on_air'] is Map
            ? RelaySegment.fromJson(asJson(j['on_air']))
            : null,
        next:
            j['next'] is Map ? RelaySegment.fromJson(asJson(j['next'])) : null,
        lights: jIntOrNull(j, 'lights'),
        audience: jIntOrNull(j, 'audience'),
      );

  final LiveStatus status;
  final bool recitationActive;
  final RelaySegment? onAir;
  final RelaySegment? next;
  final int? lights;
  final int? audience;
}

class Rendition {
  const Rendition({required this.name, required this.kbps, required this.url});

  factory Rendition.fromJson(Json j) => Rendition(
        name: jString(j, 'name'),
        kbps: jInt(j, 'kbps'),
        url: jString(j, 'url'),
      );

  final String name;
  final int kbps;
  final String url;
}

/// Short-lived signed access to the stream; renew before [expiresAt].
class Playback {
  const Playback({
    required this.token,
    required this.expiresAt,
    required this.renditions,
    required this.simulated,
    this.webrtcUrl,
  });

  factory Playback.fromJson(Json j) => Playback(
        token: jString(j, 'token'),
        expiresAt: jDate(j, 'expires_at') ?? DateTime.now(),
        renditions: jList(j, 'renditions').where((r) => r['kind'] != 'webrtc').map(Rendition.fromJson).toList(),
        simulated: j['simulated'] != false,
        webrtcUrl: jStringOrNull(j, 'webrtc_url'),
      );

  /// WHEP address when the host sends from their phone: play it with WebRTC.
  final String? webrtcUrl;

  final String token;
  final DateTime expiresAt;
  final List<Rendition> renditions;
  final bool simulated;

  Rendition rendition(int kbps) => renditions.firstWhere(
        (r) => r.kbps == kbps,
        orElse: () => renditions.first,
      );
}
