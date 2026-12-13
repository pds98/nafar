import 'json.dart';

/// `EventStatus` (backend/openapi.json).
enum EventStatus {
  draft,
  registrationOpen,
  registrationClosed,
  allocated,
  postponed,
  cancelled,
  completed,
  unknown;

  static EventStatus parse(String? raw) => switch (raw) {
        'draft' => EventStatus.draft,
        'registration_open' => EventStatus.registrationOpen,
        'registration_closed' => EventStatus.registrationClosed,
        'allocated' => EventStatus.allocated,
        'postponed' => EventStatus.postponed,
        'cancelled' => EventStatus.cancelled,
        'completed' => EventStatus.completed,
        _ => EventStatus.unknown,
      };
}

/// `VenueStatus`: only `approved` venues are offered to the public.
enum VenueStatus {
  pending,
  approved,
  rejected,
  suspended,
  unknown;

  static VenueStatus parse(String? raw) => switch (raw) {
        'pending' => VenueStatus.pending,
        'approved' => VenueStatus.approved,
        'rejected' => VenueStatus.rejected,
        'suspended' => VenueStatus.suspended,
        _ => VenueStatus.unknown,
      };
}

/// `CapacityStatus`: capacity is proposed by the organizer and approved by
/// the venue manager. Applications are refused until it is `approved`.
enum CapacityStatus {
  proposed,
  approved,
  unknown;

  static CapacityStatus parse(String? raw) => switch (raw) {
        'proposed' => CapacityStatus.proposed,
        'approved' => CapacityStatus.approved,
        _ => CapacityStatus.unknown,
      };
}

/// `VenueOut`.
class Venue {
  const Venue({
    required this.id,
    required this.name,
    required this.kind,
    required this.city,
    required this.region,
    this.country = 'SN',
    this.latitude,
    this.longitude,
    this.maxCapacity = 0,
    this.accessibilityInfo,
    this.status = VenueStatus.approved,
  });

  factory Venue.fromJson(Json j) => Venue(
        id: jString(j, 'id'),
        name: jString(j, 'name'),
        kind: jString(j, 'kind'),
        city: jString(j, 'city'),
        region: jString(j, 'region'),
        country: jString(j, 'country', 'SN'),
        latitude: jDoubleOrNull(j, 'latitude'),
        longitude: jDoubleOrNull(j, 'longitude'),
        maxCapacity: jInt(j, 'max_capacity'),
        accessibilityInfo: jStringOrNull(j, 'accessibility_info'),
        status: VenueStatus.parse(jStringOrNull(j, 'status')),
      );

  final String id;
  final String name;

  /// `arena` | `community_center` | `mosque` | `school` | `other`.
  final String kind;
  final String city;
  final String region;
  final String country;
  final double? latitude;
  final double? longitude;
  final int maxCapacity;
  final String? accessibilityInfo;
  final VenueStatus status;

  /// Community broadcast centres ("centres de diffusion") vs the main site.
  bool get isCommunityCenter => kind == 'community_center';
}

/// `CategoryOut`.
class VenueCategory {
  const VenueCategory({
    required this.code,
    required this.name,
    required this.quotaSeats,
    required this.heldSeats,
    this.id = '',
    this.priority = 100,
  });

  factory VenueCategory.fromJson(Json j) => VenueCategory(
        id: jString(j, 'id'),
        code: jString(j, 'code'),
        name: jString(j, 'name'),
        quotaSeats: jInt(j, 'quota_seats'),
        heldSeats: jInt(j, 'held_seats'),
        priority: jInt(j, 'priority', 100),
      );

  final String id;
  final String code;
  final String name;
  final int quotaSeats;
  final int heldSeats;
  final int priority;
}

/// `EventSessionOut`: one dated occurrence of a multi-date event.
class EventSession {
  const EventSession({
    required this.id,
    required this.label,
    required this.startsAt,
    this.endsAt,
  });

  factory EventSession.fromJson(Json j) => EventSession(
        id: jString(j, 'id'),
        label: jString(j, 'label'),
        startsAt: jDate(j, 'starts_at'),
        endsAt: jDate(j, 'ends_at'),
      );

