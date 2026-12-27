import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nafar/core/api/api_client.dart';
import 'package:nafar/features/learn/application/solo_beads.dart';
import 'package:nafar/features/learn/presentation/dhikr.dart';
import 'package:nafar/features/watch/presentation/contest.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

  Dio answering(Object? Function(RequestOptions r) answer) => Dio()
    ..interceptors.add(
      InterceptorsWrapper(
        onRequest: (r, h) {
          final a = answer(r);
          if (a is int) {
            h.reject(
              DioException(
                requestOptions: r,
                type: DioExceptionType.badResponse,
                response: Response<Object?>(requestOptions: r, statusCode: a),
              ),
            );
          } else if (r.path == '/dhikr' && r.method == 'GET') {
            h.resolve(Response<List<dynamic>>(requestOptions: r, statusCode: 200, data: <dynamic>[]));
          } else {
            h.resolve(Response<Map<String, dynamic>>(requestOptions: r, statusCode: 200, data: a as Map<String, dynamic>?));
          }
        },
      ),
    );

  Map<String, dynamic> circle({
    String me = 'h',
    String phase = 'active',
    List<String> done = const <String>[],
    Map<String, dynamic>? invited,
  }) => <String, dynamic>{
    'id': 'c',
    'me': me,
    'owner': 'h',
    'name': 'Jeudi soir',
    'phase': phase,
    'members': <String, dynamic>{'h': 'Pape', 'a': 'Awa', 'b': 'Baba'},
    'tasks': phase == 'waiting'
        ? <dynamic>[]
        : <dynamic>[
            <String, dynamic>{
              'index': 0,
              'label': 'Astaghfirullah',
              'total': 100,
              'shares': <String, dynamic>{'a': 50, if (me == 'h') 'b': 50},
              'counts': <String, dynamic>{'a': 0},
            },
          ],
    'done': done,
    if (invited != null) 'invited': invited,
  };

  testWidgets('counting alone resumes where it stopped', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    Widget app() => testApp(
      const DhikrScreen(),
      overrides: [
        dioProvider.overrideWithValue(answering((_) => null)),
        soloBeadsProvider.overrideWith((ref) => SoloBeadsKeeper(prefs, 'me')),
      ],
    );
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dhikr-resume')), findsNothing);
    await tester.tap(find.text('Commencer seul'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Commencer'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('dhikr-beads')));
    await tester.drag(find.byKey(const Key('dhikr-beads')), const Offset(0, 120));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox()); // the app is closed without a word

    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.text('Reprendre · Astaghfirullah · 1 / 100'), findsOneWidget);
    expect(prefs.getString('nafar.beads.v1.someone else'), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an invited person sees who invites, then joins in one tap', (tester) async {
    var joined = false;
    final dio = answering((r) {
      if (r.path.endsWith('/door')) return <String, dynamic>{'name': 'Jeudi soir', 'host': 'Pape', 'phase': 'waiting'};
      if (r.method == 'POST') {
        expect((r.data as Map<String, dynamic>)['action'], 'join');
        joined = true;
      }
      return joined ? circle(me: 'a', phase: 'waiting') : 404;
    });
    await tester.pumpWidget(testApp(const DhikrCircleScreen('c'), overrides: [dioProvider.overrideWithValue(dio)]));
    await tester.pumpAndSettle();
    expect(find.textContaining('Pape'), findsOneWidget);
    await tester.tap(find.byKey(const Key('dhikr-join')));
    await tester.pumpAndSettle();
    expect(find.text('Le responsable prépare la répartition.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a share counted elsewhere is confirmed once, after a question', (tester) async {
    final sent = <Map<String, dynamic>>[];
    final dio = answering((r) {
      if (r.method == 'POST') sent.add(r.data as Map<String, dynamic>);
      return circle(me: 'a', done: sent.isEmpty ? const <String>[] : const <String>['a']);
    });
    await tester.pumpWidget(testApp(const DhikrCircleScreen('c'), overrides: [dioProvider.overrideWithValue(dio)]));
    await tester.pumpAndSettle();
    final button = find.byKey(const Key('dhikr-elsewhere'));
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
    await tester.tap(button);
    await tester.pumpAndSettle();
    await tester.tap(find.text('J’ai terminé').last);
    await tester.pumpAndSettle();
    expect(sent.single, <String, dynamic>{'action': 'done', 'anyway': true});
    expect(find.text('Participation confirmée'), findsOneWidget);
    expect(button, findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('closing without waiting names who is missing', (tester) async {
    Map<String, dynamic>? sent;
    final dio = answering((r) {
      if (r.method == 'POST') sent = r.data as Map<String, dynamic>;
      return circle(done: const <String>['a']);
    });
    await tester.pumpWidget(testApp(const DhikrCircleScreen('c'), overrides: [dioProvider.overrideWithValue(dio)]));
    await tester.pumpAndSettle();
    final button = find.byKey(const Key('dhikr-close-anyway'));
    await tester.scrollUntilVisible(button, 200);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('Il manque encore : Baba. Clôturer quand même ?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Clôturer sans attendre'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();
    expect(sent, <String, dynamic>{'action': 'close', 'message': 'Merci à tous.', 'anyway': true});
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('how many people: the share follows', (tester) async {
    final dio = answering((_) => circle(phase: 'waiting', invited: <String, dynamic>{'x': 'Moussa'}));
    await tester.pumpWidget(testApp(const DhikrCircleScreen('c'), overrides: [dioProvider.overrideWithValue(dio)]));
    await tester.pumpAndSettle();
    expect(find.text('Invités, pas encore entrés : Moussa'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Ajouter une formule'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Ajouter une formule'));
    await tester.pumpAndSettle();
    expect(find.text('100 ÷ 3 · 1 × 34 + 2 × 33'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('dhikr-fewer')));
    await tester.tap(find.byKey(const Key('dhikr-fewer')));
    await tester.pumpAndSettle();
    expect(find.text('100 ÷ 2 = 50 par personne'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  for (final lang in const <String>['fr', 'en', 'ar', 'wo']) {
    testWidgets('small phone, large text, $lang', (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final dio = answering((_) => circle(done: const <String>['a']));
      for (final page in const <Widget>[DhikrScreen(), DhikrCircleScreen('c')]) {
        await tester.pumpWidget(
          testApp(
            MediaQuery(
              data: const MediaQueryData(size: Size(320, 600), textScaler: TextScaler.linear(1.4)),
              child: page,
            ),
            locale: Locale(lang),
            overrides: [dioProvider.overrideWithValue(dio)],
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }
    });
  }
}
