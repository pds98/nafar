import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nafar/core/widgets/simulated_badge.dart';
import 'package:nafar/features/live/presentation/live_screen.dart';

import 'helpers.dart';

void main() {
  testWidgets('live screen is clearly labelled as a simulation', (
    tester,
  ) async {
    await tester.pumpWidget(testApp(const LiveScreen(eventId: 'evt-demo')));
    await tester.pumpAndSettle();

    expect(find.text('SIMULATION — streaming non connecté'), findsOneWidget);
    expect(find.byType(SimulatedBadge), findsOneWidget);
    expect(find.text('Simulé'), findsOneWidget);
  });

  testWidgets('audio-only toggle switches the stage mode', (tester) async {
    await tester.pumpWidget(testApp(const LiveScreen()));
    await tester.pumpAndSettle();

    // Audio-only is the low-bandwidth default.
    expect(find.byIcon(Icons.graphic_eq), findsOneWidget);
    await tester.tap(find.byKey(const Key('audio-only-toggle')));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.videocam_off_outlined), findsOneWidget);
  });

  testWidgets('live screen is distraction-free: no comment input', (
    tester,
  ) async {
    await tester.pumpWidget(testApp(const LiveScreen()));
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsNothing);
    expect(find.byIcon(Icons.favorite), findsNothing);
    expect(find.byIcon(Icons.thumb_up), findsNothing);
  });
}
