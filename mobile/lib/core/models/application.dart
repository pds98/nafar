import 'json.dart';

/// `ApplicationMode` (backend/openapi.json).
enum ParticipationMode {
  physical,
  remote;

  String get apiValue => name; // "physical" | "remote"

  static ParticipationMode parse(String? raw) =>
      raw == 'remote' ? ParticipationMode.remote : ParticipationMode.physical;
}

/// `ApplicationStatus`.
enum ApplicationStatus {
  applied,
  selected,
  waitlisted,
  confirmed,
  declined,
  expired,
  cancelled,
  unknown;

  static ApplicationStatus parse(String? raw) => switch (raw) {
        'applied' => ApplicationStatus.applied,
        'selected' => ApplicationStatus.selected,
        'waitlisted' => ApplicationStatus.waitlisted,
        'confirmed' => ApplicationStatus.confirmed,
        'declined' => ApplicationStatus.declined,
        'expired' => ApplicationStatus.expired,
        'cancelled' => ApplicationStatus.cancelled,
        _ => ApplicationStatus.unknown,
      };
}

/// `ApplicationOut`.
class Application {
  const Application({
    required this.id,
    required this.eventId,
    required this.eventVenueId,
    required this.mode,
    required this.partySize,
    required this.status,
    this.userId = '',
    this.categoryCode,
    this.accessibilityNeeds,
    this.lotteryRank,
    this.waitlistPosition,
    this.confirmDeadline,
    this.createdAt,
  });

  factory Application.fromJson(Json j) => Application(
        id: jString(j, 'id'),
        eventId: jString(j, 'event_id'),
        userId: jString(j, 'user_id'),
        mode: ParticipationMode.parse(jStringOrNull(j, 'mode')),
        eventVenueId: jStringOrNull(j, 'event_venue_id'),
        categoryCode: jStringOrNull(j, 'category_code'),
        partySize: jInt(j, 'party_size', 1),
        accessibilityNeeds: jStringOrNull(j, 'accessibility_needs'),
        status: ApplicationStatus.parse(jStringOrNull(j, 'status')),
        lotteryRank: jIntOrNull(j, 'lottery_rank'),
        waitlistPosition: jIntOrNull(j, 'waitlist_position'),
        confirmDeadline: jDate(j, 'confirm_deadline'),
        createdAt: jDate(j, 'created_at'),
      );

  final String id;
  final String eventId;
  final String userId;
  final ParticipationMode mode;
  final String? eventVenueId;
  final String? categoryCode;
  final int partySize;
  final String? accessibilityNeeds;
  final ApplicationStatus status;

  /// Position in the published lottery walk (see the allocation audit).
  final int? lotteryRank;
  final int? waitlistPosition;
  final DateTime? confirmDeadline;
  final DateTime? createdAt;

  bool get canRespond =>
      status == ApplicationStatus.selected &&
      (confirmDeadline == null || confirmDeadline!.isAfter(DateTime.now()));
}

/// Body of `POST /events/{id}/applications` (`ApplicationIn`).
///
/// * remote: ONLY `{"mode": "remote"}` is sent.
/// * physical: `event_venue_id`, `party_size`, optional `category_code`
///   (defaults server-side to `"general"`) and `accessibility_needs`.
class ApplicationRequest {
  const ApplicationRequest({
    required this.mode,
    this.partySize = 1,
    this.eventVenueId,
    this.categoryCode,
    this.accessibilityNeeds,
  });

  final ParticipationMode mode;
  final int partySize;
  final String? eventVenueId;
  final String? categoryCode;
  final String? accessibilityNeeds;

  Json toJson() {
    if (mode == ParticipationMode.remote) {
      return <String, dynamic>{'mode': mode.apiValue};
    }
    final needs = accessibilityNeeds?.trim();
    return <String, dynamic>{
      'mode': mode.apiValue,
      if (eventVenueId != null) 'event_venue_id': eventVenueId,
      'party_size': partySize,
      if (categoryCode != null && categoryCode!.isNotEmpty)
        'category_code': categoryCode,
      if (needs != null && needs.isNotEmpty) 'accessibility_needs': needs,
    };
  }
}
