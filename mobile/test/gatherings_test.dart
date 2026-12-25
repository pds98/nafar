import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nafar/core/api/api_client.dart';
import 'package:nafar/features/learn/presentation/dhikr.dart';
import 'package:nafar/features/watch/presentation/contest.dart';

import 'helpers.dart';

void main() {
  testWidgets('only a downward pull counts once', (tester) async {
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (r, h) {
            h.resolve(Response<List<dynamic>>(requestOptions: r, data: <dynamic>[], statusCode: 200));
          },
        ),
      );
    await tester.pumpWidget(testApp(const DhikrScreen(), overrides: [dioProvider.overrideWithValue(dio)]));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Commencer seul'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Commencer'));
    await tester.pumpAndSettle();
    final beads = find.byKey(const Key('dhikr-beads'));
    await tester.ensureVisible(beads);
    await tester.tap(beads);
    await tester.drag(beads, const Offset(0, -120));
    await tester.drag(beads, const Offset(90, 0));
    await tester.pumpAndSettle();
    expect(find.text('0'), findsOneWidget);
    for (int i = 0; i < 2; i++) {
      await tester.drag(beads, const Offset(0, 120));
      await tester.pumpAndSettle();
    }
    expect(find.text('2'), findsOneWidget);
    await tester.ensureVisible(find.text("Gros plan · perles en bois"));
    await tester.tap(find.text("Gros plan · perles en bois"));
    await tester.pumpAndSettle();
    await tester.ensureVisible(beads);
    await tester.drag(beads, const Offset(0, -80));
    await tester.drag(beads, const Offset(0, 80));
    await tester.pumpAndSettle();
    expect(find.text("3"), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('winner appears on the live screen after a refresh', (tester) async {
    var announced = false;
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (r, h) {
            h.resolve(
              Response<Map<String, dynamic>>(
                requestOptions: r,
                statusCode: 200,
                data: <String, dynamic>{
                  'phase': announced ? 'winner' : 'voting',
                  'members': <String, dynamic>{'a': 'Awa', 'b': 'Moussa'},
                  if (announced) 'winner': 'a',
                  'eligible': true,
                },
              ),
            );
          },
        ),
      );
    await tester.pumpWidget(
      testApp(
        const Scaffold(body: ContestBanner('demo', staff: false)),
        overrides: [dioProvider.overrideWithValue(dio)],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Vote ouvert'), findsOneWidget);
    announced = true;
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(find.text('Gagnant · Awa'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
