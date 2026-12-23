import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nafar/core/offline/offline_files.dart';
import 'package:nafar/core/offline/offline_texts.dart';
import 'package:nafar/features/offline/application/downloads_controller.dart';
import 'package:nafar/features/offline/presentation/downloads_screen.dart';
import 'package:nafar/features/quran_progress/application/progress_controller.dart';
import 'package:nafar/features/quran_progress/data/progress_store.dart';
import 'package:nafar/features/quran_progress/presentation/progress_screen.dart';
import 'package:nafar/core/models/academy.dart';
import 'package:nafar/core/models/mushaf.dart';
import 'package:nafar/core/models/watch.dart';
import 'package:nafar/features/academy/data/academy_repository.dart';
import 'package:nafar/features/mushaf/data/mushaf_repository.dart';
import 'package:nafar/features/mushaf/data/recitation_player.dart';
import 'package:nafar/features/mushaf/presentation/mushaf_screen.dart';
import 'package:nafar/features/mushaf/presentation/quran_book_screen.dart';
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

  // A three-page book: Al-Fatiha on page 1, then two pages of surah 2.
  @override
  Future<MushafIndex> pageIndex() async => const MushafIndex(
      <VerseRef>[(surah: 1, verse: 1), (surah: 2, verse: 1), (surah: 2, verse: 3)], <String>['fr', 'en', 'wo']);

  @override
  Future<MushafPage> page(int page) async {
    final refs = switch (page) {
      1 => <VerseRef>[for (var v = 1; v <= 7; v++) (surah: 1, verse: v)],
      2 => <VerseRef>[(surah: 2, verse: 1), (surah: 2, verse: 2)],
      _ => <VerseRef>[(surah: 2, verse: 3)],
    };
    return MushafPage(
      page: page,
      juz: 1,
      source: 'test',
      surahs: <PageSurah>[
        if (page == 1) const PageSurah(number: 1, nameAr: 'الفاتحة', nameTranslit: 'Al-Faatiha', ayahs: 7,
            starts: true, basmala: null),
        if (page > 1) PageSurah(number: 2, nameAr: 'البقرة', nameTranslit: 'Al-Baqara', ayahs: 3,
            starts: page == 2, basmala: page == 2 ? '(basmala)' : null),
      ],
      verses: <PageVerse>[
        for (final r in refs)
          PageVerse(surah: r.surah, number: r.verse, text: '(texte ${r.surah}:${r.verse})', translations: <String, String>{
            'fr': 'sens ${r.verse}',
            'en': 'meaning ${r.verse}',
            if (r != (surah: 2, verse: 3)) 'wo': 'firi ${r.verse}',
          }),
      ],
    );
  }

  @override
  Future<List<MeaningVoice>> meaningVoices() async => const <MeaningVoice>[
        MeaningVoice(lang: 'en', name: 'Lecteur', translation: 'Test', url: 'https://audio.test/en/{sss}{aaa}.mp3',
            source: 'EveryAyah.com'),
      ];
}

