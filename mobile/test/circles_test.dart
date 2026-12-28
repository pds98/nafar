import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nafar/core/api/api_client.dart';
import 'package:nafar/core/models/mushaf.dart';
import 'package:nafar/core/router/invitation.dart';
import 'package:nafar/core/router/routes.dart';
import 'package:nafar/features/group_prayer/prayer_screens.dart';
import 'package:nafar/features/khatm/juz.dart';
import 'package:nafar/features/khatm/khatm_screens.dart';

import 'helpers.dart';

typedef _Answer = (int, Object?) Function(RequestOptions r);

Dio _dio(_Answer answer) => Dio()
  ..interceptors.add(InterceptorsWrapper(onRequest: (r, h) {
    // The book itself is not needed here: a juz then counts 20 pages.
    final (code, data) = r.path.startsWith('/quran') ? (503, null) : answer(r);
    final res = Response<Object?>(requestOptions: r, statusCode: code, data: data);
    code < 400
        ? h.resolve(res)
        : h.reject(DioException(requestOptions: r, response: res, type: DioExceptionType.badResponse));
  }));

Map<String, dynamic> _error(String code) => <String, dynamic>{
      'detail': <String, dynamic>{'code': code, 'message': code},
    };

/// A reading of [people] shared out like the server does before anyone has read.
Map<String, dynamic> _khatm(List<String> people, {String me = 'b'}) {
  final base = 30 ~/ people.length, extra = 30 % people.length;
  final who = <String>[
    for (var i = 0; i < people.length; i++) ...List<String>.filled(base + (i < extra ? 1 : 0), people[i]),
  ];
  return <String, dynamic>{
    'id': 'k', 'me': me, 'owner': 'a', 'name': 'Khatm test', 'phase': 'open', 'round': 1, 'message': '',
    'members': <Object?>[for (final p in people) <String, dynamic>{'id': p, 'name': 'Personne $p'}],
    'juz': <Object?>[
      for (var i = 0; i < 30; i++) <String, dynamic>{'n': i + 1, 'who': who[i], 'pages': 0, 'done': false},
    ],
  };
}

