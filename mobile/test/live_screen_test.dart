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
    // The toggle sits below the fold of the 800x600 test surface in a lazy ListView.
    final scrollable = find.byType(Scrollable).first;
    final toggle = find.byKey(const Key('audio-only-toggle'));
    await tester.scrollUntilVisible(toggle, 200, scrollable: scrollable);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byIcon(Icons.videocam_off_outlined),
      -200,
      scrollable: scrollable,
    );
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