class FakeWatch extends WatchRepository {
  FakeWatch() : super(Dio());
  final asked = <String>[];
  @override
  Future<VersePassage> verses(
      {required int surah, required int first, required int last, required String riwaya, required String lang}) async {
    asked.add('$surah:$first-$last:$riwaya');
    return VersePassage(surah: surah, nameAr: '', nameTranslit: '', available: true, source: 'test',
        verses: <Verse>[for (var v = first; v <= last; v++) Verse(number: v, text: '(texte $v)', translation: 'sens $v', transliteration: 'lecture $v')]);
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
    tester.view.physicalSize = const Size(1200, 4800);
    addTearDown(tester.view.reset);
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

  group('reading modes', () {
    Future<void> openSurah(WidgetTester tester, String mode) async {
      SharedPreferences.setMockInitialValues(<String, Object>{'nafar.quran_reading_mode': mode});
      await tester.pumpWidget(testApp(const SurahScreen(surah: 2, riwaya: 'hafs'), overrides: <Override>[
        academyRepositoryProvider.overrideWithValue(FakeAcademy()),
        mushafRepositoryProvider.overrideWithValue(FakeMushaf()),
        watchRepositoryProvider.overrideWithValue(FakeWatch()),
        recitationPlayerProvider.overrideWithValue(FakePlayer()),
      ]));
      await tester.pumpAndSettle();
    }

    testWidgets('phonetic only: the verses in Latin letters, no Arabic', (tester) async {
      await openSurah(tester, 'phonetic');
      expect(find.text('1. lecture 1'), findsOneWidget);
      expect(find.byKey(const Key('mushaf-arabic-1')), findsNothing);
      expect(find.byKey(const Key('mushaf-meaning-1')), findsNothing);
    });

    testWidgets('translation only, then all three', (tester) async {
      await openSurah(tester, 'meaning');
      expect(find.text('1. sens 1'), findsOneWidget);
      expect(find.byKey(const Key('mushaf-arabic-1')), findsNothing);
      await tester.tap(find.byKey(const Key('reading-mode-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('reading-mode-all')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('mushaf-arabic-1')), findsOneWidget);
      expect(find.byKey(const Key('mushaf-phonetic-1')), findsOneWidget);
      expect(find.byKey(const Key('mushaf-meaning-1')), findsOneWidget);
      expect((await SharedPreferences.getInstance()).getString('nafar.quran_reading_mode'), 'all');
    });

    testWidgets('opening the Quran asks how to read it, unless told not to', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await tester.pumpWidget(testApp(const MushafScreen(), overrides: <Override>[
        academyRepositoryProvider.overrideWithValue(FakeAcademy()),
      ]));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('reading-mode-phonetic')), findsOneWidget);
      await tester.tap(find.byKey(const Key('reading-mode-ask')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('reading-mode-phonetic')));
      await tester.pumpAndSettle();
      final sp = await SharedPreferences.getInstance();
      expect(sp.getString('nafar.quran_reading_mode'), 'phonetic');
      expect(sp.getBool('nafar.quran_reading_ask'), isFalse);
    });
  });

  group('the book', () {
    Future<FakePlayer> openBook(WidgetTester tester, {int? page}) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final player = FakePlayer();
      await tester.pumpWidget(testApp(QuranBookScreen(initialPage: page), overrides: <Override>[
        academyRepositoryProvider.overrideWithValue(FakeAcademy()),
        mushafRepositoryProvider.overrideWithValue(FakeMushaf()),
        recitationPlayerProvider.overrideWithValue(player),
      ]));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('book-cover')), findsOneWidget);
      await tester.tap(find.byKey(const Key('book-cover')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('book-cover')), findsNothing);
      return player;
    }

    Future<void> touchFirstVerse(WidgetTester tester, String key) async {
      final r = tester.getRect(find.byKey(Key(key)));
      await tester.tapAt(Offset(r.right - 10, r.top + (r.height / 2).clamp(0, 20)));
      await tester.pumpAndSettle();
    }

