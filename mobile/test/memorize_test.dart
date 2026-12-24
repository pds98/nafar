import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:nafar/core/api/api_exception.dart';
import 'package:nafar/core/offline/offline_files.dart';
import 'package:nafar/core/prefs/app_prefs.dart';
import 'package:nafar/features/quran_progress/data/progress_store.dart';
import 'package:nafar/main.dart' show AccountFiles;
import 'package:nafar/core/l10n/l10n.dart';
import 'package:nafar/core/models/academy.dart';
import 'package:nafar/core/models/mushaf.dart';
import 'package:nafar/core/models/recite.dart';
import 'package:nafar/core/models/watch.dart';
import 'package:nafar/features/academy/data/academy_repository.dart';
import 'package:nafar/features/memorize/application/listen_controller.dart';
import 'package:nafar/features/memorize/application/recite_controller.dart';
import 'package:nafar/features/memorize/data/clip_player.dart';
import 'package:nafar/features/memorize/data/microphone.dart';
import 'package:nafar/features/memorize/data/phrase_splitter.dart';
import 'package:nafar/features/memorize/data/recite_repository.dart';
import 'package:nafar/features/memorize/presentation/lesson_screen.dart';
import 'package:nafar/features/memorize/presentation/memorize_screen.dart';
import 'package:nafar/features/memorize/presentation/recite_notes.dart';
import 'package:nafar/features/memorize/presentation/recite_screen.dart';
import 'package:nafar/features/mushaf/data/mushaf_repository.dart';
import 'package:nafar/features/quran_progress/application/progress_controller.dart';
import 'package:nafar/features/watch/data/watch_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers.dart';

// Fictional placeholders only: no Quranic text in tests. Two verses of three and two words.
const _surahs = <Surah>[
  Surah(number: 1, nameAr: 'أ', nameTranslit: 'Test-Un', ayahs: 2),
  Surah(number: 2, nameAr: 'ب', nameTranslit: 'Test-Deux', ayahs: 200),
];
const _teacher = Reciter(
    id: 'm', name: 'Maître', nameAr: '', riwaya: 'hafs', style: 'muallim', mode: 'ayah',
    url: 'https://audio.test/m/{sss}{aaa}.mp3', lowDataUrl: null, source: 'test');

class _Academy extends AcademyRepository {
  _Academy() : super(Dio());
  @override
  Future<List<Surah>> surahs(String riwaya) async => _surahs;
}

class _Mushaf extends MushafRepository {
  _Mushaf() : super(Dio());
  @override
  Future<List<Reciter>> reciters(String riwaya) async => const <Reciter>[_teacher];
}

class _Watch extends WatchRepository {
  _Watch() : super(Dio());
  @override
  Future<VersePassage> verses(
          {required int surah, required int first, required int last, required String riwaya, required String lang}) async =>
      VersePassage(surah: surah, nameAr: '', nameTranslit: '', available: true, source: 'test', verses: <Verse>[
        const Verse(number: 1, text: 'un deux trois', translation: null, transliteration: 'latin un'),
        const Verse(number: 2, text: 'quatre cinq', translation: null),
        for (var v = 3; v <= last; v++) Verse(number: v, text: 'mot$v', translation: null),
      ]);
}

class _Player implements ClipPlayer {
  final index$ = StreamController<int>.broadcast();
  final playing$ = StreamController<bool>.broadcast();
  final finished$ = StreamController<void>.broadcast();
  final errors$ = StreamController<Object>.broadcast();
  List<AudioClip> clips = const <AudioClip>[];
  double speed = 1;
  @override
  Stream<int> get index => index$.stream;
  @override
  Stream<bool> get playing => playing$.stream;
  @override
  Stream<void> get finished => finished$.stream;
  @override
  Stream<Object> get errors => errors$.stream;
  @override
  void play(List<AudioClip> clips, {double speed = 1}) {
    this.clips = clips;
    this.speed = speed;
  }

  @override
  void pause() => playing$.add(false);
  @override
  void resume() => playing$.add(true);
  @override
  void stop() {}
  @override
  Future<void> dispose() async {}
}

