import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/mushaf.dart';
import '../data/mushaf_repository.dart';
import '../data/recitation_player.dart';

/// Where each of the 604 pages begins (Hafs: there is no verified Warsh text yet).
final mushafIndexProvider = FutureProvider<MushafIndex>((ref) {
  ref.keepAlive();
  return ref.watch(mushafRepositoryProvider).pageIndex();
});

/// One page of the mushaf. Pages stay in memory once read (a few kilobytes each).
final mushafPageProvider = FutureProvider.family<MushafPage, int>((ref, page) {
  ref.keepAlive();
  return ref.watch(mushafRepositoryProvider).page(page);
});

final meaningVoicesProvider = FutureProvider<List<MeaningVoice>>((ref) {
  ref.keepAlive();
  return ref.watch(mushafRepositoryProvider).meaningVoices();
});

/// The page last opened in the book (kept while the app runs).
final lastBookPageProvider = StateProvider<int>((ref) => 1);

enum BookAudioMode {
  /// A human reciter, verse after verse, to the end of the surah.
  recitation,

  /// The same verse several times, to learn it by heart.
  repeat,

  /// A human voice reading the translation of the meaning.
  meaning,
}

class BookAudioState {
  const BookAudioState({this.playing = false, this.mode, this.current, this.error});

  final bool playing;
  final BookAudioMode? mode;

  /// The verse being heard (null: none, or the basmala before verse 1).
  final VerseRef? current;
  final Object? error;

  bool get active => mode != null;
}

/// The book's sound: a reciter from a verse to the end of its surah, one verse repeated to learn it,
/// or the meaning of a verse read by a human voice. One player, one thing at a time.
class BookAudioController extends StateNotifier<BookAudioState> {
  BookAudioController(this._player) : super(const BookAudioState()) {
    _subs = <StreamSubscription<Object?>>[
      _player.index.listen((i) {
        if (i == null || i >= _tracks.length || state.mode == null) return;
        state = BookAudioState(playing: state.playing, mode: state.mode, current: _tracks[i]);
      }),
      _player.playing.listen((p) =>
          state = BookAudioState(playing: p, mode: state.mode, current: state.current, error: state.error)),
      _player.errors.listen((e) => state = BookAudioState(mode: state.mode, current: state.current, error: e)),
    ];
  }

  final RecitationPlayer _player;
  late final List<StreamSubscription<Object?>> _subs;
  List<VerseRef?> _tracks = const <VerseRef?>[];

  /// How many times [repeat] says the verse.
  static const repeatTimes = 3;

  Future<void> _start(BookAudioMode mode, List<String> urls, List<VerseRef?> tracks) async {
    _tracks = tracks;
    state = BookAudioState(mode: mode, current: tracks.first);
    try {
      await _player.load(urls);
      await _player.play();
    } on Object catch (e) {
      state = BookAudioState(mode: mode, current: tracks.first, error: e);
    }
  }

  /// [reciter] from [from] to the end of its surah ([verses] verses), the basmala first when
  /// starting a surah at verse 1 (except Al-Fatiha and At-Tawba).
  Future<void> recite(Reciter reciter, VerseRef from, int verses, {bool lowData = false}) {
    final list = RecitationPlaylist.of(reciter, from.surah, verses, startVerse: from.verse, lowData: lowData);
    return _start(BookAudioMode.recitation, list.urls,
        <VerseRef?>[for (final v in list.verses) v == null ? null : (surah: from.surah, verse: v)]);
  }

  /// One verse, [repeatTimes] times, to learn it.
  Future<void> repeat(Reciter reciter, VerseRef verse, {bool lowData = false}) {
    final url = reciter.verseUrl(verse.surah, verse.verse, lowData: lowData);
    return _start(BookAudioMode.repeat, <String>[for (var i = 0; i < repeatTimes; i++) url],
        <VerseRef?>[for (var i = 0; i < repeatTimes; i++) verse]);
  }

  /// The meaning of [verse], read by a human voice.
  Future<void> meaning(MeaningVoice voice, VerseRef verse) =>
      _start(BookAudioMode.meaning, <String>[voice.verseUrl(verse)], <VerseRef?>[verse]);

  Future<void> pause() => _player.pause();

  Future<void> resume() => _player.play();

  Future<void> stop() async {
    await _player.stop();
    _tracks = const <VerseRef?>[];
    state = const BookAudioState();
  }

  @override
  void dispose() {
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    unawaited(_player.stop());
    super.dispose();
  }
}

final bookAudioProvider = StateNotifierProvider.autoDispose<BookAudioController, BookAudioState>(
    (ref) => BookAudioController(ref.watch(recitationPlayerProvider)));
