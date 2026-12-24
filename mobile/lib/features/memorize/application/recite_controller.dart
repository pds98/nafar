import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/models/recite.dart';
import '../data/microphone.dart';
import '../data/phrase_splitter.dart';
import '../data/recite_repository.dart';

enum RecitePhase { ready, listening, finishing, done }

enum ReciteProblem { microphone, network, offline, limit, other }

class ReciteState {
  const ReciteState({
    this.phase = RecitePhase.ready,
    this.verdicts = const <WordRef, WordVerdict>{},
    this.cursor = 0,
    this.next,
    this.complete = false,
    this.hints = const <WordRef>{},
    this.checking = false,
    this.lost = false,
    this.level = 0,
    this.problem,
  });

  final RecitePhase phase;

  /// What was heard so far; a word said again takes its last verdict.
  final Map<WordRef, WordVerdict> verdicts;

  /// Position in the passage of the next word expected.
  final int cursor;

  /// The next word expected (null: the first one, or none when [complete]).
  final WordRef? next;

  /// The last word of the passage was reached.
  final bool complete;

  /// The words whispered on request.
  final Set<WordRef> hints;

  /// A phrase is being compared.
  final bool checking;

  /// The last phrase was not recognised as this passage.
  final bool lost;

  /// How loud the voice is, 0 to 1.
  final double level;
  final ReciteProblem? problem;

  int count(WordStatus s) => verdicts.values.where((v) => v.status == s).length;

  ReciteState copyWith({
    RecitePhase? phase,
    Map<WordRef, WordVerdict>? verdicts,
    int? cursor,
    WordRef? next,
    bool? complete,
    Set<WordRef>? hints,
    bool? checking,
    bool? lost,
    double? level,
    ReciteProblem? problem,
  }) =>
      ReciteState(
        phase: phase ?? this.phase,
        verdicts: verdicts ?? this.verdicts,
        cursor: cursor ?? this.cursor,
        next: next ?? this.next,
        complete: complete ?? this.complete,
        hints: hints ?? this.hints,
        checking: checking ?? this.checking,
        lost: lost ?? this.lost,
        level: level ?? this.level,
        problem: problem ?? this.problem,
      );
}

typedef LessonKey = ({int surah, int first, int last});

/// "Tiens-moi ma leçon": listens while the person recites, phrase by phrase, without ever stopping
/// them. The verdict of each phrase comes back a moment later and only marks the words.
class ReciteController extends StateNotifier<ReciteState> {
  ReciteController(this._mic, this._repo, this.lesson, {PhraseSplitter Function()? splitter})
      : _newSplitter = splitter ?? PhraseSplitter.new,
        super(const ReciteState());

  final Microphone _mic;
  final ReciteRepository _repo;
  final LessonKey lesson;
  final PhraseSplitter Function() _newSplitter;

  late PhraseSplitter _splitter = _newSplitter();
  StreamSubscription<Uint8List>? _sound;
  Future<void> _queue = Future<void>.value();
  int _waiting = 0;

  /// Answers of an earlier attempt are ignored.
  int _attempt = 0;
  bool _opening = false;

  Future<void> start({bool resume = false}) async {
    if (_opening || state.phase == RecitePhase.listening || state.phase == RecitePhase.finishing) return;
    _opening = true;
    final attempt = ++_attempt;
    _splitter = _newSplitter();
    _queue = Future<void>.value();
    _waiting = 0;
    final previous = resume ? state : const ReciteState();
    await _closing;
    if (!mounted || attempt != _attempt) {
      _opening = false;
      return;
    }
    final sound = await _mic.open();
    _opening = false;
    if (!mounted || attempt != _attempt) {
      await _mic.close();
      return;
    }
    if (sound == null) {
      state = previous.copyWith(problem: ReciteProblem.microphone);
      return;
    }
    state = ReciteState(
      phase: RecitePhase.listening, cursor: previous.cursor, next: previous.next,
      verdicts: previous.verdicts, hints: previous.hints,
    );
    _sound = sound.listen((pcm) {
      if (!mounted || attempt != _attempt || state.phase != RecitePhase.listening) return;
      for (final p in _splitter.add(pcm)) {
        if (!_send(p, attempt)) return;
      }
      if ((_splitter.level - state.level).abs() > 0.08) state = state.copyWith(level: _splitter.level);
    }, onError: (Object _) {
      if (mounted && attempt == _attempt) _stopWith(ReciteProblem.microphone);
    }, onDone: () {
      // the system took the microphone back (a call, another app)
      if (mounted && attempt == _attempt && state.phase == RecitePhase.listening) unawaited(finish());
    });
  }