class _Mic implements Microphone {
  _Mic({this.allowed = true});
  final bool allowed;
  StreamController<Uint8List>? sound;
  @override
  Future<Stream<Uint8List>?> open() async {
    if (!allowed) return null;
    return (sound = StreamController<Uint8List>()).stream;
  }

  @override
  Future<void> close() async {}
  @override
  Future<void> dispose() async {}
}

class _Recite extends ReciteRepository {
  _Recite(this.answers, {this.on = true, this.error}) : super(Dio());
  final List<PhraseCheck> answers;
  bool on;
  ApiException? error;
  final cursors = <int>[];
  @override
  Future<bool> available() async => on;
  @override
  Future<PhraseCheck> check(Uint8List pcm,
      {required int surah, required int first, required int last, required int cursor, bool cut = false,
      bool resumed = false}) async {
    cursors.add(cursor);
    if (error != null) throw error!;
    return answers[math.min(cursors.length, answers.length) - 1];
  }

  @override
  Future<List<WordTime>> wordTimes(String reciterId, int surah, int verse, {bool lowData = false}) async => <WordTime>[
        for (var i = 0; i < 3; i++) WordTime(word: i, start: i + 0.5, end: i + 1.5),
      ];
}

/// [seconds] of sound at 16 kHz: a tone, or near-silence.
Uint8List _sound(double seconds, {bool voice = true}) {
  final n = (seconds * 16000).round();
  final d = ByteData(n * 2);
  for (var i = 0; i < n; i++) {
    d.setInt16(i * 2, voice ? (6000 * math.sin(i * 0.1)).round() : (i.isEven ? 8 : -8), Endian.little);
  }
  return d.buffer.asUint8List();
}

WordVerdict _v(int verse, int word, [WordStatus s = WordStatus.ok, List<ReciteNote> notes = const <ReciteNote>[]]) =>
    WordVerdict(ref: (verse: verse, word: word), status: s, notes: notes);

