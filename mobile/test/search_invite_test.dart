import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nafar/core/models/watch.dart';
import 'package:nafar/features/watch/data/watch_repository.dart';
import 'package:nafar/features/watch/presentation/search_screen.dart';
import 'package:nafar/features/watch/presentation/share_invite.dart';

import 'helpers.dart';

// All data below is fictional.
Map<String, dynamic> _clip(String id, String title) => <String, dynamic>{
      'id': id,
      'author_id': 'badri',
      'author_name': 'Al Badri (démo)',
      'title': title,
      'riwaya': 'hafs',
      'status': 'published',
      'views': 0,
      'likes': 0,
      'comments': 0,
    };

Recital _recital() => Recital.fromJson(const <String, dynamic>{
      'id': 'rc1',
      'host_id': 'h1',
      'host_name': 'Awa Démo',
      'title': 'Veillée (démo)',
      'scheduled_at': '2027-01-01T20:00:00Z',
      'riwaya': 'hafs',
      'audience': 'public',
      'capacity': 50,
      'speak_policy': 'request',
      'status': 'scheduled',
      'can_host': true,
      'can_moderate': true,
    });

class _Repo extends WatchRepository {
  _Repo() : super(Dio());

  final calls = <String>[];
  List<Person> guestsValue = const <Person>[];

  @override
  Future<SearchResult> search(String q) async {
    calls.add('search:$q');
    if (!q.toLowerCase().contains('badri')) return const SearchResult();
    return SearchResult.fromJson(<String, dynamic>{
      'query': q,
      'creators': <dynamic>[
        <String, dynamic>{'user_id': 'badri', 'display_name': 'Al Badri (démo)', 'region': 'Dakar', 'clips': 2},
      ],
      'clips': <dynamic>[_clip('c1', 'Récital, fillette de 12 ans (démo)'), _clip('c2', 'Ya-Sin (démo)')],
      'recitals': <dynamic>[],
    });
  }

  @override
  Future<List<Person>> people(String q) async => <Person>[
        Person(userId: 'p1', displayName: 'Aziz Démo', region: 'Thiès'),
        Person(userId: 'p2', displayName: 'Demba Démo', region: 'Dakar'),
      ];

  @override
  Future<RecitalGuests> guests(String id) async =>
      RecitalGuests(guests: guestsValue, limit: 5, left: 5 - guestsValue.length);

  @override
  Future<RecitalGuests> inviteGuests(String id, List<String> userIds) async {
    calls.add('invite:${userIds.join(',')}');
    final all = <Person>[...guestsValue, for (final u in userIds) Person(userId: u, displayName: u, region: '')];
    return RecitalGuests(guests: all, limit: 5, left: 5 - all.length);
  }
}

void main() {
  testWidgets('search shows the talent page and their videos', (tester) async {
    final repo = _Repo();
    await tester.pumpWidget(testApp(const SearchScreen(),
        overrides: <Override>[watchRepositoryProvider.overrideWithValue(repo)]));
    await tester.pump();
    expect(find.byKey(const Key('search-idea-0')), findsOneWidget); // ideas before typing

    await tester.enterText(find.byKey(const Key('search-field')), 'Al-Badri');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(repo.calls, contains('search:Al-Badri'));
    expect(find.byKey(const Key('search-creator-badri')), findsOneWidget);
    expect(find.byKey(const Key('thumb-c1')), findsOneWidget);
    expect(find.byKey(const Key('thumb-c2')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('search-field')), 'zzz');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.byKey(const Key('search-nothing')), findsOneWidget);
  });

  testWidgets('the host invites people by name, five at most', (tester) async {
    final repo = _Repo()..guestsValue = <Person>[Person(userId: 'p0', displayName: 'Déjà là', region: '')];
    await tester.pumpWidget(testApp(
      Consumer(
        builder: (context, ref, _) => Scaffold(
          body: TextButton(
            key: const Key('open'),
            onPressed: () => inviteToRecital(context, ref, _recital()),
            child: const Text('open'),
          ),
        ),
      ),
      overrides: <Override>[watchRepositoryProvider.overrideWithValue(repo)],
    ));
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    expect(find.text('Encore 4 invitations possibles'), findsOneWidget);
    expect(find.textContaining('Déjà là'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('invite-search')), 'demo');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('invite-person-p1')));
    await tester.pump();
    expect(find.text('Encore 3 invitations possibles'), findsOneWidget);
    await tester.tap(find.byKey(const Key('invite-send')));
    await tester.pumpAndSettle();
    expect(repo.calls, contains('invite:p1'));
    expect(find.text('1 invitation envoyée'), findsOneWidget);
  });
}