void main() {
  // The volumes and the courtyard are drawn for a phone.
  void phone(WidgetTester tester) {
    tester.view
      ..physicalSize = const Size(390, 1800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  test('the 30 juz start where the server data says, and cover the whole book', () {
    final data = jsonDecode(File('../backend/app/data/quran_surahs.json').readAsStringSync()) as Map<String, dynamic>;
    List<VerseRef> refs(String k) => <VerseRef>[
          for (final p in data[k] as List<Object?>) (surah: (p! as List<Object?>)[0]! as int, verse: (p as List<Object?>)[1]! as int),
        ];
    expect(juzStarts, refs('hafs_juz'));
    final index = MushafIndex(refs('hafs_pages'), const <String>[]);
    expect(juzPages(index, 1), (first: 1, last: 21));
    expect(juzPages(index, 30), (first: 582, last: 604));
    for (var n = 2; n <= 30; n++) {
      final before = juzPages(index, n - 1).last, first = juzPages(index, n).first;
      expect(first == before || first == before + 1, isTrue, reason: 'juz $n');
    }
  });

  test('the link of a group survives signing in; other pages are left alone', () {
    pendingInvitation = null;
    addTearDown(() => pendingInvitation = null);
    final link = Routes.khatmGroup('k');
    expect(withInvitation(at: Routes.learn, to: Routes.login), Routes.login);
    expect(pendingInvitation, isNull);
    expect(withInvitation(at: link, to: Routes.login), Routes.login);
    expect(withInvitation(at: Routes.login, to: Routes.home), link);
    expect(withInvitation(at: Routes.login, to: Routes.interests), link);
    expect(withInvitation(at: link, to: null), isNull);
    expect(isGroupInvitation(Routes.khatm), isFalse);
    expect(isGroupInvitation(Routes.dhikrCircle('c')), isTrue);
    expect(isGroupInvitation(Routes.dhikr), isFalse);
  });

  testWidgets('group Quran: a first name at most, then my share, clearly written', (tester) async {
    phone(tester);
    var inside = false;
    final joins = <Object?>[];
    final dio = _dio((r) {
      if (r.path.endsWith('/door')) {
        return (200, <String, dynamic>{'name': 'Khatm test', 'host': 'Personne a', 'people': 1, 'done': 0, 'open': true});
      }
      if (r.method == 'POST') {
        joins.add(r.data);
        if ((r.data as Map<String, dynamic>)['me'] == null) return (409, _error('name_needed'));
        inside = true;
      }
      return inside ? (200, _khatm(<String>['a', 'b'])) : (404, _error('not_found'));
    });
    await tester.pumpWidget(testApp(const KhatmScreen('k'), overrides: [dioProvider.overrideWithValue(dio)]));
    await tester.pumpAndSettle();
    expect(find.text('En entrant, tu reçois environ 15 juz.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('circle-join')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('ask-line')), 'Awa');
    await tester.tap(find.byKey(const Key('ask-ok')));
    await tester.pumpAndSettle();
    expect(joins.last, <String, dynamic>{'action': 'join', 'me': 'Awa'});
    expect(find.text('30 juz ÷ 2 = 15 chacun'), findsOneWidget);
    expect(find.text('Juz 16 – 30'), findsOneWidget);
    expect(find.text('Ouvrir mon juz'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('group Quran: a juz read on paper is told to the server', (tester) async {
    phone(tester);
    Object? sent;
    final dio = _dio((r) {
      if (r.method == 'POST') sent = r.data;
      return (200, _khatm(<String>['a', 'b', 'c', 'd']));
    });
    await tester.pumpWidget(testApp(const KhatmScreen('k'), overrides: [dioProvider.overrideWithValue(dio)]));
    await tester.pumpAndSettle();
    expect(find.text('30 juz ÷ 4 : 2 personnes en lisent 8, 2 en lisent 7'), findsOneWidget);
    await tester.tap(find.byKey(const Key('juz-paper')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ask-yes')));
    await tester.pumpAndSettle();
    expect(sent, containsPair('action', 'read'));
    expect(sent, containsPair('juz', 9));
    expect(sent, containsPair('done', true));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('group Quran: once a juz is handed over, the page no longer says "10 each"', (tester) async {
    phone(tester);
    final k = _khatm(<String>['a', 'b', 'c']);
    ((k['juz']! as List<Object?>).last! as Map<String, dynamic>)['who'] = 'a';
    await tester.pumpWidget(
        testApp(const KhatmScreen('k'), overrides: [dioProvider.overrideWithValue(_dio((_) => (200, k)))]));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('khatm-division')), findsNothing);
    expect(find.text('Juz 1 – 10, 30'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('group prayer: a place, an hour, my row, and nothing about juz', (tester) async {
    phone(tester);
    var inside = false;
    Object? sent;
    final at = DateTime.now().add(const Duration(hours: 2)).toUtc().toIso8601String();
    final dio = _dio((r) {
      final seen = <String, dynamic>{'prayer': 'maghrib', 'at': at, 'place': 'Mosquée test', 'note': ''};
      if (r.path.endsWith('/door')) {
        return (200, <String, dynamic>{...seen, 'host': 'Personne a', 'people': 1, 'open': true});
      }
      if (r.method == 'POST') {
        sent = r.data;
        inside = true;
      }
      if (!inside) return (404, _error('not_found'));
      return (200, <String, dynamic>{
        ...seen, 'id': 'p', 'me': 'b', 'owner': 'a', 'phase': 'open', 'imam': null,
        'members': <Object?>[
          <String, dynamic>{'id': 'a', 'name': 'Personne a', 'side': 'men'},
          <String, dynamic>{'id': 'b', 'name': 'Awa', 'side': 'women'},
        ],
      });
    });
    await tester.pumpWidget(testApp(const PrayerMeetingScreen('p'), overrides: [dioProvider.overrideWithValue(dio)]));
    await tester.pumpAndSettle();
    expect(find.text('Personne a t’invite à prier ensemble'), findsOneWidget);
    await tester.tap(find.byKey(const Key('circle-join-women')));
    await tester.pumpAndSettle();
    expect(sent, <String, dynamic>{'action': 'join', 'side': 'women'});
    expect(find.text('2 personnes viennent'), findsOneWidget);
    expect(find.text('Rangs des femmes'), findsOneWidget);
    expect(find.textContaining('uz'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}