List<Override> _overrides(_Player player, _Mic mic, _Recite recite) => <Override>[
      academyRepositoryProvider.overrideWithValue(_Academy()),
      mushafRepositoryProvider.overrideWithValue(_Mushaf()),
      watchRepositoryProvider.overrideWithValue(_Watch()),
      clipPlayerProvider.overrideWithValue(player),
      microphoneProvider.overrideWithValue(mic),
      reciteRepositoryProvider.overrideWithValue(recite),
    ];

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('two profiles cannot read or remove each other’s progress, interests and downloads', () async {
    final sp = await SharedPreferences.getInstance();
    await SharedPrefsProgressStore(sp).write(const QuranProgress(lastPage: 90));
    final a = SharedPrefsProgressStore(sp, account: 'a');
    final b = SharedPrefsProgressStore(sp, account: 'b');
    expect(a.read().lastPage, isNull);
    await a.write(const QuranProgress(lastPage: 5));
    expect(b.read().lastPage, isNull);
    await b.write(const QuranProgress(lastPage: 8));
    expect(SharedPrefsProgressStore(sp, account: 'a').read().lastPage, 5);
    expect(SharedPrefsProgressStore(sp).read().lastPage, 90);
    await SharedPrefsStore(sp, account: 'a').write(const AppPrefs(riwaya: 'warsh'));
    expect(SharedPrefsStore(sp, account: 'b').read().riwaya, isNull);
    final files = MemoryOfflineFiles();
    final first = AccountFiles(files, 'a'), second = AccountFiles(files, 'b');
    await first.saveText('manifest', 'a-only');
    await first.saveUrl('clip', 'example');
    expect(await second.readText('manifest'), isNull);
    expect(second.playable('clip'), isNull);
    await second.remove(<String>['clip']);
    expect(first.has('clip'), isTrue);
  });

  test('mobile workload: a minute of PCM in 20 ms frames stays faster than real time', () {
    final splitter = PhraseSplitter();
    final voice = _sound(0.02), quiet = _sound(0.02, voice: false);
    final timer = Stopwatch()..start();
    var count = 0;
    for (var i = 0; i < 3000; i++) {
      count += splitter.add(i % 100 < 65 ? voice : quiet).length;
    }
    timer.stop();
    debugPrint('NAFAR PCM 60s in ${timer.elapsedMilliseconds} ms, $count phrases');
    expect(count, 30);
    expect(timer.elapsed, lessThan(const Duration(seconds: 60)));
  });

  test('reopening a page repeatedly does not write progress again', () {
    final tracker = ProgressController(MemoryProgressStore(), now: () => DateTime(2026, 12, 22));
    addTearDown(tracker.dispose);
    var writes = 0;
    tracker.addListener((_) => writes++, fireImmediately: false);
    for (var i = 0; i < 1000; i++) {
      tracker.readPage(5, (surah: 2, verse: 1));
    }
    expect(writes, 1);
    expect(tracker.pagesToday, 1);
  });

  group('phrases', () {
    test('end at a pause, not at a short silence between words', () {
      final s = PhraseSplitter();
      expect(s.add(_sound(0.6, voice: false)), isEmpty);
      expect(s.add(_sound(1)), isEmpty);
      expect(s.add(_sound(0.2, voice: false)), isEmpty);
      expect(s.add(_sound(1)), isEmpty);
      final out = s.add(_sound(0.7, voice: false));
      expect(out, hasLength(1));
      expect(out.single.cut, isFalse);
      // the sound, the short silence, the lead-in (0.3 s) and the pause (0.5 s)
      expect(out.single.pcm.length / 32000, closeTo(3.0, 0.05));
      expect(s.flush(), isNull);
    });

    test('a click is not a phrase', () {
      final s = PhraseSplitter();
      s.add(_sound(0.1));
      expect(s.add(_sound(1, voice: false)), isEmpty);
    });

    test('without a pause, a long one is cut where it is quiet and the next starts a little before', () {
      final s = PhraseSplitter(longest: 6);
      final out = <Phrase>[
        ...s.add(_sound(4.5)),
        ...s.add(_sound(0.3, voice: false)),
        ...s.add(_sound(1.5)),
        ...s.add(_sound(0.6, voice: false)),
      ];
      expect(out.map((p) => (p.cut, p.resumed)), <(bool, bool)>[(true, false), (false, true)]);
      expect(out.first.pcm.length / 32000, inInclusiveRange(4.5, 4.8));
      expect(out.last.pcm.length / 32000, greaterThan(3.4));
    });

    test('the last one is kept when the person ends the lesson', () {
      final s = PhraseSplitter()..add(_sound(1));
      expect(s.flush()!.pcm.length, greaterThan(30000));
    });
  });

  test('only the chosen words are played, from the first one to the last', () {
    final times = <int, List<WordTime>>{
      1: const <WordTime>[
        WordTime(word: 0, start: 0.2, end: 1), WordTime(word: 1, start: 1, end: 2), WordTime(word: 2, start: 2, end: 3)],
      3: const <WordTime>[WordTime(word: 0, start: 0.1, end: 1), WordTime(word: 1, start: 1, end: 2)],
    };
    final one = clipsFor(_teacher, 1, 1, 3, part: const WordRange((verse: 1, word: 1), (verse: 1, word: 1)), times: times);
    expect(one.clips.single.start, closeTo(0.94, 0.001));
    expect(one.clips.single.end, closeTo(2.06, 0.001));
    final across =
        clipsFor(_teacher, 1, 1, 3, part: const WordRange((verse: 1, word: 2), (verse: 3, word: 0)), times: times);
    expect(across.verses, <int>[1, 2, 3]);
    expect((across.clips[0].start != null, across.clips[0].end), (true, null));
    expect(across.clips[1], const AudioClip('https://audio.test/m/001002.mp3'));
    expect((across.clips[2].start, across.clips[2].end != null), (null, true));
    // places unknown: the whole verse
    final whole = clipsFor(_teacher, 1, 1, 3, part: const WordRange((verse: 1, word: 1), (verse: 1, word: 1)));
    expect(whole.clips.single, const AudioClip('https://audio.test/m/001001.mp3'));
  });

  testWidgets('a passage is repeated, then only the touched words', (tester) async {
    final player = _Player();
    await tester.pumpWidget(testApp(const LessonScreen(surah: 1),
        overrides: _overrides(player, _Mic(), _Recite(const <PhraseCheck>[]))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('lesson-play')));
    await tester.pump();
    expect(player.clips.map((c) => c.url.substring(c.url.length - 10)),
        <String>['001001.mp3', '001002.mp3', '001001.mp3', '001002.mp3']); // twice by default
    player.index$.add(3);
    await tester.pump();
    await tester.pump();
    expect(find.text('Écoute 2 sur 2'), findsOneWidget);
    player.finished$.add(null);
    await tester.pump();
    await tester.pump();
    expect(find.text('Écouter'), findsOneWidget);

    await tester.tap(find.byKey(const Key('lesson-word-1-1')));
    await tester.tap(find.byKey(const Key('lesson-word-1-2')));
    await tester.pumpAndSettle();
    expect(find.text('Répéter cette partie'), findsOneWidget);
    await tester.tap(find.byKey(const Key('lesson-slow')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('lesson-play')));
    await tester.pump();
    expect(player.clips, hasLength(2));
    expect(player.clips.first.start, closeTo(1.44, 0.001));
    expect(player.clips.first.end, isNull); // up to the end of the verse
    expect(player.speed, 0.75);
  });

  testWidgets('a long surah starts with its first verses, and the passage can be changed', (tester) async {
    await tester.pumpWidget(testApp(const LessonScreen(surah: 2),
        overrides: _overrides(_Player(), _Mic(), _Recite(const <PhraseCheck>[]))));
    await tester.pumpAndSettle();
    expect(find.text('Versets 1 à 5'), findsOneWidget);
    await tester.tap(find.byKey(const Key('lesson-passage')));
    await tester.pumpAndSettle();
    expect(find.text('60 versets au plus par leçon'), findsOneWidget);
    await tester.tap(find.byKey(const Key('lesson-passage-ok')));
    await tester.pumpAndSettle();
    expect(find.text('Versets 1 à 5'), findsOneWidget);
  });

  Future<void> recite(WidgetTester tester, _Mic mic, {int phrases = 1}) async {
    await tester.tap(find.byKey(const Key('recite-start')));
    await tester.pump();
    await tester.pump();
    for (var i = 0; i < phrases; i++) {
      mic.sound!.add(_sound(1));
      mic.sound!.add(_sound(0.6, voice: false));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 10));
    }
  }

  testWidgets('words appear as they are heard, a red dot marks a mistake, and the end shows how to say it',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 2400);
    addTearDown(tester.view.reset);
    final player = _Player();
    final mic = _Mic();
    final server = _Recite(<PhraseCheck>[
      PhraseCheck(recognised: true, cursor: 3, total: 5, next: (verse: 2, word: 0), words: <WordVerdict>[
        _v(1, 0),
        _v(1, 1, WordStatus.mistake, const <ReciteNote>[ReciteNote(kind: 'letter', expected: 'ح', heard: 'خ')]),
        _v(1, 2),
      ]),
      PhraseCheck(recognised: true, cursor: 5, total: 5, words: <WordVerdict>[
        _v(2, 0),
        _v(2, 1, WordStatus.refine, const <ReciteNote>[ReciteNote(kind: 'bounce')]),
      ]),
    ]);
    await tester.pumpWidget(
        testApp(const ReciteScreen(surah: 1, first: 1, last: 2), overrides: _overrides(player, mic, server)));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('dot-mistake')), findsNothing);
    await recite(tester, mic);
    expect(find.text("Je t'écoute"), findsOneWidget); // it goes on
    expect(find.byKey(const Key('dot-mistake')), findsOneWidget);
    final hidden = tester.widget<ReciteWord>(find.byKey(const Key('recite-word-2-0')));
    expect((hidden.status, hidden.visible), (null, false));
    await tester.tap(find.byKey(const Key('recite-hint')));
    await tester.pump();
    expect(tester.widget<ReciteWord>(find.byKey(const Key('recite-word-2-0'))).visible, isTrue);

    mic.sound!.add(_sound(1));
    mic.sound!.add(_sound(0.6, voice: false));
    await tester.pumpAndSettle();
    expect(server.cursors, <int>[0, 3]);
    expect(find.text('1 mot à reprendre'), findsOneWidget);
    expect(find.text('1 prononciation à soigner'), findsOneWidget);
    expect(find.textContaining('au lieu de'), findsOneWidget);
    await tester.tap(find.byKey(const Key('recite-hear-1-1')));
    await tester.pump();
    expect(player.clips.single.start, closeTo(1.44, 0.001));

    // the verse alone, again
    await tester.tap(find.byKey(const Key('recite-redo-verse-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('recite-start')), findsOneWidget);
    expect(find.byKey(const Key('recite-word-1-0')), findsOneWidget);
    expect(find.byKey(const Key('recite-word-2-0')), findsNothing);
  });

  testWidgets('a word said again correctly is no longer a mistake, and a perfect lesson is kept', (tester) async {
    tester.view.physicalSize = const Size(1000, 2400);
    addTearDown(tester.view.reset);
    final mic = _Mic();
    final server = _Recite(<PhraseCheck>[
      PhraseCheck(recognised: true, cursor: 3, total: 5, next: (verse: 2, word: 0),
          words: <WordVerdict>[_v(1, 0), _v(1, 1), _v(1, 2, WordStatus.mistake)]),
      PhraseCheck(recognised: true, cursor: 5, total: 5, words: <WordVerdict>[_v(1, 2), _v(2, 0), _v(2, 1)]),
    ]);
    await tester.pumpWidget(
        testApp(const ReciteScreen(surah: 1, first: 1, last: 2), overrides: _overrides(_Player(), mic, server)));
    await tester.pumpAndSettle();
    await recite(tester, mic, phrases: 2);
    await tester.pumpAndSettle();
    expect(find.text("Macha'Allah, aucune erreur entendue"), findsOneWidget);
    final container = ProviderScope.containerOf(tester.element(find.byType(ReciteScreen)));
    await tester.tap(find.byKey(const Key('recite-known')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('recite-known-done')), findsOneWidget);
    expect(container.read(progressProvider.notifier).learnedCount, 2);
  });

  testWidgets('stopping early says where, and unheard words are not mistakes', (tester) async {
    final mic = _Mic();
    final server = _Recite(<PhraseCheck>[
      PhraseCheck(recognised: true, cursor: 3, total: 5, next: (verse: 2, word: 0),
          words: <WordVerdict>[_v(1, 0), _v(1, 1), _v(1, 2)]),
    ]);
    await tester.pumpWidget(
        testApp(const ReciteScreen(surah: 1, first: 1, last: 2), overrides: _overrides(_Player(), mic, server)));
    await tester.pumpAndSettle();
    await recite(tester, mic);
    await tester.tap(find.byKey(const Key('recite-finish')));
    await tester.pumpAndSettle();
    expect(find.text("Tu t'es arrêté avant le verset 2."), findsOneWidget);
    expect(find.byKey(const Key('recite-known')), findsNothing);
  });

  testWidgets('resume after a server interruption uses the last confirmed cursor', (tester) async {
    final mic = _Mic();
    final server = _Recite(<PhraseCheck>[
      PhraseCheck(recognised: true, cursor: 3, total: 5, next: (verse: 2, word: 0),
          words: <WordVerdict>[_v(1, 0), _v(1, 1), _v(1, 2)]),
      PhraseCheck(recognised: true, cursor: 5, total: 5, words: <WordVerdict>[_v(2, 0), _v(2, 1)]),
    ]);
    await tester.pumpWidget(
        testApp(const ReciteScreen(surah: 1, first: 1, last: 2), overrides: _overrides(_Player(), mic, server)));
    await tester.pumpAndSettle();
    await recite(tester, mic);
    server.error = const ApiException(message: 'unavailable', statusCode: 502);
    mic.sound!.add(_sound(1));
    mic.sound!.add(_sound(0.6, voice: false));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('Récitation incomplète'), findsOneWidget);
    expect(find.byKey(const Key('recite-known')), findsNothing);
    server.error = null;
    await tester.tap(find.byKey(const Key('recite-resume')));
    await tester.pump();
    await tester.pump();
    mic.sound!.add(_sound(1));
    mic.sound!.add(_sound(0.6, voice: false));
    await tester.pumpAndSettle();
    expect(server.cursors, <int>[0, 3, 3, 3]);
    expect(find.byKey(const Key('recite-known')), findsOneWidget);
  });

  testWidgets('small screen: retry service readiness before opening the microphone', (tester) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final mic = _Mic();
    final server = _Recite(const <PhraseCheck>[], on: false);
    await tester.pumpWidget(testApp(const ReciteScreen(surah: 1, first: 1, last: 2),
        overrides: _overrides(_Player(), mic, server)));
    await tester.pumpAndSettle();
    expect(mic.sound, isNull);
    expect(tester.widget<FilledButton>(find.byKey(const Key('recite-start'))).onPressed, isNull);
    server.on = true;
    await tester.tap(find.byKey(const Key('recite-refresh')));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.byKey(const Key('recite-start'))).onPressed, isNotNull);
    expect(mic.sound, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no microphone, no server model, no network: each says what to do', (tester) async {
    await tester.pumpWidget(testApp(const ReciteScreen(surah: 1, first: 1, last: 2),
        overrides: _overrides(_Player(), _Mic(allowed: false), _Recite(const <PhraseCheck>[]))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('recite-start')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Le micro est bloqué'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(testApp(const ReciteScreen(surah: 1, first: 1, last: 2),
        overrides: _overrides(_Player(), _Mic(), _Recite(const <PhraseCheck>[], on: false))));
    await tester.pumpAndSettle();
    expect(find.textContaining("n'est pas encore activée"), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const Key('recite-start'))).onPressed, isNull);

    await tester.pumpWidget(const SizedBox());
    final mic = _Mic();
    final down = _Recite(const <PhraseCheck>[], error: const ApiException(message: 'network', isNetworkError: true));
    await tester.pumpWidget(
        testApp(const ReciteScreen(surah: 1, first: 1, last: 2), overrides: _overrides(_Player(), mic, down)));
    await tester.pumpAndSettle();
    await recite(tester, mic);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(down.cursors, <int>[0, 0]); // tried twice
    expect(find.textContaining('Impossible de joindre le service'), findsOneWidget);
  });

  testWidgets('the entrance lists the first surahs and finds the others', (tester) async {
    final router = GoRouter(initialLocation: '/quran/memorize', routes: <RouteBase>[
      GoRoute(path: '/quran/memorize', builder: (_, __) => const MemorizeScreen(), routes: <RouteBase>[
        GoRoute(path: ':surah', builder: (_, s) => Text('leçon ${s.pathParameters['surah']}')),
      ]),
    ]);
    await tester.pumpWidget(ProviderScope(
      overrides: _overrides(_Player(), _Mic(), _Recite(const <PhraseCheck>[])),
      child: MaterialApp.router(
          routerConfig: router, locale: const Locale('fr'), supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates),
    ));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byKey(const Key('lesson-first-1')), 200, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byKey(const Key('lesson-first-1')));
    await tester.pumpAndSettle();
    expect(find.text('leçon 1'), findsOneWidget);
  });

  test('every remark has its words, in the four languages', () {
    for (final lang in <String>['fr', 'en', 'ar', 'wo']) {
      final l10n = lookupAppLocalizations(Locale(lang));
      for (final kind in <String>['missing', 'letter', 'vowel', 'dropped', 'added', 'double', 'short', 'long',
        'uneven', 'nasal', 'clear_n', 'bounce']) {
        expect(noteText(l10n, ReciteNote(kind: kind, expected: 'ح', heard: 'خ')), isNotEmpty);
      }
    }
    final fr = lookupAppLocalizations(const Locale('fr'));
    expect(noteText(fr, const ReciteNote(kind: 'letter', expected: 'ح', heard: 'خ')),
        'Entendu \u2068خ\u2069 au lieu de \u2068ح\u2069');
    expect(noteText(fr, const ReciteNote(kind: 'vowel', expected: '\u064F')), 'La voyelle doit être « ou »');
  });

  test('the recite phase', () => expect(const ReciteState().phase, RecitePhase.ready));
}
