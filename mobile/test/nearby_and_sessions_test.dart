import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nafar/core/models/event.dart';
import 'package:nafar/features/discover/presentation/nearby_centres.dart';
import 'package:nafar/features/events/data/events_repository.dart';

import 'helpers.dart';

class _FakeEventsRepository extends EventsRepository {
  _FakeEventsRepository() : super(Dio());

  final List<(double, double)> asked = <(double, double)>[];

  @override
  Future<List<NearbyVenue>> nearbyVenues(
    double lat,
    double lon, {
    double radiusKm = 25,
  }) async {
    asked.add((lat, lon));
    if (lat > 40) return <NearbyVenue>[]; // Montréal: no centre yet
    return <NearbyVenue>[
      NearbyVenue.fromJson(<String, dynamic>{
        'id': 'v1',
        'name': 'Centre fictif de Pikine',
        'kind': 'community_center',
        'city': 'Pikine',
        'region': 'Dakar',
        'max_capacity': 300,
        'status': 'approved',
        'distance_km': 8.64,
      }),
    ];
  }
}

void main() {
  test('event sessions are parsed and matched to their venues', () {
    final e = NafarEvent.fromJson(<String, dynamic>{
      'id': 'e1',
      'title': 'Deux soirées (démo)',
      'starts_at': '2027-04-02T20:00:00Z',
      'status': 'registration_open',
      'sessions': <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 's1',
          'label': 'Vendredi soir',
          'starts_at': '2027-04-02T20:00:00Z',
          'ends_at': null,
        },
      ],
      'venues': <Map<String, dynamic>>[
        for (final sid in <String?>['s1', null])
          <String, dynamic>{
            'event_venue_id': 'ev-$sid',
            'session_id': sid,
            'venue': <String, dynamic>{
              'id': 'v1',
              'name': 'Lieu fictif',
              'kind': 'arena',
              'city': 'Dakar',
              'region': 'Dakar',
            },
            'approved_capacity': 10,
            'capacity_status': 'approved',
            'held_seats': 0,
            'categories': <Object>[],
          },
      ],
    });
    expect(e.sessions.single.label, 'Vendredi soir');
    expect(e.sessionOf(e.venues[0])!.id, 's1');
    expect(e.sessionOf(e.venues[1]), isNull);
  });

  testWidgets('centres near a chosen city, with distance; none abroad', (
    tester,
  ) async {
    final repo = _FakeEventsRepository();
    await tester.pumpWidget(
      testApp(
        const Scaffold(body: SingleChildScrollView(child: NearbyCentres())),
        overrides: [eventsRepositoryProvider.overrideWithValue(repo)],
      ),
    );
    expect(find.text('Centres près de moi'), findsOneWidget);

    await tester.tap(find.byKey(const Key('nearby-Dakar')));
    await tester.pumpAndSettle();
    expect(repo.asked.last, (14.69, -17.45));
    expect(find.text('Centre fictif de Pikine'), findsOneWidget);
    expect(find.text('8.6 km'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('nearby-Montréal')));
    await tester.tap(find.byKey(const Key('nearby-Montréal')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Montréal pour le moment'), findsOneWidget);
  });
}