    testWidgets('opens, and a touched verse lights up with its meaning in three languages', (tester) async {
      final player = await openBook(tester);
      expect(find.text('Page 1 sur 3'), findsOneWidget);
      expect(find.byKey(const Key('book-surah-title-1')), findsOneWidget);
      expect(find.byKey(const Key('book-basmala-1')), findsNothing); // verse 1 of Al-Fatiha already
      await touchFirstVerse(tester, 'book-text-1');
      expect(find.byKey(const Key('book-light-panel')), findsOneWidget);
      expect(find.text('Al-Faatiha, verset 1'), findsOneWidget);
      expect(find.text('sens 1'), findsOneWidget);
      // no human voice for the French meaning: the button says so instead of a synthetic voice
      expect(tester.widget<OutlinedButton>(find.byKey(const Key('book-meaning-voice'))).onPressed, isNull);
      expect(find.byKey(const Key('book-no-voice')), findsOneWidget);
      await tester.tap(find.byKey(const Key('book-lang-wo')));
      await tester.pumpAndSettle();
      expect(find.text('firi 1'), findsOneWidget);
      await tester.tap(find.byKey(const Key('book-lang-en')));
      await tester.pumpAndSettle();
      expect(find.text('meaning 1'), findsOneWidget);
      await tester.tap(find.byKey(const Key('book-meaning-voice')));
      await tester.pumpAndSettle();
      expect(player.loaded, <String>['https://audio.test/en/001001.mp3']);
      // learn it: the same verse three times
      await tester.tap(find.byKey(const Key('book-repeat')));
      await tester.pumpAndSettle();
      expect(player.loaded, List<String>.filled(3, 'https://audio.test/a/001001.mp3'));
      // the reciter from this verse to the end of the surah
      await tester.tap(find.byKey(const Key('book-recite')));
      await tester.pumpAndSettle();
      expect(player.loaded.length, 7);
      await tester.tap(find.byKey(const Key('book-light-close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('book-light-panel')), findsNothing);
    });

    testWidgets('a verse without a checked Wolof translation says so', (tester) async {
      await openBook(tester, page: 3);
      expect(find.byKey(const Key('book-basmala-2')), findsNothing); // the surah began on page 2
      await touchFirstVerse(tester, 'book-text-2');
      await tester.tap(find.byKey(const Key('book-lang-wo')));
      await tester.pumpAndSettle();
      expect(find.text('La traduction wolof vérifiée arrive bientôt.'), findsOneWidget);
    });

    testWidgets('pages turn by swiping right (Arabic books) and follow the reciter', (tester) async {
      final player = await openBook(tester);
      await tester.drag(find.byKey(const Key('book-page-1')), const Offset(250, 0));
      await tester.pumpAndSettle();
      expect(find.text('Page 2 sur 3'), findsOneWidget);
      await tester.drag(find.byKey(const Key('book-page-2')), const Offset(-250, 0));
      await tester.pumpAndSettle();
      expect(find.text('Page 1 sur 3'), findsOneWidget);
      // listening from page 2 turns to page 3 when the reciter gets there
      await tester.drag(find.byKey(const Key('book-page-1')), const Offset(250, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('book-listen')));
      await tester.pumpAndSettle();
      expect(player.loaded.first, 'https://audio.test/a/001001.mp3'); // the basmala first
      expect(player.loaded.length, 4);
      player.index$.add(3); // verse 3, on page 3
      await tester.pumpAndSettle();
      expect(find.text('Page 3 sur 3'), findsOneWidget);
    });

    testWidgets('the contents open the book on a surah', (tester) async {
      await openBook(tester);
      await tester.tap(find.byKey(const Key('book-contents')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('book-contents-2')));
      await tester.pumpAndSettle();
      expect(find.text('Page 2 sur 3'), findsOneWidget);
    });
  });

  group('progress and memorisation', () {
    test('pages a day, days in a row, and reviews spaced out', () {
      var now = DateTime(2026, 12, 19, 21);
      final c = ProgressController(MemoryProgressStore(), now: () => now);
      c.readPage(1, (surah: 1, verse: 1));
      now = DateTime(2026, 12, 20, 8);
      c.readPage(1, (surah: 1, verse: 1));
      c.readPage(2, (surah: 2, verse: 1));
      c.readPage(2, (surah: 2, verse: 1)); // the same page counts once
      expect(c.pagesToday, 2);
      expect(c.streak, 2);
      expect(c.state.lastPage, 2);
      // a verse chosen on the page stays the place to resume
      c.readVerse((surah: 2, verse: 2), page: 2);
      c.readPage(2, (surah: 2, verse: 1));
      expect(c.state.last, (surah: 2, verse: 2));

      c.learned((surah: 1, verse: 1));
      c.learning((surah: 1, verse: 2));
      expect(c.dueToday, isEmpty);
      now = DateTime(2026, 12, 21, 9); // the next day: first review
      expect(c.dueToday, <VerseRef>[(surah: 1, verse: 1)]);
      expect(c.streak, 2); // not read yet today: yesterday still counts
      c.reviewed((surah: 1, verse: 1), remembered: true);
      expect(c.state.entry((surah: 1, verse: 1))!.due, DateTime(2026, 12, 24)); // 3 days later
      now = DateTime(2026, 12, 24, 9);
      c.reviewed((surah: 1, verse: 1), remembered: false);
      expect(c.state.entry((surah: 1, verse: 1))!.due, DateTime(2026, 12, 25)); // again tomorrow
      expect(c.learnedCount, 1);
      expect(c.learningCount, 1);
      expect(c.bySurah[1], (learned: 1, learning: 1));
      // kept as JSON on the phone
      final back = QuranProgress.fromJson(c.state.toJson());
      expect(back.memo.length, 2);
      expect(back.days['2026-12-20'], <int>{1, 2});
    });

    testWidgets('the book keeps my page and a verse can be marked learned', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      final store = MemoryProgressStore();
      await tester.pumpWidget(testApp(const QuranBookScreen(initialPage: 2), overrides: <Override>[
        academyRepositoryProvider.overrideWithValue(FakeAcademy()),
        mushafRepositoryProvider.overrideWithValue(FakeMushaf()),
        recitationPlayerProvider.overrideWithValue(FakePlayer()),
        progressStoreProvider.overrideWithValue(store),
      ]));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('book-cover')));
      await tester.pumpAndSettle();
      expect(store.read().lastPage, 2);
      final r = tester.getRect(find.byKey(const Key('book-text-2')));
      await tester.tapAt(Offset(r.right - 10, r.top + (r.height / 2).clamp(0, 20)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('memo-learned')));
      await tester.pumpAndSettle();
      expect(store.read().memo.values.single.learned, isTrue);
      expect(store.read().last?.surah, 2);
    });

