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
    int size = 3,
  }) => <String, dynamic>{
    'kind': 'dhikr',
    'size': size,
    'plan': <dynamic>[
      <String, dynamic>{'label': 'Astaghfirullah', 'total': 100, 'n': null, 'people': null},
    ],
    'split': <dynamic>[
      <String, dynamic>{
        'label': 'Astaghfirullah',
        'total': 100,
        'shares': phase == 'waiting'
            ? dhikrSplit(const <DhikrItem>[DhikrItem('Astaghfirullah', 100)], <String>[
                'h', 'a', 'b', for (var i = 4; i <= size; i++) '?$i', //
              ]).single
            : <String, dynamic>{'a': 50, 'b': 50},
      },
    ],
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
    expect(find.text('Ta part, si vous êtes 3'), findsOneWidget);
    expect(find.text('100 ÷ 3 ='), findsWidgets);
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
    await tester.pumpAndSettle();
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
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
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

  testWidgets('making a group: each dhikr is divided by the people, on one page', (tester) async {
    Map<String, dynamic>? sent;
    final dio = answering((r) {
      if (r.method == 'POST') sent = r.data as Map<String, dynamic>;
      return circle(phase: 'waiting');
    });
    await tester.pumpWidget(testApp(const DhikrScreen(), overrides: [dioProvider.overrideWithValue(dio)]));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('dhikr-create')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dhikr-create')));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.byKey(const Key('dhikr-save'))).onPressed, isNull);
    final page = find.descendant(of: find.byType(ListView).last, matching: find.byType(Scrollable)).first;
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tester.scrollUntilVisible(find.text('Astaghfirullah'), 150, scrollable: page);
    await tap(find.text('Astaghfirullah'));
    expect(find.text('50 chacun'), findsOneWidget); // two people unless told otherwise
    await tester.scrollUntilVisible(find.text('La ilaha illallah'), 150, scrollable: page);
    await tap(find.text('La ilaha illallah'));
    await tap(find.text('1\u00a0000').last);
    expect(find.text('500 chacun'), findsOneWidget);
    expect(find.text('50 Astaghfirullah  +  500 La ilaha illallah'), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const Key('dhikr-more')), -150, scrollable: page);
    await tap(find.byKey(const Key('dhikr-more')));
    await tap(find.byKey(const Key('dhikr-more')));
    expect(find.text('25 Astaghfirullah  +  250 La ilaha illallah'), findsOneWidget);
    await tap(find.byKey(const Key('dhikr-save')));
    expect(sent!['size'], 4);
    expect(<Object?>[for (final i in sent!['plan'] as List<dynamic>) (i as Map<String, dynamic>)['total']], <int>[100, 1000]);
    expect(find.text('Jeudi soir'), findsOneWidget); // the group's page
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('starting with fewer people than expected shows the new division first', (tester) async {
    final sent = <Map<String, dynamic>>[];
    final dio = answering((r) {
      if (r.method == 'POST') sent.add(r.data as Map<String, dynamic>);
      return circle(phase: 'waiting', size: 5, invited: <String, dynamic>{'x': 'Moussa'});
    });
    await tester.pumpWidget(testApp(const DhikrCircleScreen('c'), overrides: [dioProvider.overrideWithValue(dio)]));
    await tester.pumpAndSettle();
    expect(find.text('3/5'), findsOneWidget);
    await tester.tap(find.byKey(const Key('dhikr-go')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Vous êtes 3 au lieu de 5'), findsOneWidget);
    expect(find.textContaining('100 ÷ 3 = 1 × 34 et 2 × 33'), findsOneWidget);
    await tester.tap(find.text('Lancer le dhikr').last);
    await tester.pumpAndSettle();
    expect(sent.single['action'], 'launch');
    expect(sent.single['roster'], <String>['h', 'a', 'b']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an account without a name joins after giving only a first name', (tester) async {
    final sent = <Map<String, dynamic>>[];
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (r, h) {
            Response<Map<String, dynamic>> answer(int code, Map<String, dynamic> data) =>
                Response<Map<String, dynamic>>(requestOptions: r, statusCode: code, data: data);
            void refuse(int code, Map<String, dynamic> data) => h.reject(
              DioException(requestOptions: r, type: DioExceptionType.badResponse, response: answer(code, data)),
            );
            if (r.method == 'POST') sent.add(r.data as Map<String, dynamic>);
            final named = sent.any((d) => d['my_name'] == 'Moussa');
            if (r.path.endsWith('/door')) {
              h.resolve(answer(200, <String, dynamic>{'name': 'Jeudi soir', 'host': 'Pape', 'phase': 'waiting'}));
            } else if (named) {
              h.resolve(answer(200, circle(me: 'a', phase: 'waiting')));
            } else if (r.method == 'POST') {
              refuse(409, <String, dynamic>{
                'detail': <String, dynamic>{'code': 'name_needed', 'message': 'Tell the group your first name'},
              });
            } else {
              refuse(404, <String, dynamic>{});
            }
          },
        ),
      );
    await tester.pumpWidget(testApp(const DhikrCircleScreen('c'), overrides: [dioProvider.overrideWithValue(dio)]));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dhikr-join')));
    await tester.pumpAndSettle();
    expect(find.text('Ton prénom, pour le groupe'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), 'Moussa');
    await tester.tap(find.text('Valider'));
    await tester.pumpAndSettle();
    expect(sent.last, <String, dynamic>{'action': 'join', 'my_name': 'Moussa'});
    expect(find.text('Ta part, si vous êtes 3'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  for (final lang in const <String>['fr', 'en', 'ar', 'wo']) {
    testWidgets('small phone, large text, $lang', (tester) async {
      await tester.binding.setSurfaceSize(const Size(320, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      for (final (page, phase, me) in const <(Widget, String, String)>[
        (DhikrScreen(), 'active', 'h'),
        (DhikrCircleScreen('c'), 'active', 'h'),
        (DhikrCircleScreen('c'), 'active', 'a'),
        (DhikrCircleScreen('c'), 'waiting', 'h'),
      ]) {
        final dio = answering((_) => circle(phase: phase, me: me, size: 12));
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
        for (final open in <String>[
          if (page is DhikrScreen) 'dhikr-create',
          if (phase == 'waiting') 'dhikr-plan',
        ]) {
          final button = find.byKey(Key(open));
          await tester.ensureVisible(button);
          await tester.pumpAndSettle();
          await tester.tap(button);
          await tester.pumpAndSettle();
        }
        for (var i = 0; i < 8; i++) {
          await tester.drag(find.byType(ListView).last, const Offset(0, -300));
          await tester.pump();
          expect(tester.takeException(), isNull);
        }
        await tester.pumpWidget(const SizedBox());
      }
    });
  }
}
