import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nafar/core/models/ticket.dart';
import 'package:nafar/core/models/tonight.dart';
import 'package:nafar/features/events/data/events_repository.dart';
import 'package:nafar/features/events/presentation/tonight_panel.dart';
import 'package:nafar/features/tickets/presentation/ticket_detail_screen.dart';

import 'helpers.dart';

Tonight _tonight({required bool soldOut, String door = 'open', bool onAir = false}) => Tonight.fromJson(<String, dynamic>{
      'event_id': 'ev1',
      'remote_enabled': true,
      'live_on_air': onAir,
      'live_session_id': onAir ? 'ls1' : null,
      'venues': <Map<String, dynamic>>[
        <String, dynamic>{
          'event_venue_id': 'main',
          'name': 'Arène (démo)',
          'city': 'Diamniadio',
          'screening': false,
          'door': door,
          'sold_out': soldOut,
          'fill_percent': soldOut ? 100 : 40,
          'message': soldOut ? 'Toutes les places sont prises.' : '',
        },
        <String, dynamic>{
          'event_venue_id': 'screen1',
          'name': 'Centre culturel (démo)',
          'city': 'Thiès',
          'screening': true,
          'door': 'open',
          'sold_out': false,
          'fill_percent': 20,
          'message': '',
        },
      ],
    });

Widget _panel(Tonight t) => testApp(
      const SingleChildScrollView(child: TonightPanel(eventId: 'ev1')),
      overrides: [tonightProvider('ev1').overrideWith((ref) => Stream<Tonight>.value(t))],
    );

void main() {
  testWidgets('sold out night says do not come and points to screens', (tester) async {
    await tester.pumpWidget(_panel(_tonight(soldOut: true, door: 'full', onAir: true)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tonight-panel')), findsOneWidget);
    expect(find.byKey(const Key('tonight-do-not-come')), findsOneWidget);
    expect(find.byKey(const Key('tonight-venue-main')), findsOneWidget);
    expect(find.byKey(const Key('tonight-venue-screen1')), findsOneWidget);
    expect(find.byKey(const Key('tonight-watch-here')), findsOneWidget);
    expect(find.text('Toutes les places sont prises.'), findsOneWidget);
  });

  testWidgets('open night shows the gauge without the warning', (tester) async {
    await tester.pumpWidget(_panel(_tonight(soldOut: false)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('tonight-panel')), findsOneWidget);
    expect(find.byKey(const Key('tonight-do-not-come')), findsNothing);
    expect(find.byKey(const Key('tonight-venue-main')), findsOneWidget);
  });

  testWidgets('ticket shows its arrival wave', (tester) async {
    final ticket = Ticket.fromJson(<String, dynamic>{
      'id': 't1',
      'application_id': 'a1',
      'event_id': 'ev1',
      'event_venue_id': 'main',
      'seat_index': 3,
      'status': 'valid',
      'qr_payload': 'NAFAR-TEST',
      'arrival_gate': 'B',
      'arrival_from': DateTime.utc(2027, 1, 10, 16).toIso8601String(),
      'arrival_until': DateTime.utc(2027, 1, 10, 16, 30).toIso8601String(),
    });
    await tester.pumpWidget(testApp(Scaffold(body: TicketQrView(ticket: ticket))));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ticket-arrival')), findsOneWidget);
    expect(find.textContaining('B'), findsWidgets);
  });
}
