import 'json.dart';

class TourTalent {
  const TourTalent({required this.userId, required this.displayName, required this.region});

  factory TourTalent.fromJson(Json j) => TourTalent(
        userId: jString(j, 'user_id'),
        displayName: jString(j, 'display_name'),
        region: jString(j, 'region'),
      );

  final String userId;
  final String displayName;
  final String region;
}

class TourStop {
  const TourStop({
    required this.id,
    required this.position,
    required this.city,
    required this.region,
    required this.country,
    required this.latitude,
    required this.longitude,
    required this.summary,
    required this.talentsFound,
    required this.talents,
    this.visitedOn,
    this.eventId,
  });

  factory TourStop.fromJson(Json j) => TourStop(
        id: jString(j, 'id'),
        position: jInt(j, 'position'),
        city: jString(j, 'city'),
        region: jString(j, 'region'),
        country: jString(j, 'country', 'SN'),
        latitude: (j['latitude'] as num?)?.toDouble() ?? 0,
        longitude: (j['longitude'] as num?)?.toDouble() ?? 0,
        visitedOn: jDate(j, 'visited_on'),
        summary: jString(j, 'summary'),
        talentsFound: jInt(j, 'talents_found'),
        talents: jList(j, 'talents').map(TourTalent.fromJson).toList(),
        eventId: jStringOrNull(j, 'event_id'),
      );

  final String id;
  final int position;
  final String city;
  final String region;
  final String country;
  final double latitude;
  final double longitude;
  final DateTime? visitedOn;
  final String summary;

  /// Every voice heard there, children included; only verified adult talents are named.
  final int talentsFound;
  final List<TourTalent> talents;
  final String? eventId;

  bool get done => visitedOn != null && !visitedOn!.isAfter(DateTime.now());
}

class Tour {
  const Tour({required this.id, required this.title, required this.description, required this.stops});

  factory Tour.fromJson(Json j) => Tour(
        id: jString(j, 'id'),
        title: jString(j, 'title'),
        description: jString(j, 'description'),
        stops: jList(j, 'stops').map(TourStop.fromJson).toList()..sort((a, b) => a.position.compareTo(b.position)),
      );

  final String id;
  final String title;
  final String description;
  final List<TourStop> stops;

  int get voices => stops.fold(0, (n, s) => n + s.talentsFound);
}