  // Bound retained microphone buffers on very slow connections. Never silently
  // skip a phrase: stop and offer the confirmed word as a resume point.
  static const maxPending = 6;
  bool _send(Phrase p, int attempt) {
    if (_waiting >= maxPending) {
      _stopWith(ReciteProblem.other);
      return false;
    }
    _waiting++;
    state = state.copyWith(checking: true);
    // one after the other: each phrase starts where the previous one ended
    _queue = _queue.then((_) => _check(p, attempt));
    return true;
  }

  Future<void> _check(Phrase p, int attempt) async {
    if (!mounted || attempt != _attempt || state.problem != null) return;
    try {
      final r = await _ask(p, attempt);
      if (!mounted || attempt != _attempt) return;
      _waiting--;
      state = state.copyWith(
        verdicts: <WordRef, WordVerdict>{...state.verdicts, for (final w in r.words) w.ref: w},
        cursor: r.recognised ? r.cursor : state.cursor,
        next: r.recognised ? r.next : state.next,
        complete: r.recognised ? r.cursor >= r.total : state.complete,
        lost: !r.recognised,
        checking: _waiting > 0,
      );
      final complete = r.recognised && r.cursor >= r.total;
      if (complete && _waiting == 0 && state.phase == RecitePhase.listening) unawaited(finish());
    } on ApiException catch (e) {
      if (!mounted || attempt != _attempt) return;
      _stopWith(e.isNetworkError
          ? ReciteProblem.network
          : e.code == 'recite_offline'
              ? ReciteProblem.offline
              : e.statusCode == 429
                  ? ReciteProblem.limit
                  : ReciteProblem.other);
    }
  }

  Future<PhraseCheck> _ask(Phrase p, int attempt) async {
    Future<PhraseCheck> once() => _repo.check(p.pcm,
        surah: lesson.surah, first: lesson.first, last: lesson.last, cursor: state.cursor, cut: p.cut,
        resumed: p.resumed);
    try {
      return await once();
    } on ApiException catch (e) {
      final transient = e.isNetworkError || e.code == 'recite_busy' || e.code == 'recite_timeout' ||
          const <int>{502, 504}.contains(e.statusCode);
      if (!transient) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 600));
      if (!mounted || attempt != _attempt) rethrow;
      return once();
    }
  }

  void _stopWith(ReciteProblem problem) {
    if (!mounted) return;
    _attempt++;
    unawaited(_closeMic());
    state = state.copyWith(
        phase: state.verdicts.isEmpty ? RecitePhase.ready : RecitePhase.done, checking: false, level: 0,
        problem: problem);
  }

  Future<void> _closing = Future<void>.value();

  Future<void> _closeMic() {
    if (_sound == null) return _closing;
    return _closing = _releaseMic();
  }

  Future<void> _releaseMic() async {
    final s = _sound;
    _sound = null;
    unawaited(s?.cancel()); // nothing arrives after this call, no need to wait for it
    await _mic.close();
  }

  /// The person is done (or the last word was heard): the last phrase is still checked.
  Future<void> finish() async {
    if (state.phase != RecitePhase.listening) return;
    final attempt = _attempt;
    state = state.copyWith(phase: RecitePhase.finishing, level: 0);
    await _closeMic();
    if (!mounted || attempt != _attempt) return;
    final last = _splitter.flush();
    if (last != null) _send(last, attempt);
    await _queue;
    if (!mounted || attempt != _attempt) return;
    state = state.copyWith(phase: state.verdicts.isEmpty ? RecitePhase.ready : RecitePhase.done, checking: false);
  }

  /// "Souffle-moi": shows the next word.
  void hint() {
    if (state.complete) return;
    state = state.copyWith(hints: <WordRef>{...state.hints, state.next ?? (verse: lesson.first, word: 0)});
  }

  void reset() {
    _attempt++;
    unawaited(_closeMic());
    state = const ReciteState();
  }

  @override
  void dispose() {
    _attempt++;
    unawaited(_closeMic());
    super.dispose();
  }
}

final reciteProvider = StateNotifierProvider.autoDispose.family<ReciteController, ReciteState, LessonKey>(
    (ref, k) => ReciteController(ref.watch(microphoneProvider), ref.watch(reciteRepositoryProvider), k));
