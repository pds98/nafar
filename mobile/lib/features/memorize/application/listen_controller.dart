import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/mushaf.dart';
import '../../../core/models/recite.dart';
import '../data/clip_player.dart';

int compareWords(WordRef a, WordRef b) => a.verse != b.verse ? a.verse - b.verse : a.word - b.word;

/// A part of the passage chosen by touch, from one word to another (both included).
class WordRange {
  const WordRange(this.from, this.to);

  final WordRef from;
  final WordRef to;

  bool contains(WordRef w) => compareWords(from, w) <= 0 && compareWords(w, to) <= 0;

  /// A second touch extends the choice to that word, whichever side it is on.
  WordRange extendTo(WordRef w) => compareWords(w, from) < 0 ? WordRange(w, to) : WordRange(from, w);

  bool get single => compareWords(from, to) == 0;

  @override
  bool operator ==(Object other) => other is WordRange && other.from == from && other.to == to;
  @override
  int get hashCode => Object.hash(from, to);
}

/// The recordings to play for verses [first]..[last], or for [part] of them, and the verse of each.
/// The places of the words come from [times] (verse -> words); a verse without them is played whole.
({List<AudioClip> clips, List<int> verses}) clipsFor(
  Reciter reciter,
  int surah,
  int first,
  int last, {
  WordRange? part,
  Map<int, List<WordTime>> times = const <int, List<WordTime>>{},
  bool lowData = false,
}) {
  final clips = <AudioClip>[];
  final verses = <int>[];
  final a = part?.from.verse ?? first, b = part?.to.verse ?? last;
  for (var v = a; v <= b; v++) {
    double? start, end;
    final words = times[v];
    if (part != null && words != null && words.isNotEmpty) {
      // a little air on both sides, so that no sound is clipped
      if (v == a && part.from.word > 0) {
        final w = words.where((w) => w.word >= part.from.word).firstOrNull;
        if (w != null) start = (w.start - 0.06).clamp(0, double.infinity).toDouble();
      }
      if (v == b && part.to.word < words.last.word) {
        final w = words.where((w) => w.word <= part.to.word).lastOrNull;
        if (w != null) end = w.end + 0.06;
      }
    }
    clips.add(AudioClip(reciter.verseUrl(surah, v, lowData: lowData), start: start, end: end));
    verses.add(v);
  }
  return (clips: clips, verses: verses);
}

class ListenState {
  const ListenState({this.playing = false, this.active = false, this.verse, this.round = 0, this.rounds = 0, this.error});

  final bool playing;

  /// Something was started and is not over (playing or paused).
  final bool active;

  /// The verse being recited.
  final int? verse;

  /// Which repetition this is (from 1), out of [rounds].
  final int round;
  final int rounds;
  final Object? error;

  ListenState copyWith({bool? playing, bool? active, int? verse, int? round, int? rounds, Object? error}) =>
      ListenState(
          playing: playing ?? this.playing,
          active: active ?? this.active,
          verse: verse ?? this.verse,
          round: round ?? this.round,
          rounds: rounds ?? this.rounds,
          error: error ?? this.error);
}

/// "Il te lit ça une fois, deux fois": plays a passage, or a part of it, as many times as asked.
class ListenController extends StateNotifier<ListenState> {
  ListenController(this._player) : super(const ListenState()) {
    _subs = <StreamSubscription<Object?>>[
      _player.index.listen((i) {
        if (_verses.isEmpty) return;
        state = state.copyWith(verse: _verses[i % _verses.length], round: i ~/ _verses.length + 1);
      }),
      _player.playing.listen((p) => state = state.copyWith(playing: p)),
      _player.finished.listen((_) => state = const ListenState()),
      _player.errors.listen((e) => state = ListenState(error: e)),
    ];
  }

  final ClipPlayer _player;
  late final List<StreamSubscription<Object?>> _subs;
  List<int> _verses = const <int>[];

  void play(({List<AudioClip> clips, List<int> verses}) list, {int times = 1, double speed = 1}) {
    _verses = list.verses;
    state = ListenState(active: true, playing: true, verse: list.verses.first, round: 1, rounds: times);
    _player.play(<AudioClip>[for (var i = 0; i < times; i++) ...list.clips], speed: speed);
  }

  void toggle() => state.playing ? _player.pause() : _player.resume();

  void stop() {
    _player.stop();
    if (mounted) state = const ListenState();
  }

  @override
  void dispose() {
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    _player.stop();
    super.dispose();
  }
}

final listenProvider = StateNotifierProvider.autoDispose<ListenController, ListenState>(
    (ref) => ListenController(ref.watch(clipPlayerProvider)));
