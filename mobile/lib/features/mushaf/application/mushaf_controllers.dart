import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/academy.dart';
import '../../../core/models/mushaf.dart';
import '../../../core/models/watch.dart';
import '../../academy/data/academy_repository.dart';
import '../../watch/data/watch_repository.dart';
import '../data/mushaf_repository.dart';
import '../data/recitation_player.dart';

/// The 114 surahs, with the verse count of the chosen reading.
final mushafSurahsProvider = FutureProvider.family<List<Surah>, String>((ref, riwaya) {
  ref.keepAlive();
  return ref.watch(academyRepositoryProvider).surahs(riwaya);
});

final mushafRecitersProvider = FutureProvider.family<List<Reciter>, String>((ref, riwaya) {
  ref.keepAlive();
  return ref.watch(mushafRepositoryProvider).reciters(riwaya);
});

typedef SurahTextKey = ({int surah, int verses, String lang});

/// The verified Hafs text of a whole surah with its translation (never shown for Warsh).
final surahTextProvider = FutureProvider.autoDispose.family<VersePassage, SurahTextKey>((ref, k) {
  ref.keepAlive();
  return ref
      .watch(watchRepositoryProvider)
      .verses(surah: k.surah, first: 1, last: k.verses, riwaya: 'hafs', lang: k.lang);
});

/// The reciter last chosen for each reading (kept while the app runs).
final chosenReciterProvider = StateProvider.family<String?, String>((ref, riwaya) => null);

/// Smaller files on a weak or costly network.
final lowDataProvider = StateProvider<bool>((ref) => false);

class SurahPlayerState {
  const SurahPlayerState({this.playing = false, this.loaded = false, this.verse, this.basmala = false, this.error});

  final bool playing;

  /// A playlist is loaded (playing or paused).
  final bool loaded;

  /// The verse being recited (null: none, the basmala, or a whole-surah file).
  final int? verse;
  final bool basmala;
  final Object? error;

  SurahPlayerState copyWith({bool? playing, bool? loaded, int? verse, bool clearVerse = false, bool? basmala,
          Object? error, bool clearError = false}) =>
      SurahPlayerState(
        playing: playing ?? this.playing,
        loaded: loaded ?? this.loaded,
        verse: clearVerse ? null : (verse ?? this.verse),
        basmala: basmala ?? this.basmala,
        error: clearError ? null : (error ?? this.error),
      );
}

typedef SurahPlayerKey = ({int surah, int verses});

/// Plays one surah with one reciter, and tells the screen which verse is being recited.
class SurahPlayerController extends StateNotifier<SurahPlayerState> {
  SurahPlayerController(this._player, this.surah, this.verseCount) : super(const SurahPlayerState()) {
    _subs = <StreamSubscription<Object?>>[
      _player.index.listen((i) {
        final verses = _playlist?.verses;
        if (verses == null || i == null || i >= verses.length) return;
        final v = verses[i];
        state = state.copyWith(verse: v, clearVerse: v == null, basmala: v == null && _playlist!.urls.length > 1);
      }),
      _player.playing.listen((p) => state = state.copyWith(playing: p)),
      _player.errors.listen((e) => state = state.copyWith(error: e, playing: false)),
    ];
  }

  final RecitationPlayer _player;
  final int surah;
  final int verseCount;
  late final List<StreamSubscription<Object?>> _subs;
  RecitationPlaylist? _playlist;

  /// Starts [reciter] at [verse] (the basmala first when starting at verse 1).
  Future<void> playFrom(Reciter reciter, {int verse = 1, bool lowData = false}) async {
    final list = RecitationPlaylist.of(reciter, surah, verseCount, startVerse: reciter.perVerse ? verse : 1,
        lowData: lowData);
    _playlist = list;
    state = state.copyWith(clearError: true, loaded: true, verse: list.verses.first,
        clearVerse: list.verses.first == null, basmala: list.verses.first == null && list.urls.length > 1);
    try {
      await _player.load(list.urls);
      await _player.play();
    } on Object catch (e) {
      state = state.copyWith(error: e, playing: false);
    }
  }

  Future<void> toggle(Reciter reciter, {bool lowData = false}) async {
    if (state.playing) return _player.pause();
    if (state.loaded && state.error == null) return _player.play();
    return playFrom(reciter, lowData: lowData);
  }

  /// Another reciter or file size: start again from the current verse.
  Future<void> restart(Reciter reciter, {bool lowData = false}) async {
    if (!state.loaded) return;
    return playFrom(reciter, verse: state.verse ?? 1, lowData: lowData);
  }

  Future<void> stop() async {
    await _player.stop();
    _playlist = null;
    state = const SurahPlayerState();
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

final surahPlayerProvider =
    StateNotifierProvider.autoDispose.family<SurahPlayerController, SurahPlayerState, SurahPlayerKey>(
        (ref, k) => SurahPlayerController(ref.watch(recitationPlayerProvider), k.surah, k.verses));