  final String id;
  final String label;
  final DateTime? startsAt;
  final DateTime? endsAt;
}

/// `NearbyVenueOut`: an approved venue with its distance from the point asked.
class NearbyVenue {
  const NearbyVenue({required this.venue, required this.distanceKm});

  factory NearbyVenue.fromJson(Json j) => NearbyVenue(
        venue: Venue.fromJson(j),
        distanceKm: jDoubleOrNull(j, 'distance_km') ?? 0,
      );

  final Venue venue;
  final double distanceKm;
}

/// `EventVenueOut`.
class EventVenue {
  const EventVenue({
    required this.eventVenueId,
    required this.venue,
    required this.approvedCapacity,
    required this.heldSeats,
    required this.categories,
    this.capacityStatus = CapacityStatus.approved,
    this.sessionId,
  });

  factory EventVenue.fromJson(Json j) => EventVenue(
        eventVenueId: jString(j, 'event_venue_id'),
        sessionId: jStringOrNull(j, 'session_id'),
        venue: Venue.fromJson(jMap(j, 'venue')),
        approvedCapacity: jInt(j, 'approved_capacity'),
        capacityStatus:
            CapacityStatus.parse(jStringOrNull(j, 'capacity_status')),
        heldSeats: jInt(j, 'held_seats'),
        categories: jList(j, 'categories').map(VenueCategory.fromJson).toList(),
      );

  final String eventVenueId;

  /// `null`: the venue follows the event's own schedule.
  final String? sessionId;
  final Venue venue;
  final int approvedCapacity;
  final CapacityStatus capacityStatus;
  final int heldSeats;
  final List<VenueCategory> categories;

  /// Seat requests are accepted only once the venue manager approved capacity.
  bool get acceptsApplications => capacityStatus == CapacityStatus.approved;
}

/// `EventOut`.
class NafarEvent {
  const NafarEvent({
    required this.id,
    required this.title,
    required this.description,
    required this.startsAt,
    required this.status,
    required this.registrationClosesAt,
    required this.confirmationWindowHours,
    required this.maxPartySize,
    required this.venues,
    this.endsAt,
    this.statusReason,
    this.remoteParticipationEnabled = true,
    this.sessions = const <EventSession>[],
  });

  factory NafarEvent.fromJson(Json j) {
    final desc = jStringOrNull(j, 'description');
    return NafarEvent(
      id: jString(j, 'id'),
      title: jString(j, 'title'),
      description: (desc == null || desc.trim().isEmpty) ? null : desc,
      startsAt: jDate(j, 'starts_at'),
      endsAt: jDate(j, 'ends_at'),
      status: EventStatus.parse(jStringOrNull(j, 'status')),
      statusReason: jStringOrNull(j, 'status_reason'),
      registrationClosesAt: jDate(j, 'registration_closes_at'),
      confirmationWindowHours: jInt(j, 'confirmation_window_hours', 48),
      maxPartySize: jInt(j, 'max_party_size', 6),
      remoteParticipationEnabled: jBool(
        j,
        'remote_participation_enabled',
        true,
      ),
      sessions: jList(j, 'sessions').map(EventSession.fromJson).toList(),
      venues: jList(j, 'venues').map(EventVenue.fromJson).toList(),
    );
  }

  final String id;
  final String title;
  final String? description;
  final DateTime? startsAt;
  final DateTime? endsAt;
  final EventStatus status;

  /// Public reason for a postponement / cancellation.
  final String? statusReason;
  final DateTime? registrationClosesAt;
  final int confirmationWindowHours;
  final int maxPartySize;
  final bool remoteParticipationEnabled;
  final List<EventSession> sessions;
  final List<EventVenue> venues;

  /// The session a venue belongs to, or `null` for the event's own schedule.
  EventSession? sessionOf(EventVenue v) {
    for (final s in sessions) {
      if (s.id == v.sessionId) return s;
    }
    return null;
  }

  bool get isRegistrationOpen => status == EventStatus.registrationOpen;

  /// Venues whose capacity has been approved (bookable).
  List<EventVenue> get bookableVenues =>
      venues.where((v) => v.acceptsApplications).toList();
}
