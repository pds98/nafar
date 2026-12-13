import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nafar/core/models/application.dart';
import 'package:nafar/features/my_applications/presentation/my_applications_screen.dart';

import 'helpers.dart';

Application _app(
  ApplicationStatus status, {
  int? position,
  DateTime? deadline,
}) =>
    Application(
      id: 'app-1',
      eventId: 'evt-1',
      eventVenueId: 'ev-1',
      mode: ParticipationMode.physical,
      partySize: 2,
      status: status,
      waitlistPosition: position,
      confirmDeadline: deadline,
    );

Widget _card(Application a) => testApp(
      Scaffold(
        body: SingleChildScrollView(
          child: ApplicationCard(
            application: a,
            eventTitle: 'Veillée de démonstration',
          ),
        ),
      ),
    );

void main() {
  testWidgets('selected application shows deadline and confirm/decline', (
    tester,
  ) async {
    final deadline = DateTime.now().add(const Duration(hours: 30));
    await tester.pumpWidget(
      _card(_app(ApplicationStatus.selected, deadline: deadline)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Sélectionné'), findsOneWidget);
    expect(find.text('Confirmer ma venue'), findsOneWidget);
    expect(find.text('Libérer ma place'), findsOneWidget);
    expect(find.textContaining('Confirmez avant le'), findsOneWidget);
    expect(find.textContaining('Temps restant'), findsOneWidget);

    // Dispose the tree so the card's periodic ticker is cancelled.
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('expired selection disables the buttons', (tester) async {
    final deadline = DateTime.now().subtract(const Duration(minutes: 5));
    await tester.pumpWidget(
      _card(_app(ApplicationStatus.selected, deadline: deadline)),
    );
    await tester.pumpAndSettle();

    final confirm = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Confirmer ma venue'),
    );
    expect(confirm.onPressed, isNull);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('waitlisted application shows its position', (tester) async {
    await tester.pumpWidget(
      _card(_app(ApplicationStatus.waitlisted, position: 7)),
    );
    await tester.pumpAndSettle();

    expect(find.text("Liste d'attente"), findsOneWidget);
    expect(find.text("Position sur la liste d'attente : 7"), findsOneWidget);
    expect(find.text('Confirmer ma venue'), findsNothing);
  });

  testWidgets('confirmed application shows confirmation info', (tester) async {
    await tester.pumpWidget(_card(_app(ApplicationStatus.confirmed)));
    await tester.pumpAndSettle();

    expect(find.text('Confirmé'), findsOneWidget);
    expect(find.textContaining('billet'), findsOneWidget);
  });
}
