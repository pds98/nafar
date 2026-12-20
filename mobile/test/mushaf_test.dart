import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nafar/core/models/academy.dart';
import 'package:nafar/core/models/mushaf.dart';
import 'package:nafar/core/models/watch.dart';
import 'package:nafar/features/academy/data/academy_repository.dart';
import 'package:nafar/features/mushaf/data/mushaf_repository.dart';
import 'package:nafar/features/mushaf/data/recitation_player.dart';
import 'package:nafar/features/mushaf/presentation/mushaf_screen.dart';
import 'package:nafar/features/mushaf/presentation/surah_screen.dart';
import 'package:nafar/features/watch/data/watch_repository.dart';

import 'helpers.dart';

// Fictional placeholders only: no Quranic text in tests.
const _surahs = <Surah>[
  Surah(number: 1, nameAr: 'الفاتحة', nameTranslit: 'Al-Faatiha', ayahs: 7),
  Surah(number: 2, nameAr: 'البقرة', nameTranslit: 'Al-Baqara', ayahs: 3),
];

Reciter _r(String id, String riwaya, String mode, String url, {String? low}) => Reciter(
    id: id, name: 'Récitateur $id', nameAr: '', riwaya: riwaya, style: 'murattal', mode: mode, url: url,
    lowDataUrl: low, source: 'EveryAyah.com');

final _hafs = <Reciter>[
  _r('a', 'hafs', 'ayah', 'https://audio.test/a/{sss}{aaa}.mp3', low: 'https://audio.test/a64/{sss}{aaa}.mp3'),
  _r('b', 'hafs', 'ayah', 'https://audio.test/b/{sss}{aaa}.mp3'),
];
final _warsh = <Reciter>[_r('w', 'warsh', 'surah', 'https://audio.test/w/{sss}.mp3')];

class FakeAcademy extends AcademyRepository {
  FakeAcademy() : super(Dio());
  @override
  Future<List<Surah>> surahs(String riwaya) async => _surahs;
}

class FakeMushaf extends MushafRepository {
  FakeMushaf() : super(Dio());
  @override
  Future<List<Reciter>> reciters(String riwaya) async => riwaya == 'warsh' ? _warsh : _hafs;
}

class FakeWatch extends WatchRepository {
  FakeWatch() : super(Dio());
  final asked = <String>[];
  @override
  Future<VersePassage> verses(
      {required int surah, required int first, required int last, required String riwaya, required String lang}) async {
    asked.add('$surah:$first-$last:$riwaya');
    return VersePassage(surah: surah, nameAr: '', nameTranslit: '', available: true, source: 'test',
        verses: <Verse>[for (var v = first; v <= last; v++) Verse(number: v, text: '(texte $v)', translation: 'sens $v')]);
  }
}

class FakePlayer implements RecitationPlayer {
  final index$ = StreamController<int?>.broadcast();
  final playing$ = StreamController<bool>.broadcast();
  final errors$ = StreamController<Object>.broadcast();
  List<String> loaded = const <String>[];

  @override
  Stream<int?> get index => index$.stream;
  @override
  Stream<bool> get playing => playing$.stream;
  @override
  Stream<Object> get errors => errors$.stream;
  @override
  Future<void> load(List<String> urls, {int start = 0}) async => loaded = urls;
  @override
  Future<void> play() async => playing$.add(true);
  @override
  Future<void> pause() async => playing$.add(false);
  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() async {}
}

void main() {
  test('playlists: basmala before verse 1, never for Al-Fatiha or At-Tawba; whole surah for Warsh', () {
    final a = _hafs.first;
    final p = RecitationPlaylist.of(a, 2, 3);
    expect(p.urls.first, 'https://audio.test/a/001001.mp3');
    expect(p.verses, <int?>[null, 1, 2, 3]);
    expect(RecitationPlaylist.of(a, 9, 2).verses, <int?>[1, 2]);
    expect(RecitationPlaylist.of(a, 1, 7).verses.first, 1);
    expect(RecitationPlaylist.of(a, 2, 3, startVerse: 2).urls, <String>[
      'https://audio.test/a/002002.mp3', 'https://audio.test/a/002003.mp3']);
    expect(RecitationPlaylist.of(a, 2, 3, lowData: true).urls.last, 'https://audio.test/a64/002003.mp3');
    final w = RecitationPlaylist.of(_warsh.first, 114, 6);
    expect(w.urls, <String>['https://audio.test/w/114.mp3']);
  });

  testWidgets('a surah is read verse by verse while the voice recites it', (tester) async {
    final player = FakePlayer();
    final watch = FakeWatch();
    await tester.pumpWidget(testApp(const SurahScreen(surah: 2, riwaya: 'hafs'), overrides: <Override>[
      academyRepositoryProvider.overrideWithValue(FakeAcademy()),
      mushafRepositoryProvider.overrideWithValue(FakeMushaf()),
      watchRepositoryProvider.overrideWithValue(watch),
      recitationPlayerProvider.overrideWithValue(player),
    ]));
    await tester.pumpAndSettle();
    expect(watch.asked, <String>['2:1-3:hafs']);
    expect(find.text('(texte 1) ﴿١﴾'), findsOneWidget);
    expect(find.byKey(const Key('mushaf-basmala')), findsOneWidget);
    await tester.tap(find.byKey(const Key('mushaf-play')));
    await tester.pumpAndSettle();
    expect(player.loaded.length, 4); // basmala + 3 verses
    player.index$.add(2); // verse 2
    await tester.pumpAndSettle();
    final box = tester.widget<AnimatedContainer>(find.descendant(
        of: find.byKey(const Key('mushaf-verse-2')), matching: find.byType(AnimatedContainer)));
    expect((box.decoration! as BoxDecoration).color, isNotNull);
    // a tap on a verse plays from there; another reciter goes on from the same verse
    await tester.tap(find.byKey(const Key('mushaf-verse-3')));
    await tester.pumpAndSettle();
    expect(player.loaded, <String>['https://audio.test/a/002003.mp3']);
    await tester.tap(find.byKey(const Key('mushaf-reciter')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckedPopupMenuItem<Reciter>, 'Récitateur b'));
    await tester.pumpAndSettle();
    expect(player.loaded, <String>['https://audio.test/b/002003.mp3']);
    player.errors$.add(Exception('offline'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('mushaf-audio-error')), findsOneWidget);
  });

  testWidgets('Warsh: no Hafs text, the whole surah is listened to', (tester) async {
    final player = FakePlayer();
    final watch = FakeWatch();
    await tester.pumpWidget(testApp(const SurahScreen(surah: 1, riwaya: 'warsh'), overrides: <Override>[
      academyRepositoryProvider.overrideWithValue(FakeAcademy()),
      mushafRepositoryProvider.overrideWithValue(FakeMushaf()),
      watchRepositoryProvider.overrideWithValue(watch),
      recitationPlayerProvider.overrideWithValue(player),
    ]));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('mushaf-warsh-note')), findsOneWidget);
    expect(watch.asked, isEmpty);
    await tester.tap(find.byKey(const Key('mushaf-play')));
    await tester.pumpAndSettle();
    expect(player.loaded, <String>['https://audio.test/w/001.mp3']);
  });

  testWidgets('the surah list filters by name or number', (tester) async {
    await tester.pumpWidget(testApp(const MushafScreen(), overrides: <Override>[
      academyRepositoryProvider.overrideWithValue(FakeAcademy()),
    ]));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('mushaf-surah-2')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('mushaf-search')), 'faat');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('mushaf-surah-2')), findsNothing);
    expect(find.byKey(const Key('mushaf-surah-1')), findsOneWidget);
  });
}
