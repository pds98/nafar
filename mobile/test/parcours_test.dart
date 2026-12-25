import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:nafar/core/api/api_client.dart';

import 'helpers.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:nafar/features/learn/presentation/assisted.dart';
import 'package:nafar/features/learn/presentation/parcours.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('Dhuhr, avance automatique, pause et saut', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(375, 750));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (r, h) {
            final n = r.queryParameters['surah'] as int;
            h.resolve(
              Response<Map<String, dynamic>>(
                requestOptions: r,
                statusCode: 200,
                data: <String, dynamic>{
                  'available': true,
                  'riwaya': 'hafs',
                  'surah': n,
                  'verses': [
                    for (var i = 1; i <= (n == 1 ? 7 : 4); i++) {'number': i, 'text': 'Exemple'},
                  ],
                },
              ),
            );
          },
        ),
      );
    await tester.pumpWidget(testApp(const Assisted(), overrides: [dioProvider.overrideWithValue(dio)]));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Texte'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Dhuhr · Tisbaar · 4'));
    await tester.pump();
    expect(find.text('Takbir d’ouverture'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(find.text('Al-Fatiha · 1 / 7'), findsOneWidget);
    await tester.tap(find.byTooltip('Pause'));
    await tester.pump(const Duration(seconds: 10));
    expect(find.text('Al-Fatiha · 1 / 7'), findsOneWidget);
    await tester.tap(find.text('Passer la sourate'));
    await tester.pump();
    expect(find.text('Al-Ikhlas · 1 / 4'), findsOneWidget);
    await tester.tap(find.text('Passer la sourate'));
    await tester.pump();
    expect(find.text('S’incliner'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
  test('Skip only the current surah and retain the next posture', () {
    for (final r in [2, 3, 4]) {
      final steps = lesson(r);
      for (var i = 0; i < steps.length; i++) {
        final c = steps[i];
        if (c.surah == 0) continue;
        final next = steps[afterSurah(steps, i)];
        expect(next.round, c.round);
        if (c.surah == 1 && c.round <= 2) {
          expect(next.surah, 112);
          expect(next.verse, 1);
        } else {
          expect(next.image, 's3');
        }
      }
    }
  });
  test('Personal review, storage separation and daily reset', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime(2026, 12, 25);
    final a = Coach(prefs, 'a');
    a.flag(['1:2', '1:1'], now);
    a.flag(['1:1'], now);
    expect(a.due(now, []).first, '1:1');
    a.toggle(0, now);
    a.remember('1:1', now);
    expect(Coach(prefs, 'a').due(now, []), ['1:2']);
    expect(Coach(prefs, 'b').items, isEmpty);
    expect(a.today(now), 1);
    final tomorrow = DateTime(2026, 12, 26);
    expect(a.today(tomorrow), 0);
    expect(a.due(tomorrow, []).first, '1:1');
  });
}
