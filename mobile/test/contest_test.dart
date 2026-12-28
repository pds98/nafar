import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:nafar/core/api/api_client.dart';
import 'package:nafar/core/l10n/l10n.dart';
import 'package:nafar/features/watch/presentation/contest.dart';
import 'package:nafar/features/watch/presentation/create_contest_screen.dart';

import 'helpers.dart';

typedef _Json = Map<String, dynamic>;

/// A tiny server: [contest] is what the app reads, [sent] what it posted.
class _Server {
  _Server(this.contest);

  _Json contest;
  final sent = <(String, Object?)>[];

  Dio get dio => Dio()
    ..interceptors.add(InterceptorsWrapper(onRequest: (r, h) {
      if (r.method == 'POST') sent.add((r.path, r.data));
      h.resolve(Response<Object?>(
        requestOptions: r,
        statusCode: 200,
        data: switch (r.path) {
          '/search/people' => <_Json>[
              <String, dynamic>{'user_id': 'a', 'display_name': 'Awa', 'region': 'Thiès'},
              <String, dynamic>{'user_id': 'b', 'display_name': 'Moussa', 'region': ''},
            ],
          '/recitals' when r.method == 'POST' => <String, dynamic>{'id': 'r1', 'status': 'scheduled'},
          _ => contest,
        },
      ));
    }));
}

const _members = <String, dynamic>{'a': 'Awa', 'b': 'Moussa'};

Future<void> _show(WidgetTester tester, _Server server, Widget child) async {
  tester.view.physicalSize = const Size(400, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(testApp(
    MediaQuery(data: const MediaQueryData(size: Size(400, 900), disableAnimations: true), child: Scaffold(body: child)),
    overrides: [dioProvider.overrideWithValue(server.dio)],
  ));
  await tester.pumpAndSettle();
}

Future<void> _nextRead(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 5));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the moderator gives the microphone, then ends the recitations', (tester) async {
    final server = _Server(<String, dynamic>{
      'id': 'c', 'phase': 'performing', 'staff': true, 'live': true, 'me': 'h', 'members': _members,
      'turn': 'a', 'passed': <String>['a'],
    });
    await _show(tester, server, const ContestBanner('r1', staff: true));
    expect(find.text('Au micro · Awa'), findsOneWidget);
    await tester.tap(find.byKey(const Key('contest-banner')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('contest-turn-a')), findsNothing); // already reciting
    // the button leaves room for the name
    expect(tester.getSize(find.byKey(const Key('contest-member-b'))).height, lessThan(140));
    await tester.tap(find.byKey(const Key('contest-turn-b')));
    await tester.pumpAndSettle();
    expect(server.sent.last.$2, <String, dynamic>{'action': 'turn', 'candidate': 'b'});
    await tester.tap(find.byKey(const Key('contest-finish')));
    await tester.pumpAndSettle();
    expect(server.sent.last.$2, <String, dynamic>{'action': 'finish'});
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the contest starts only once two people accepted and the live is on air', (tester) async {
    final server = _Server(<String, dynamic>{
      'id': 'c', 'phase': 'inviting', 'staff': true, 'live': false, 'members': _members, 'accepted': <String>['a', 'b'],
    });
    await _show(tester, server, const ContestBanner('r1', staff: true));
    await tester.tap(find.byKey(const Key('contest-banner')));
    await tester.pumpAndSettle();
    FilledButton start() => tester.widget(find.byKey(const Key('contest-start')));
    expect(start().onPressed, isNull);
    server.contest = <String, dynamic>{...server.contest, 'live': true};
    await _nextRead(tester);
    expect(start().onPressed, isNotNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the vote opens by itself, then the winner fills the screen', (tester) async {
    var cheered = 0;
    final server = _Server(<String, dynamic>{
      'id': 'c', 'phase': 'finished', 'me': 'v', 'members': _members, 'eligible': true,
    });
    await _show(tester, server, ContestMoments('r1', onWinner: () => cheered++));
    expect(find.byKey(const Key('contest-desk')), findsNothing);
    server.contest = <String, dynamic>{...server.contest, 'phase': 'voting'};
    await _nextRead(tester);
    expect(find.text('Qui vous a le plus touché ?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('contest-candidate-b')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('contest-star-4')));
    await tester.enterText(find.byKey(const Key('contest-comment')), 'Très beau');
    await tester.pumpAndSettle();
    server.contest = <String, dynamic>{...server.contest, 'voted': true};
    await tester.tap(find.byKey(const Key('contest-vote')));
    await tester.pumpAndSettle();
    expect(server.sent.last.$2,
        <String, dynamic>{'action': 'vote', 'candidate': 'b', 'score': 4, 'comment': 'Très beau'});
    expect(find.byKey(const Key('contest-desk')), findsNothing);
    server.contest = <String, dynamic>{...server.contest, 'phase': 'winner', 'winner': 'b'};
    await _nextRead(tester);
    expect(find.byKey(const Key('contest-winner')), findsOneWidget);
    expect(find.text('Moussa'), findsOneWidget);
    expect(cheered, 1);
    await tester.tap(find.byKey(const Key('contest-winner')));
    await _nextRead(tester); // closed for good, not shown again at the next read
    expect(find.byKey(const Key('contest-winner')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a contestant is told when it is their turn and never asked to vote', (tester) async {
    final server = _Server(<String, dynamic>{
      'id': 'c', 'phase': 'performing', 'me': 'a', 'members': _members, 'turn': 'a', 'eligible': false,
    });
    await _show(tester, server,
        const Column(children: <Widget>[ContestBanner('r1', staff: false), ContestMoments('r1')]));
    expect(find.text('À vous de réciter ! Vérifiez votre micro'), findsOneWidget);
    server.contest = <String, dynamic>{...server.contest, 'phase': 'voting', 'turn': null};
    await _nextRead(tester);
    expect(find.byKey(const Key('contest-desk')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('creating a contest makes the live, invites the people and opens the control room', (tester) async {
    tester.view.physicalSize = const Size(400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final server = _Server(<String, dynamic>{});
    final router = GoRouter(initialLocation: '/live/contest', routes: <RouteBase>[
      GoRoute(path: '/live/contest', builder: (_, __) => const CreateContestScreen()),
      GoRoute(path: '/live/r/:id/regie', builder: (_, s) => Text('regie ${s.pathParameters['id']}')),
    ]);
    await tester.pumpWidget(testApp(
      Builder(
        builder: (context) => MaterialApp.router(
          routerConfig: router,
          locale: const Locale('fr'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
        ),
      ),
      overrides: [dioProvider.overrideWithValue(server.dio)],
    ));
    await tester.pumpAndSettle();
    FilledButton create() => tester.widget(find.byKey(const Key('contest-create')));
    expect(create().onPressed, isNull); // nobody to compete yet
    await tester.tap(find.byKey(const Key('contest-add')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('invite-search')), 'aw');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('invite-person-a')));
    await tester.tap(find.byKey(const Key('invite-person-b')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('invite-send')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('contest-create')));
    await tester.pumpAndSettle();
    expect(server.sent.map((x) => x.$1), <String>['/recitals', '/recitals/r1/contest']);
    expect(server.sent.last.$2, <String, dynamic>{'action': 'invite', 'ids': <String>['a', 'b']});
    expect(find.text('regie r1'), findsOneWidget);
  });
}