    testWidgets('my progress: resume, goal, and today\'s reviews', (tester) async {
      final now = DateTime.now();
      final yesterday = DateTime(now.year, now.month, now.day).subtract(const Duration(days: 1));
      final store = MemoryProgressStore(QuranProgress(
        last: (surah: 2, verse: 3),
        lastPage: 3,
        memo: <String, MemoEntry>{'1:1': MemoEntry(step: 1, due: yesterday, learnedAt: yesterday)},
      ));
      await tester.pumpWidget(testApp(const ProgressScreen(), overrides: <Override>[
        academyRepositoryProvider.overrideWithValue(FakeAcademy()),
        progressStoreProvider.overrideWithValue(store),
      ]));
      await tester.pumpAndSettle();
      expect(find.text('Al-Baqara, verset 3 · page 3'), findsOneWidget);
      await tester.tap(find.byKey(const Key('progress-goal-5')));
      await tester.pumpAndSettle();
      expect(find.text('0 / 5 pages aujourd\'hui'), findsOneWidget);
      expect(find.byKey(const Key('progress-review-1-1')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('progress-remembered-1-1')));
      await tester.tap(find.byKey(const Key('progress-remembered-1-1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('progress-review-1-1')), findsNothing);
      expect(find.byKey(const Key('progress-no-review')), findsOneWidget);
      expect(store.read().dailyGoal, 5);
    });
  });

  group('offline', () {
    test('a downloaded surah plays from the phone; the shared basmala stays', () async {
      final files = MemoryOfflineFiles();
      final c = DownloadsController(files, FakeMushaf(), FakeWatch(), FakeAcademy());
      final index = await FakeMushaf().pageIndex();
      expect(await c.downloadSurah(_surahs[1], _hafs.first, index: index), isTrue);
      expect(files.saved, <String>[
        'https://audio.test/a/001001.mp3', // the basmala
        'https://audio.test/a/002001.mp3',
        'https://audio.test/a/002002.mp3',
        'https://audio.test/a/002003.mp3',
      ]);
      expect(c.state.surah(2, 'a')!.bytes, 4000);
      expect(await c.downloadSurah(_surahs[0], _hafs.first), isTrue); // 1:1 already saved
      expect(files.saved.length, 4 + 6);
      await c.removeSurah('2/a');
      expect(files.has('https://audio.test/a/001001.mp3'), isTrue); // Al-Fatiha still uses it
      expect(files.has('https://audio.test/a/002001.mp3'), isFalse);
      // the list of downloads is kept with the files
      final again = DownloadsController(files, FakeMushaf(), FakeWatch(), FakeAcademy());
      await Future<void>.delayed(Duration.zero);
      expect(again.state.surahs.keys, <String>['1/a']);

      final player = FakePlayer();
      await OfflineFirstPlayer(player, files)
          .load(<String>['https://audio.test/a/001002.mp3', 'https://audio.test/b/001002.mp3']);
      expect(player.loaded, <String>['offline://https://audio.test/a/001002.mp3', 'https://audio.test/b/001002.mp3']);
    });

    test('a Quran text read once is there without network', () async {
      final files = MemoryOfflineFiles();
      var online = true;
      final dio = Dio(BaseOptions(baseUrl: 'https://api.test'))
        ..httpClientAdapter = _Adapter(() => online)
        ..interceptors.add(OfflineTextInterceptor(files));
      final first = await dio.get<Object?>('/quran/page/2');
      expect((first.data! as Map<String, dynamic>)['page'], 2);
      await Future<void>.delayed(Duration.zero);
      online = false;
      final again = await dio.get<Object?>('/quran/page/2');
      expect((again.data! as Map<String, dynamic>)['page'], 2);
      expect(again.extra['offline'], isTrue);
      await expectLater(dio.get<Object?>('/quran/page/3'), throwsA(isA<DioException>()));
      await expectLater(dio.get<Object?>('/watch/feed'), throwsA(isA<DioException>())); // only Quran texts
    });

    testWidgets('the surah page downloads the surah with the chosen reciter', (tester) async {
      final files = MemoryOfflineFiles();
      final player = FakePlayer();
      await tester.pumpWidget(testApp(const SurahScreen(surah: 2, riwaya: 'hafs'), overrides: <Override>[
        academyRepositoryProvider.overrideWithValue(FakeAcademy()),
        mushafRepositoryProvider.overrideWithValue(FakeMushaf()),
        watchRepositoryProvider.overrideWithValue(FakeWatch()),
        platformRecitationPlayerProvider.overrideWithValue(player),
        offlineFilesProvider.overrideWithValue(files),
      ]));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('surah-download')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('surah-downloaded')), findsOneWidget);
      await tester.tap(find.byKey(const Key('mushaf-play')));
      await tester.pumpAndSettle();
      expect(player.loaded.first, startsWith('offline://')); // no network needed
    });

    testWidgets('the downloads list shows and removes what is on the phone', (tester) async {
      final files = MemoryOfflineFiles();
      final c = DownloadsController(files, FakeMushaf(), FakeWatch(), FakeAcademy());
      await c.downloadSurah(_surahs[0], _hafs.first);
      await tester.pumpWidget(testApp(const DownloadsScreen(), overrides: <Override>[
        downloadsProvider.overrideWith((ref) => c),
      ]));
      await tester.pumpAndSettle();
      expect(find.text('Al-Faatiha · Hafs'), findsOneWidget);
      expect(find.byKey(const Key('offline-no-clip')), findsOneWidget);
      await tester.tap(find.byKey(const Key('offline-delete-1/a')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('offline-no-surah')), findsOneWidget);
      expect(files.files, isEmpty);
    });
  });
}

/// Answers every request with a page, or fails like a phone without network.
class _Adapter implements HttpClientAdapter {
  _Adapter(this.online);
  final bool Function() online;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<Uint8List>? body, Future<void>? cancel) async {
    if (!online()) throw DioException.connectionError(requestOptions: o, reason: 'offline');
    return ResponseBody.fromString('{"page": 2}', 200, headers: <String, List<String>>{
      Headers.contentTypeHeader: <String>['application/json'],
    });
  }

  @override
  void close({bool force = false}) {}
}
